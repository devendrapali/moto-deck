import Foundation

/// A small H.264 Baseline encoder that runs entirely on the CPU.
///
/// Why: iOS often refuses hardware (VideoToolbox) encoding while the phone
/// is locked or the app is in the background. This encoder only needs CPU
/// time, which the app keeps while it's receiving background location
/// updates, so the dash keeps getting video with the screen locked.
///
/// Stream shape (kept identical to what VideoToolbox produces for the dash):
/// - SPS/PPS byte-for-byte like VideoToolbox's Baseline 4.1 CAVLC output.
/// - One slice per picture, deblocking off (so the reference is exactly
///   our own reconstruction).
/// - IDR pictures: every macroblock Intra 4×4 (modes vertical / horizontal / DC).
/// - P pictures: unchanged macroblocks are P_Skip (zero motion), changed
///   ones are re-coded as Intra 4×4. The dash UI mostly changes once per
///   GPS fix, so most P pictures are tiny.
///
/// Pure Swift + Foundation so it can be tested on a Mac against ffmpeg
/// (decoded output must equal `recY/recU/recV` exactly).
final class SoftH264Core {
    let width: Int
    let height: Int
    let mbW: Int
    let mbH: Int
    let lumaStride: Int
    let chromaStride: Int

    /// Source picture (padded to whole macroblocks). Fill before `encode`.
    var srcY: [UInt8]
    var srcU: [UInt8]
    var srcV: [UInt8]
    /// Reconstructed picture = what the decoder shows = reference for P.
    private(set) var recY: [UInt8]
    private(set) var recU: [UInt8]
    private(set) var recV: [UInt8]

    /// Quantiser (0...51). Lower = better quality, more bits.
    var qp = 30
    /// A macroblock is skipped when no sample differs from the
    /// reconstruction by more than this…
    var skipThreshold = 3
    /// …or when its source hasn't changed since the last picture by more
    /// than this. Without it, still parts of the picture were re-coded every
    /// frame at a slightly different quality, which shimmers on the dash.
    var staticThreshold = 1

    private var tcY: [Int]      // TotalCoeff per 4×4 luma block (grid mbW*4 × mbH*4)
    private var tcU: [Int]      // per 4×4 chroma block (grid mbW*2 × mbH*2)
    private var tcV: [Int]
    private var modes: [Int]    // Intra 4×4 mode per luma block, 2 (DC) for non-intra MBs
    private var frameNum = 0
    private var picCount = 0
    private var idrPicId = 0
    private var hasReference = false
    /// Source of the previous picture (for `staticThreshold`).
    private var prevY: [UInt8]
    private var prevU: [UInt8]
    private var prevV: [UInt8]

    private(set) var lastSkipped = 0

    init(width: Int = 526, height: Int = 300) {
        precondition(width % 2 == 0 && height % 2 == 0)
        self.width = width
        self.height = height
        mbW = (width + 15) / 16
        mbH = (height + 15) / 16
        lumaStride = mbW * 16
        chromaStride = mbW * 8
        srcY = [UInt8](repeating: 0, count: lumaStride * mbH * 16)
        srcU = [UInt8](repeating: 128, count: chromaStride * mbH * 8)
        srcV = srcU
        recY = srcY
        recU = srcU
        recV = srcV
        prevY = srcY
        prevU = srcU
        prevV = srcV
        tcY = [Int](repeating: 0, count: mbW * 4 * mbH * 4)
        modes = [Int](repeating: 2, count: mbW * 4 * mbH * 4)
        tcU = [Int](repeating: 0, count: mbW * 2 * mbH * 2)
        tcV = tcU
    }

    // MARK: - Parameter sets

    /// Sequence parameter set NAL (header byte included, no start code).
    func sps() -> [UInt8] {
        var b = BitWriter()
        b.u(66, 8)              // profile_idc: Baseline
        b.u(0, 8)               // constraint flags (the dash wants 0x00)
        b.u(41, 8)              // level_idc 4.1
        b.ue(0)                 // seq_parameter_set_id
        b.ue(1)                 // log2_max_frame_num_minus4 → 5 bits
        b.ue(0)                 // pic_order_cnt_type
        b.ue(2)                 // log2_max_pic_order_cnt_lsb_minus4 → 6 bits
        b.ue(1)                 // max_num_ref_frames
        b.u(0, 1)               // gaps_in_frame_num_value_allowed_flag
        b.ue(mbW - 1)
        b.ue(mbH - 1)
        b.u(1, 1)               // frame_mbs_only_flag
        b.u(1, 1)               // direct_8x8_inference_flag
        let cropRight = (mbW * 16 - width) / 2
        let cropBottom = (mbH * 16 - height) / 2
        if cropRight > 0 || cropBottom > 0 {
            b.u(1, 1)
            b.ue(0); b.ue(cropRight); b.ue(0); b.ue(cropBottom)
        } else {
            b.u(0, 1)
        }
        b.u(0, 1)               // vui_parameters_present_flag
        b.trailing()
        return [0x27] + Self.escape(b.bytes)
    }

    /// Picture parameter set NAL.
    func pps() -> [UInt8] {
        var b = BitWriter()
        b.ue(0); b.ue(0)        // pps id, sps id
        b.u(0, 1)               // CAVLC
        b.u(0, 1)               // bottom_field_pic_order_in_frame_present_flag
        b.ue(0)                 // num_slice_groups_minus1
        b.ue(0); b.ue(0)        // num_ref_idx default active minus1 (l0, l1)
        b.u(0, 1); b.u(0, 2)    // weighted pred / bipred
        b.se(0); b.se(0); b.se(0)   // pic_init_qp/qs minus26, chroma_qp_index_offset
        b.u(1, 1)               // deblocking_filter_control_present_flag
        b.u(0, 1)               // constrained_intra_pred_flag
        b.u(0, 1)               // redundant_pic_cnt_present_flag
        b.trailing()
        return [0x28] + Self.escape(b.bytes)
    }

