import Foundation
import AVFoundation

/// Speaks Google's turn instructions through the helmet intercom / phone,
/// ducking music while it talks. Works with the screen locked.
final class VoiceGuide: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Speaks only when "Voice guidance" is on (Settings). Every prompt goes
    /// through here, so the start-of-route and reroute announcements obey
    /// the switch too (they used to talk even with voice off).
    func speak(_ text: String) {
        guard AppSettings.voiceGuidance, !text.isEmpty else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-IN") ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synth.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if !synthesizer.isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// Opens Google Maps for phone-only navigation (voice keeps working with the
/// screen off), or shows a recorded ride there.
enum GoogleMapsLink {
    static func directions(stops: [String]) -> URL? {
        let clean = stops.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let destination = clean.last else { return nil }
        var comps = URLComponents(string: "https://www.google.com/maps/dir/")!
        var items = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "destination", value: destination),
            URLQueryItem(name: "travelmode", value: "driving"),
            URLQueryItem(name: "dir_action", value: "navigate"),
        ]
        if clean.count > 1 {
            items.append(URLQueryItem(name: "waypoints", value: clean.dropLast().joined(separator: "|")))
        }
        comps.queryItems = items
        return comps.url
    }

    static func route(points: [TrackPoint]) -> URL? {
        guard let first = points.first, let last = points.last, points.count > 1 else { return nil }
        let sampleCount = 3
        var waypoints: [String] = []
        for i in 1...sampleCount {
            let p = points[points.count * i / (sampleCount + 1)]
            waypoints.append(String(format: "%.5f,%.5f", p.lat, p.lon))
        }
        var comps = URLComponents(string: "https://www.google.com/maps/dir/")!
        comps.queryItems = [
            URLQueryItem(name: "api", value: "1"),
            URLQueryItem(name: "origin", value: String(format: "%.5f,%.5f", first.lat, first.lon)),
            URLQueryItem(name: "destination", value: String(format: "%.5f,%.5f", last.lat, last.lon)),
            URLQueryItem(name: "waypoints", value: waypoints.joined(separator: "|")),
            URLQueryItem(name: "travelmode", value: "driving"),
        ]
        return comps.url
    }

    static func place(lat: Double, lon: Double) -> URL? {
        URL(string: String(format: "https://www.google.com/maps/search/?api=1&query=%.6f,%.6f", lat, lon))
    }
}
