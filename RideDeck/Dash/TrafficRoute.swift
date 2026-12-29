import CoreGraphics

/// Finds where Google's traffic colours cover the route line, and how wide
/// they are there, so the blue is only widened under them and just enough
/// to show on both sides. Works in world pixels of the traffic tiles.
enum TrafficRoute {
    struct Run {
        var points: [CGPoint]
        /// Half the width of the colours along this part.
        var half: CGFloat
    }

    private static let step: CGFloat = 6
    private static let look = 14            // pixels to each side
    private static let mergeGap = 4         // samples
    private static let shortest = 5         // samples: skips crossing roads

    /// `line`: a connected piece of the route. `covered`: is there traffic colour here?
    static func runs(_ line: [CGPoint], covered: (CGPoint) -> Bool) -> [Run] {
        var points: [CGPoint] = []
        var widths: [CGFloat] = []
        for i in line.indices.dropFirst() {
            let a = line[i - 1], b = line[i]
            let dx: CGFloat = b.x - a.x, dy: CGFloat = b.y - a.y
            let length: CGFloat = hypot(dx, dy)
            guard length > 0.01 else { continue }
            let nx: CGFloat = -dy / length, ny: CGFloat = dx / length
            let count = max(1, Int(length / step))
            for k in 0..<count {
                let t: CGFloat = CGFloat(k) / CGFloat(count)
                let p = CGPoint(x: a.x + dx * t, y: a.y + dy * t)
                points.append(p)
                widths.append(halfWidth(at: p, nx: nx, ny: ny, covered: covered))
            }
        }
        if let last = line.last, let width = widths.last {
            points.append(last)
            widths.append(width)
        }

        var runs: [Run] = []
        var first: Int?
        var lastCovered = 0
        func close() {
            guard let start = first, lastCovered - start + 1 >= shortest else { return }
            let part = widths[start...lastCovered].filter { $0 > 0 }.sorted()
            runs.append(Run(points: Array(points[start...lastCovered]), half: part[part.count / 2]))
        }
        for i in widths.indices where widths[i] > 0 {
            if first != nil, i - lastCovered > mergeGap { close(); first = nil }
            if first == nil { first = i }
            lastCovered = i
        }
        close()
        return runs
    }

    /// How far the colours reach to the wider side; 0 = none at the line.
    /// A gap of up to 6 pixels (the middle of the road) is stepped over.
    private static func halfWidth(at p: CGPoint, nx: CGFloat, ny: CGFloat, covered: (CGPoint) -> Bool) -> CGFloat {
        var widest = 0
        for side in [CGFloat(1), CGFloat(-1)] {
            var reach = 0
            for i in 0...look {
                if i - reach > 6 { break }
                let d: CGFloat = CGFloat(i) * side
                if covered(CGPoint(x: p.x + nx * d, y: p.y + ny * d)) { reach = i }
            }
            widest = max(widest, reach)
        }
        return CGFloat(widest)
    }
}