    // MARK: - Input

    /// Loads a 32-bit BGRA picture (width × height) and converts it to
    /// YUV 4:2:0 (BT.601, video range), replicating the edges into the padding.
    func loadBGRA(_ base: UnsafePointer<UInt8>, bytesPerRow: Int) {
        let w: Int = width, h: Int = height, ls: Int = lumaStride, cs: Int = chromaStride
        srcY.withUnsafeMutableBufferPointer { (Y: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
            srcU.withUnsafeMutableBufferPointer { (U: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
                srcV.withUnsafeMutableBufferPointer { (V: inout UnsafeMutableBufferPointer<UInt8>) -> Void in
                    Self.convertBGRA(base, bytesPerRow: bytesPerRow, width: w, height: h,
                                     lumaStride: ls, chromaStride: cs, y: Y, u: U, v: V)
                }
            }
        }
        padEdges()
    }

    /// BT.601 video-range luma from one pixel.
    @inline(__always)
    private static func luma(_ r: Int, _ g: Int, _ b: Int) -> UInt8 {
        let r66: Int = 66 * r
        let g129: Int = 129 * g
        let b25: Int = 25 * b
        let sum: Int = r66 + g129 + b25 + 128
        return UInt8((sum >> 8) + 16)
    }

    /// BT.601 video-range chroma (Cb for coefficients -38/-74/112, Cr for 112/-94/-18).
    @inline(__always)
    private static func chroma(_ r: Int, _ g: Int, _ b: Int, _ kr: Int, _ kg: Int, _ kb: Int) -> UInt8 {
        let sum: Int = kr * r + kg * g + kb * b + 128
        let value: Int = (sum >> 8) + 128
        return UInt8(Swift.max(0, Swift.min(255, value)))
    }

    private static func convertBGRA(_ base: UnsafePointer<UInt8>, bytesPerRow: Int, width w: Int, height h: Int,
                                    lumaStride ls: Int, chromaStride cs: Int,
                                    y Y: UnsafeMutableBufferPointer<UInt8>,
                                    u U: UnsafeMutableBufferPointer<UInt8>,
                                    v V: UnsafeMutableBufferPointer<UInt8>) {
        var y: Int = 0
        while y < h {
            var x: Int = 0
            while x < w {
                var sr: Int = 0, sg: Int = 0, sb: Int = 0
                for dy in 0..<2 {
                    let row: UnsafePointer<UInt8> = base + (y + dy) * bytesPerRow
                    for dx in 0..<2 {
                        let p: UnsafePointer<UInt8> = row + (x + dx) * 4
                        let b: Int = Int(p[0])
                        let g: Int = Int(p[1])
                        let r: Int = Int(p[2])
                        let yi: Int = (y + dy) * ls + x + dx
                        Y[yi] = luma(r, g, b)
                        sr += r; sg += g; sb += b
                    }
                }
                let r: Int = (sr + 2) >> 2
                let g: Int = (sg + 2) >> 2
                let b: Int = (sb + 2) >> 2
                let ci: Int = (y >> 1) * cs + (x >> 1)
                U[ci] = chroma(r, g, b, -38, -74, 112)
                V[ci] = chroma(r, g, b, 112, -94, -18)
                x += 2
            }
            y += 2
        }
    }

    /// Copies the last real column/row into the macroblock padding.
    func padEdges() {
        let ls = lumaStride, cs = chromaStride
        let padH = mbH * 16, cw = width / 2, ch = height / 2
        for y in 0..<height where width < ls {
            let v = srcY[y * ls + width - 1]
            for x in width..<ls { srcY[y * ls + x] = v }
        }
        for y in height..<padH {
            for x in 0..<ls { srcY[y * ls + x] = srcY[(height - 1) * ls + x] }
        }
        for plane in 0..<2 {
            var p = plane == 0 ? srcU : srcV
            for y in 0..<ch where cw < cs {
                let v = p[y * cs + cw - 1]
                for x in cw..<cs { p[y * cs + x] = v }
            }
            for y in ch..<(mbH * 8) {
                for x in 0..<cs { p[y * cs + x] = p[(ch - 1) * cs + x] }
            }
            if plane == 0 { srcU = p } else { srcV = p }
        }
    }

    // MARK: - Encoding

    /// Encodes the current source picture. Returns one slice NAL (header
    /// byte included, emulation-prevented, no start code).
    func encode(forceIDR: Bool) -> (nal: [UInt8], isIDR: Bool) {
        let idr = forceIDR || !hasReference
        if idr {
            frameNum = 0
            picCount = 0
        }
        let sliceQP = max(0, min(51, qp))
        var b = BitWriter()
        b.ue(0)                         // first_mb_in_slice
        b.ue(idr ? 7 : 5)               // slice_type I / P (all slices same type)
        b.ue(0)                         // pic_parameter_set_id
        b.u(frameNum, 5)
        if idr { b.ue(idrPicId) }
        b.u((picCount * 2) & 63, 6)     // pic_order_cnt_lsb
        if !idr {
            b.u(0, 1)                   // num_ref_idx_active_override_flag
            b.u(0, 1)                   // ref_pic_list_modification_flag_l0
        }
        if idr {
            b.u(0, 1); b.u(0, 1)        // no_output_of_prior_pics, long_term_reference
        } else {
            b.u(0, 1)                   // adaptive_ref_pic_marking_mode_flag
        }
        b.se(sliceQP - 26)              // slice_qp_delta
        b.ue(1)                         // disable_deblocking_filter_idc = 1 (off)

        var skipRun = 0
        var skipped = 0
        for my in 0..<mbH {
            for mx in 0..<mbW {
                if !idr && canSkip(mx, my) {
                    markSkipped(mx, my)
                    skipRun += 1
                    skipped += 1
                    continue
                }
                if !idr {
                    b.ue(skipRun)
                    skipRun = 0
                }
                encodeIntraMB(mx, my, qp: sliceQP, pSlice: !idr, into: &b)
            }
        }
        if !idr && skipRun > 0 { b.ue(skipRun) }
        b.trailing()

        if idr { idrPicId = (idrPicId + 1) % 2 }
        frameNum = (frameNum + 1) % 32
        picCount += 1
        hasReference = true
        prevY = srcY
        prevU = srcU
        prevV = srcV
        lastSkipped = skipped
        let header: UInt8 = idr ? 0x65 : 0x41
        return ([header] + Self.escape(b.bytes), idr)
    }

    /// Forgets the reference so the next picture is an IDR.
    func reset() { hasReference = false }

    // MARK: - Macroblock decisions

    private func canSkip(_ mx: Int, _ my: Int) -> Bool {
        matches(mx, my, recY, recU, recV, threshold: skipThreshold)
            || matches(mx, my, prevY, prevU, prevV, threshold: staticThreshold)
    }

    /// True when the source macroblock is within `t` of the given picture.
    private func matches(_ mx: Int, _ my: Int, _ refY: [UInt8], _ refU: [UInt8], _ refV: [UInt8],
                         threshold t: Int) -> Bool {
        let ls = lumaStride, cs = chromaStride
        for y in 0..<16 {
            let row = (my * 16 + y) * ls + mx * 16
            for x in 0..<16 where abs(Int(srcY[row + x]) - Int(refY[row + x])) > t { return false }
        }
        for y in 0..<8 {
            let row = (my * 8 + y) * cs + mx * 8
            for x in 0..<8 {
                if abs(Int(srcU[row + x]) - Int(refU[row + x])) > t { return false }
                if abs(Int(srcV[row + x]) - Int(refV[row + x])) > t { return false }
            }
        }
        return true
    }

    private func markSkipped(_ mx: Int, _ my: Int) {
        let gw = mbW * 4
        for by in 0..<4 {
            for bx in 0..<4 {
                let g = (my * 4 + by) * gw + mx * 4 + bx
                tcY[g] = 0
                modes[g] = 2
            }
        }
        let cgw = mbW * 2
        for by in 0..<2 {
            for bx in 0..<2 {
                tcU[(my * 2 + by) * cgw + mx * 2 + bx] = 0
                tcV[(my * 2 + by) * cgw + mx * 2 + bx] = 0
            }
        }
    }

    // MARK: - Intra 4×4 macroblock

    private func encodeIntraMB(_ mx: Int, _ my: Int, qp: Int, pSlice: Bool, into b: inout BitWriter) {
        let ls = lumaStride
        let gw = mbW * 4
        var lumaLevels = [[Int32]](repeating: [], count: 16)   // zig-zag order
        var blockModes = [Int](repeating: 2, count: 16)
        var cbpLuma = 0

        // Pass 1: decide, transform, quantise and reconstruct every 4×4
        // block in decoding order (later blocks predict from earlier ones).
        for blk in 0..<16 {
            let b8 = blk >> 2, sub = blk & 3
            let bx = (b8 & 1) * 2 + (sub & 1)
            let by = (b8 >> 1) * 2 + (sub >> 1)
            let gx = mx * 4 + bx, gy = my * 4 + by
            let px = gx * 4, py = gy * 4
            let hasTop = py > 0, hasLeft = px > 0

            var top = [Int](repeating: 0, count: 4)
            var left = [Int](repeating: 0, count: 4)
            if hasTop { for i in 0..<4 { top[i] = Int(recY[(py - 1) * ls + px + i]) } }
            if hasLeft { for i in 0..<4 { left[i] = Int(recY[(py + i) * ls + px - 1]) } }
            let st = top.reduce(0, +), sl = left.reduce(0, +)
            let dc: Int
            if hasTop && hasLeft { dc = (st + sl + 4) >> 3 }
            else if hasLeft { dc = (sl + 2) >> 2 }
            else if hasTop { dc = (st + 2) >> 2 }
            else { dc = 128 }

            func pred(_ mode: Int, _ x: Int, _ y: Int) -> Int {
                switch mode {
                case 0: return top[x]
                case 1: return left[y]
                default: return dc
                }
            }

            var candidates = [2]
            if hasTop { candidates.append(0) }
            if hasLeft { candidates.append(1) }
            var bestMode = 2
            var bestCost = Int.max
            for mode in candidates {
                var cost = 0
                for y in 0..<4 {
                    for x in 0..<4 { cost += abs(Int(srcY[(py + y) * ls + px + x]) - pred(mode, x, y)) }
                }
                if cost < bestCost { bestCost = cost; bestMode = mode }
            }

            var res = [Int32](repeating: 0, count: 16)
            for y in 0..<4 {
                for x in 0..<4 { res[y * 4 + x] = Int32(Int(srcY[(py + y) * ls + px + x]) - pred(bestMode, x, y)) }
            }
            let coef = Self.forward4x4(res)
            var levels = [Int32](repeating: 0, count: 16)          // raster
            var any = false
            for r in 0..<16 {
                levels[r] = Self.quantize(coef[r], qp: qp, cls: Self.posClass[r], intra: true)
                if levels[r] != 0 { any = true }
            }
            if any { cbpLuma |= 1 << b8 }

            // Reconstruct exactly like the decoder.
            var d = [Int32](repeating: 0, count: 16)
            if any {
                for r in 0..<16 { d[r] = Self.dequant(levels[r], qp: qp, cls: Self.posClass[r]) }
            }
            let rr = any ? Self.inverse4x4(d) : d
            for y in 0..<4 {
                for x in 0..<4 {
                    let v = pred(bestMode, x, y) + Int(rr[y * 4 + x])
                    recY[(py + y) * ls + px + x] = UInt8(max(0, min(255, v)))
                }
            }

            lumaLevels[blk] = Self.zigzag.map { levels[$0] }
            blockModes[blk] = bestMode
            modes[gy * gw + gx] = bestMode
        }

        // Chroma
        let qpc = Self.chromaQP(qp)
        let chromaMode = chooseChromaMode(mx, my)
        let u = codeChroma(plane: 0, mx, my, mode: chromaMode, qpc: qpc)
        let v = codeChroma(plane: 1, mx, my, mode: chromaMode, qpc: qpc)
        var cbpChroma = 0
        if u.anyAC || v.anyAC { cbpChroma = 2 }
        else if u.anyDC || v.anyDC { cbpChroma = 1 }
        let cbp = cbpLuma | (cbpChroma << 4)

        // Pass 2: write the macroblock.
        b.ue(pSlice ? 5 : 0)            // mb_type I_NxN
        for blk in 0..<16 {
            let b8 = blk >> 2, sub = blk & 3
            let gx = mx * 4 + (b8 & 1) * 2 + (sub & 1)
            let gy = my * 4 + (b8 >> 1) * 2 + (sub >> 1)
            let predicted = (gx == 0 || gy == 0) ? 2 : min(modes[gy * gw + gx - 1], modes[(gy - 1) * gw + gx])
            let mode = blockModes[blk]
            if mode == predicted {
                b.u(1, 1)
            } else {
                b.u(0, 1)
                b.u(mode < predicted ? mode : mode - 1, 3)
            }
        }
        b.ue(chromaMode)
        b.ue(Self.intraCbpCode[cbp])

        // Clear this macroblock's coefficient counts before nC lookups.
        for by in 0..<4 { for bx in 0..<4 { tcY[(my * 4 + by) * gw + mx * 4 + bx] = 0 } }
        let cgw = mbW * 2
        for by in 0..<2 {
            for bx in 0..<2 {
                tcU[(my * 2 + by) * cgw + mx * 2 + bx] = 0
                tcV[(my * 2 + by) * cgw + mx * 2 + bx] = 0
            }
        }
        guard cbp > 0 else { return }
        b.se(0)                         // mb_qp_delta

        for blk in 0..<16 where cbpLuma & (1 << (blk >> 2)) != 0 {
            let b8 = blk >> 2, sub = blk & 3
            let gx = mx * 4 + (b8 & 1) * 2 + (sub & 1)
            let gy = my * 4 + (b8 >> 1) * 2 + (sub >> 1)
            let nC = Self.nC(grid: tcY, gw: gw, gx: gx, gy: gy)
            tcY[gy * gw + gx] = Self.writeResidual(&b, lumaLevels[blk], maxNum: 16, nC: nC)
        }
        if cbpChroma > 0 {
            _ = Self.writeResidual(&b, u.dc, maxNum: 4, nC: -1)
            _ = Self.writeResidual(&b, v.dc, maxNum: 4, nC: -1)
        }
        if cbpChroma == 2 {
            for (plane, data) in [(0, u), (1, v)] {
                for blk in 0..<4 {
                    let gx = mx * 2 + (blk & 1), gy = my * 2 + (blk >> 1)
                    let grid = plane == 0 ? tcU : tcV
                    let nC = Self.nC(grid: grid, gw: cgw, gx: gx, gy: gy)
                    let total = Self.writeResidual(&b, data.ac[blk], maxNum: 15, nC: nC)
                    if plane == 0 { tcU[gy * cgw + gx] = total } else { tcV[gy * cgw + gx] = total }
                }
            }
        }
    }

    private static func nC(grid: [Int], gw: Int, gx: Int, gy: Int) -> Int {
        let hasA = gx > 0, hasB = gy > 0
        let nA = hasA ? grid[gy * gw + gx - 1] : 0
        let nB = hasB ? grid[(gy - 1) * gw + gx] : 0
        if hasA && hasB { return (nA + nB + 1) >> 1 }
        if hasA { return nA }
        if hasB { return nB }
        return 0
    }

    // MARK: - Chroma

    /// 0 = DC, 1 = horizontal, 2 = vertical (same mode for Cb and Cr).
    private func chooseChromaMode(_ mx: Int, _ my: Int) -> Int {
        var candidates = [0]
        if mx > 0 { candidates.append(1) }
        if my > 0 { candidates.append(2) }
        var best = 0, bestCost = Int.max
        for mode in candidates {
            var cost = 0
            for plane in 0..<2 {
                let pred = chromaPrediction(plane: plane, mx, my, mode: mode)
                let src = plane == 0 ? srcU : srcV
                for y in 0..<8 {
                    for x in 0..<8 { cost += abs(Int(src[(my * 8 + y) * chromaStride + mx * 8 + x]) - pred[y * 8 + x]) }
                }
            }
            if cost < bestCost { bestCost = cost; best = mode }
        }
        return best
    }

    private func chromaPrediction(plane: Int, _ mx: Int, _ my: Int, mode: Int) -> [Int] {
        let rec = plane == 0 ? recU : recV
        let cs = chromaStride
        let px = mx * 8, py = my * 8
        let hasTop = my > 0, hasLeft = mx > 0
        var top = [Int](repeating: 0, count: 8)
        var left = [Int](repeating: 0, count: 8)
        if hasTop { for i in 0..<8 { top[i] = Int(rec[(py - 1) * cs + px + i]) } }
        if hasLeft { for i in 0..<8 { left[i] = Int(rec[(py + i) * cs + px - 1]) } }
        var out = [Int](repeating: 128, count: 64)
        switch mode {
        case 1:
            for y in 0..<8 { for x in 0..<8 { out[y * 8 + x] = left[y] } }
        case 2:
            for y in 0..<8 { for x in 0..<8 { out[y * 8 + x] = top[x] } }
        default:
            // DC per 4×4 block with the spec's neighbour rules (8.3.4.1–3).
            for blk in 0..<4 {
                let xO = (blk & 1) * 4, yO = (blk >> 1) * 4
                var sT = 0, sL = 0
                for i in 0..<4 { sT += top[xO + i]; sL += left[yO + i] }
                var dc = 128
                if (xO == 0 && yO == 0) || (xO > 0 && yO > 0) {
                    if hasTop && hasLeft { dc = (sT + sL + 4) >> 3 }
                    else if hasLeft { dc = (sL + 2) >> 2 }
                    else if hasTop { dc = (sT + 2) >> 2 }
                } else if xO > 0 {
                    if hasTop { dc = (sT + 2) >> 2 }
                    else if hasLeft { dc = (sL + 2) >> 2 }
                } else {
                    if hasLeft { dc = (sL + 2) >> 2 }
                    else if hasTop { dc = (sT + 2) >> 2 }
                }
                for y in 0..<4 { for x in 0..<4 { out[(yO + y) * 8 + xO + x] = dc } }
            }
        }
        return out
    }

    private struct ChromaCoded {
        var dc: [Int32]         // 4 levels, raster c00 c01 c10 c11
        var ac: [[Int32]]       // 4 blocks × 15 levels (zig-zag 1...15)
        var anyDC: Bool
        var anyAC: Bool
    }

    private func codeChroma(plane: Int, _ mx: Int, _ my: Int, mode: Int, qpc: Int) -> ChromaCoded {
        let cs = chromaStride
        let pred = chromaPrediction(plane: plane, mx, my, mode: mode)
        let src = plane == 0 ? srcU : srcV
        var dcW = [Int32](repeating: 0, count: 4)
        var acRaster = [[Int32]](repeating: [Int32](repeating: 0, count: 16), count: 4)
        var anyAC = false
        for blk in 0..<4 {
            let xO = (blk & 1) * 4, yO = (blk >> 1) * 4
            var res = [Int32](repeating: 0, count: 16)
            for y in 0..<4 {
                for x in 0..<4 {
                    let s = Int(src[(my * 8 + yO + y) * cs + mx * 8 + xO + x])
                    res[y * 4 + x] = Int32(s - pred[(yO + y) * 8 + xO + x])
                }
            }
            let coef = Self.forward4x4(res)
            dcW[blk] = coef[0]
            for r in 1..<16 {
                let l = Self.quantize(coef[r], qp: qpc, cls: Self.posClass[r], intra: true)
                acRaster[blk][r] = l
                if l != 0 { anyAC = true }
            }
        }
        // 2×2 Hadamard on the DCs, then quantise.
        let f = Self.hadamard2x2(dcW)
        let qbits = 15 + qpc / 6
        let mf = Int(Self.mf[qpc % 6][0])
        let round = (1 << qbits) / 3
        var dcLevels = [Int32](repeating: 0, count: 4)
        var anyDC = false
        for i in 0..<4 {
            let a = Int(abs(f[i]))
            var l = Int32((a * mf + 2 * round) >> (qbits + 1))
            l = min(l, 2047)
            dcLevels[i] = f[i] < 0 ? -l : l
            if l != 0 { anyDC = true }
        }
        // Reconstruct with the AC computed here: when neither plane has AC
        // it is all zero, and with cbp chroma = 2 both planes' AC are sent,
        // so this always equals what the decoder gets.
        let g = Self.hadamard2x2(dcLevels)
        let scale = Int(16 * Self.v[qpc % 6][0])
        var dcC = [Int32](repeating: 0, count: 4)
        for i in 0..<4 { dcC[i] = Int32((Int(g[i]) * scale << (qpc / 6)) >> 5) }

        var rec = plane == 0 ? recU : recV
        for blk in 0..<4 {
            let xO = (blk & 1) * 4, yO = (blk >> 1) * 4
            var d = [Int32](repeating: 0, count: 16)
            d[0] = dcC[blk]
            for r in 1..<16 { d[r] = Self.dequant(acRaster[blk][r], qp: qpc, cls: Self.posClass[r]) }
            let rr = Self.inverse4x4(d)
            for y in 0..<4 {
                for x in 0..<4 {
                    let val = pred[(yO + y) * 8 + xO + x] + Int(rr[y * 4 + x])
                    rec[(my * 8 + yO + y) * cs + mx * 8 + xO + x] = UInt8(max(0, min(255, val)))
                }
            }
        }
        if plane == 0 { recU = rec } else { recV = rec }

        let ac = acRaster.map { raster in Self.zigzag.dropFirst().map { raster[$0] } }
        return ChromaCoded(dc: dcLevels, ac: ac, anyDC: anyDC, anyAC: anyAC)
    }

    // MARK: - Transforms and quantisation

    static let zigzag = [0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15]
    static let posClass = [0, 2, 0, 2, 2, 1, 2, 1, 0, 2, 0, 2, 2, 1, 2, 1]
    static let mf: [[Int32]] = [[13107, 5243, 8066], [11916, 4660, 7490], [10082, 4194, 6554],
                                [9362, 3647, 5825], [8192, 3355, 5243], [7282, 2893, 4559]]
    static let v: [[Int32]] = [[10, 16, 13], [11, 18, 14], [13, 20, 16],
                               [14, 23, 18], [16, 25, 20], [18, 29, 23]]

    static func chromaQP(_ qp: Int) -> Int {
        let table = [29, 30, 31, 32, 32, 33, 34, 34, 35, 35, 36, 36, 37, 37, 37, 38, 38, 38, 39, 39, 39, 39]
        return qp < 30 ? qp : table[min(qp, 51) - 30]
    }

    static func forward4x4(_ x: [Int32]) -> [Int32] {
        var t = [Int32](repeating: 0, count: 16)
        for i in 0..<4 {
            let a = x[i * 4], b = x[i * 4 + 1], c = x[i * 4 + 2], d = x[i * 4 + 3]
            let s03 = a + d, d03 = a - d, s12 = b + c, d12 = b - c
            t[i * 4] = s03 + s12
            t[i * 4 + 1] = 2 * d03 + d12
            t[i * 4 + 2] = s03 - s12
            t[i * 4 + 3] = d03 - 2 * d12
        }
        var o = [Int32](repeating: 0, count: 16)
        for j in 0..<4 {
            let a = t[j], b = t[4 + j], c = t[8 + j], d = t[12 + j]
            let s03 = a + d, d03 = a - d, s12 = b + c, d12 = b - c
            o[j] = s03 + s12
            o[4 + j] = 2 * d03 + d12
            o[8 + j] = s03 - s12
            o[12 + j] = d03 - 2 * d12
        }
        return o
    }

    /// Decoder-exact inverse transform (8.5.12), including the final (x+32)>>6.
    static func inverse4x4(_ d: [Int32]) -> [Int32] {
        var f = [Int32](repeating: 0, count: 16)
        for i in 0..<4 {
            let d0 = d[i * 4], d1 = d[i * 4 + 1], d2 = d[i * 4 + 2], d3 = d[i * 4 + 3]
            let e = d0 + d2, ff = d0 - d2, g = (d1 >> 1) - d3, h = d1 + (d3 >> 1)
            f[i * 4] = e + h
            f[i * 4 + 1] = ff + g
            f[i * 4 + 2] = ff - g
            f[i * 4 + 3] = e - h
        }
        var r = [Int32](repeating: 0, count: 16)
        for j in 0..<4 {
            let d0 = f[j], d1 = f[4 + j], d2 = f[8 + j], d3 = f[12 + j]
            let e = d0 + d2, ff = d0 - d2, g = (d1 >> 1) - d3, h = d1 + (d3 >> 1)
            r[j] = (e + h + 32) >> 6
            r[4 + j] = (ff + g + 32) >> 6
            r[8 + j] = (ff - g + 32) >> 6
            r[12 + j] = (e - h + 32) >> 6
        }
        return r
    }

    static func hadamard2x2(_ c: [Int32]) -> [Int32] {
        [c[0] + c[1] + c[2] + c[3],
         c[0] - c[1] + c[2] - c[3],
         c[0] + c[1] - c[2] - c[3],
         c[0] - c[1] - c[2] + c[3]]
    }

    static func quantize(_ w: Int32, qp: Int, cls: Int, intra: Bool) -> Int32 {
        let qbits = 15 + qp / 6
        let round = intra ? (1 << qbits) / 3 : (1 << qbits) / 6
        let a = Int(abs(w))
        let l = Int32(min((a * Int(mf[qp % 6][cls]) + round) >> qbits, 2047))
        return w < 0 ? -l : l
    }

    static func dequant(_ level: Int32, qp: Int, cls: Int) -> Int32 {
        (level * v[qp % 6][cls]) << Int32(qp / 6)
    }

    // MARK: - CAVLC

    /// Writes one residual block; `coeffs` is in scan order with `maxNum`
    /// entries. Returns TotalCoeff.
    @discardableResult
    static func writeResidual(_ b: inout BitWriter, _ coeffs: [Int32], maxNum: Int, nC: Int) -> Int {
        var levels: [Int] = []          // non-zero levels, highest frequency first
        var runs: [Int] = []            // zeros directly below each of them
        var lastNZ = -1
        for i in 0..<maxNum where coeffs[i] != 0 { lastNZ = i }
        var i = lastNZ
        while i >= 0 {
            if coeffs[i] != 0 {
                levels.append(Int(coeffs[i]))
                var j = i - 1
                var r = 0
                while j >= 0 && coeffs[j] == 0 { r += 1; j -= 1 }
                runs.append(r)
                i = j
            } else {
                i -= 1
            }
        }
        let total = levels.count
        var t1 = 0
        for l in levels {
            if t1 < 3 && abs(l) == 1 { t1 += 1 } else { break }
        }

        if nC == -1 {
            let k = total * 4 + t1
            b.u(Int(chromaDCTokenBits[k]), Int(chromaDCTokenLen[k]))
        } else {
            let table = nC < 2 ? 0 : (nC < 4 ? 1 : (nC < 8 ? 2 : 3))
            let k = total * 4 + t1
            b.u(Int(tokenBits[table][k]), Int(tokenLen[table][k]))
        }
        guard total > 0 else { return 0 }

        for k in 0..<t1 { b.u(levels[k] < 0 ? 1 : 0, 1) }

        var suffixLength = (total > 10 && t1 < 3) ? 1 : 0
        for k in t1..<total {
            let level = levels[k]
            var code = level > 0 ? 2 * level - 2 : -2 * level - 1
            if k == t1 && t1 < 3 { code -= 2 }
            if suffixLength == 0 {
                if code < 14 {
                    b.u(1, code + 1)
                } else if code < 30 {
                    b.u(1, 15)
                    b.u(code - 14, 4)
                } else {
                    b.u(1, 16)
                    b.u(code - 30, 12)
                }
            } else {
                if code < (15 << suffixLength) {
                    b.u(1, (code >> suffixLength) + 1)
                    b.u(code & ((1 << suffixLength) - 1), suffixLength)
                } else {
                    b.u(1, 16)
                    b.u(code - (15 << suffixLength), 12)
                }
            }
            if suffixLength == 0 { suffixLength = 1 }
            if abs(level) > (3 << (suffixLength - 1)) && suffixLength < 6 { suffixLength += 1 }
        }

        var zerosLeft = 0
        if total < maxNum {
            let tz = lastNZ + 1 - total
            zerosLeft = tz
            if nC == -1 {
                b.u(Int(chromaDCZerosBits[total - 1][tz]), Int(chromaDCZerosLen[total - 1][tz]))
            } else {
                b.u(Int(zerosBits[total - 1][tz]), Int(zerosLen[total - 1][tz]))
            }
        }
        for k in 0..<(total - 1) {
            guard zerosLeft > 0 else { break }
            let r = runs[k]
            let row = min(zerosLeft, 7) - 1
            b.u(Int(runBits[row][r]), Int(runLen[row][r]))
            zerosLeft -= r
        }
        return total
    }

    /// coded_block_pattern → codeNum for Intra 4×4 macroblocks (inverse of Table 9-4).
    static let intraCbpCode: [Int] = {
        let codeToCbp = [47, 31, 15, 0, 23, 27, 29, 30, 7, 11, 13, 14, 39, 43, 45, 46,
                         16, 3, 5, 10, 12, 19, 21, 26, 28, 35, 37, 42, 44, 1, 2, 4,
                         8, 17, 18, 20, 24, 6, 9, 22, 25, 32, 33, 34, 36, 40, 38, 41]
        var out = [Int](repeating: 0, count: 48)
        for (code, cbp) in codeToCbp.enumerated() { out[cbp] = code }
        return out
    }()

    // coeff_token, indexed [TotalCoeff * 4 + TrailingOnes], for 0≤nC<2, 2≤nC<4, 4≤nC<8, 8≤nC.
    static let tokenLen: [[UInt8]] = [
        [1, 0, 0, 0, 6, 2, 0, 0, 8, 6, 3, 0, 9, 8, 7, 5, 10, 9, 8, 6,
         11, 10, 9, 7, 13, 11, 10, 8, 13, 13, 11, 9, 13, 13, 13, 10,
         14, 14, 13, 11, 14, 14, 14, 13, 15, 15, 14, 14, 15, 15, 15, 14,
         16, 15, 15, 15, 16, 16, 16, 15, 16, 16, 16, 16, 16, 16, 16, 16],
        [2, 0, 0, 0, 6, 2, 0, 0, 6, 5, 3, 0, 7, 6, 6, 4, 8, 6, 6, 4,
         8, 7, 7, 5, 9, 8, 8, 6, 11, 9, 9, 6, 11, 11, 11, 7,
         12, 11, 11, 9, 12, 12, 12, 11, 12, 12, 12, 11, 13, 13, 13, 12,
         13, 13, 13, 13, 13, 14, 13, 13, 14, 14, 14, 13, 14, 14, 14, 14],
        [4, 0, 0, 0, 6, 4, 0, 0, 6, 5, 4, 0, 6, 5, 5, 4, 7, 5, 5, 4,
         7, 5, 5, 4, 7, 6, 6, 4, 7, 6, 6, 4, 8, 7, 7, 5,
         8, 8, 7, 6, 9, 8, 8, 7, 9, 9, 8, 8, 9, 9, 9, 8,
         10, 9, 9, 9, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10, 10],
        [6, 0, 0, 0, 6, 6, 0, 0, 6, 6, 6, 0, 6, 6, 6, 6, 6, 6, 6, 6,
         6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
         6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6,
         6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6],
    ]
    static let tokenBits: [[UInt8]] = [
        [1, 0, 0, 0, 5, 1, 0, 0, 7, 4, 1, 0, 7, 6, 5, 3, 7, 6, 5, 3,
         7, 6, 5, 4, 15, 6, 5, 4, 11, 14, 5, 4, 8, 10, 13, 4,
         15, 14, 9, 4, 11, 10, 13, 12, 15, 14, 9, 12, 11, 10, 13, 8,
         15, 1, 9, 12, 11, 14, 13, 8, 7, 10, 9, 12, 4, 6, 5, 8],
        [3, 0, 0, 0, 11, 2, 0, 0, 7, 7, 3, 0, 7, 10, 9, 5, 7, 6, 5, 4,
         4, 6, 5, 6, 7, 6, 5, 8, 15, 6, 5, 4, 11, 14, 13, 4,
         15, 10, 9, 4, 11, 14, 13, 12, 8, 10, 9, 8, 15, 14, 13, 12,
         11, 10, 9, 12, 7, 11, 6, 8, 9, 8, 10, 1, 7, 6, 5, 4],
        [15, 0, 0, 0, 15, 14, 0, 0, 11, 15, 13, 0, 8, 12, 14, 12, 15, 10, 11, 11,
         11, 8, 9, 10, 9, 14, 13, 9, 8, 10, 9, 8, 15, 14, 13, 13,
         11, 14, 10, 12, 15, 10, 13, 12, 11, 14, 9, 12, 8, 10, 13, 8,
         13, 7, 9, 12, 9, 12, 11, 10, 5, 8, 7, 6, 1, 4, 3, 2],
        [3, 0, 0, 0, 0, 1, 0, 0, 4, 5, 6, 0, 8, 9, 10, 11, 12, 13, 14, 15,
         16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31,
         32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47,
         48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63],
    ]
    static let chromaDCTokenLen: [UInt8] = [2, 0, 0, 0, 6, 1, 0, 0, 6, 6, 3, 0, 6, 7, 7, 6, 6, 8, 8, 7]
    static let chromaDCTokenBits: [UInt8] = [1, 0, 0, 0, 7, 1, 0, 0, 4, 6, 1, 0, 3, 3, 2, 5, 2, 3, 2, 0]

    // total_zeros for 4×4 blocks, [TotalCoeff-1][total_zeros]
    static let zerosLen: [[UInt8]] = [
        [1, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 9],
        [3, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 6, 6, 6, 6],
        [4, 3, 3, 3, 4, 4, 3, 3, 4, 5, 5, 6, 5, 6],
        [5, 3, 4, 4, 3, 3, 3, 4, 3, 4, 5, 5, 5],
        [4, 4, 4, 3, 3, 3, 3, 3, 4, 5, 4, 5],
        [6, 5, 3, 3, 3, 3, 3, 3, 4, 3, 6],
        [6, 5, 3, 3, 3, 2, 3, 4, 3, 6],
        [6, 4, 5, 3, 2, 2, 3, 3, 6],
        [6, 6, 4, 2, 2, 3, 2, 5],
        [5, 5, 3, 2, 2, 2, 4],
        [4, 4, 3, 3, 1, 3],
        [4, 4, 2, 1, 3],
        [3, 3, 1, 2],
        [2, 2, 1],
        [1, 1],
    ]
    static let zerosBits: [[UInt8]] = [
        [1, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 1],
        [7, 6, 5, 4, 3, 5, 4, 3, 2, 3, 2, 3, 2, 1, 0],
        [5, 7, 6, 5, 4, 3, 4, 3, 2, 3, 2, 1, 1, 0],
        [3, 7, 5, 4, 6, 5, 4, 3, 3, 2, 2, 1, 0],
        [5, 4, 3, 7, 6, 5, 4, 3, 2, 1, 1, 0],
        [1, 1, 7, 6, 5, 4, 3, 2, 1, 1, 0],
        [1, 1, 5, 4, 3, 3, 2, 1, 1, 0],
        [1, 1, 1, 3, 3, 2, 2, 1, 0],
        [1, 0, 1, 3, 2, 1, 1, 1],
        [1, 0, 1, 3, 2, 1, 1],
        [0, 1, 1, 2, 1, 3],
        [0, 1, 1, 1, 1],
        [0, 1, 1, 1],
        [0, 1, 1],
        [0, 1],
    ]
    static let chromaDCZerosLen: [[UInt8]] = [[1, 2, 3, 3], [1, 2, 2], [1, 1]]
    static let chromaDCZerosBits: [[UInt8]] = [[1, 1, 1, 0], [1, 1, 0], [1, 0]]

    // run_before, [min(zerosLeft,7)-1][run_before]
    static let runLen: [[UInt8]] = [
        [1, 1], [1, 2, 2], [2, 2, 2, 2], [2, 2, 2, 3, 3], [2, 2, 3, 3, 3, 3], [2, 3, 3, 3, 3, 3, 3],
        [3, 3, 3, 3, 3, 3, 3, 4, 5, 6, 7, 8, 9, 10, 11],
    ]
    static let runBits: [[UInt8]] = [
        [1, 0], [1, 1, 0], [3, 2, 1, 0], [3, 2, 1, 1, 0], [3, 2, 3, 2, 1, 0], [3, 0, 1, 3, 2, 5, 4],
        [7, 6, 5, 4, 3, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1],
    ]

    // MARK: - NAL helpers

    /// Inserts emulation-prevention bytes (00 00 0x → 00 00 03 0x).
    static func escape(_ rbsp: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(rbsp.count + rbsp.count / 64 + 4)
        var zeros = 0
        for byte in rbsp {
            if zeros >= 2 && byte <= 3 {
                out.append(3)
                zeros = 0
            }
            out.append(byte)
            zeros = byte == 0 ? zeros + 1 : 0
        }
        return out
    }
}

/// MSB-first bit writer for H.264 syntax elements.
struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private var acc: UInt64 = 0
    private var count = 0

    /// Writes the low `n` bits of `value` (n ≤ 32).
    mutating func u(_ value: Int, _ n: Int) {
        guard n > 0 else { return }
        let mask: UInt64 = n >= 64 ? ~0 : (UInt64(1) << UInt64(n)) - 1
        acc = (acc << UInt64(n)) | (UInt64(truncatingIfNeeded: value) & mask)
        count += n
        while count >= 8 {
            count -= 8
            bytes.append(UInt8(truncatingIfNeeded: acc >> UInt64(count)))
        }
        acc &= count == 0 ? 0 : (UInt64(1) << UInt64(count)) - 1
    }

    mutating func ue(_ value: Int) {
        let x = value + 1
        let len = Int.bitWidth - x.leadingZeroBitCount
        u(0, len - 1)
        u(x, len)
    }

    mutating func se(_ value: Int) {
        ue(value > 0 ? 2 * value - 1 : -2 * value)
    }

    mutating func trailing() {
        u(1, 1)
        if count > 0 { u(0, 8 - count) }
    }
}
