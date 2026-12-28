import Foundation
import Vision
import CoreGraphics

/// Reads the odometer from a photo of the dash with Apple's on-device text
/// recognition (no internet, no cost). The Tripper shows "47km ODO 17094km":
/// the number after "ODO" is the odometer, the one before it is the range.
/// Returns candidates, best first; the rider confirms before anything is saved.
enum OdometerReader {
    struct Candidate: Hashable {
        let km: Int
        let score: Int
    }

    /// A piece of recognised text and where it is (Vision's 0–1 coordinates).
    struct TextPiece {
        let text: String
        let box: CGRect
    }

    static func read(_ image: CGImage, current: Double?) async -> [Candidate] {
        let pieces = await recognise(image)
        return candidates(from: pieces, current: current)
    }

    static func recognise(_ image: CGImage) async -> [TextPiece] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let pieces = observations.compactMap { obs -> TextPiece? in
                    guard let top = obs.topCandidates(1).first else { return nil }
                    return TextPiece(text: top.string, box: obs.boundingBox)
                }
                continuation.resume(returning: pieces)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: [])
            }
        }
    }

    /// Whole numbers in the text, scored: right after "ODO" scores highest,
    /// then "km" after a 4+ digit number, then closeness to the app's own
    /// odometer. Decimals (trip meters) and times (08:43) are skipped.
    static func candidates(from pieces: [TextPiece], current: Double?) -> [Candidate] {
        let odoPieces = pieces.filter { $0.text.uppercased().contains("ODO") }
        var best: [Int: Int] = [:]
        for piece in pieces {
            let text = piece.text
            let upper = text.uppercased()
            let odoIndex = upper.range(of: "ODO")?.upperBound
            for match in numbers(in: text) {
                guard let value = match.value else { continue }
                var score = 0
                if let odoIndex, match.range.lowerBound >= odoIndex { score += 6 }
                if let odoIndex, match.range.upperBound <= text.index(before: odoIndex) { score -= 3 }
                if odoIndex == nil, odoPieces.contains(where: { isRight(of: $0.box, piece.box) }) { score += 5 }
                let after = text[match.range.upperBound...].trimmingCharacters(in: .whitespaces).lowercased()
                if after.hasPrefix("km") && value >= 1000 { score += 3 }
                if value >= 1000 { score += 1 }
                if let current, current > 0 {
                    let diff: Double = Double(value) - current
                    if diff > -300 && diff < 5000 { score += 3 }
                }
                best[value] = max(best[value] ?? Int.min, score)
            }
        }
        return best.map { Candidate(km: $0.key, score: $0.value) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.km > $1.km }
    }

    /// `piece` sits on the same line as `label` and to its right.
    private static func isRight(of label: CGRect, _ piece: CGRect) -> Bool {
        let sameLine: Bool = abs(label.midY - piece.midY) < max(label.height, piece.height)
        return sameLine && piece.minX >= label.midX
    }

    private struct NumberMatch {
        let range: Range<String.Index>
        let value: Int?
    }

    /// Digit runs (spaces and commas inside are allowed: "17 094", "17,094").
    private static func numbers(in text: String) -> [NumberMatch] {
        var result: [NumberMatch] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard text[i].isNumber else { i = text.index(after: i); continue }
            var j = i
            var digits = ""
            while j < text.endIndex {
                let c = text[j]
                if c.isNumber {
                    digits.append(c)
                } else if c == "," || c == " " {
                    let next = text.index(after: j)
                    guard next < text.endIndex, text[next].isNumber else { break }
                } else {
                    break
                }
                j = text.index(after: j)
            }
            // Skip times and decimals: "08:43", "123.4".
            let before: Character? = i > text.startIndex ? text[text.index(before: i)] : nil
            let afterChar: Character? = j < text.endIndex ? text[j] : nil
            let partOfOther = before == ":" || before == "." || afterChar == ":" || afterChar == "."
            let value: Int? = partOfOther || digits.count > 7 ? nil : Int(digits)
            result.append(NumberMatch(range: i..<j, value: value))
            i = j
        }
        return result
    }
}
