import Foundation

/// Tests & logs → "Gold bar after joystick": after a left/right press the
/// dash writes "ZOOM" where its battery, clock and temperature were. Opening
/// Navigation again on the bike brings them back (owner, 2026-12-31). These
/// are the ways to avoid that, to be tried on the bike. Not saved: every app
/// start is back on `normal`.
enum GoldBarTest: String, CaseIterable, Identifiable {
    case normal, noAnswer, startAgain, reopen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .noAnswer: return "No answer"
        case .startAgain: return "Start navigation again"
        case .reopen: return "Close and reopen"
        }
    }

    var detail: String {
        switch self {
        case .normal: return "How Moto Deck always works."
        case .noAnswer: return "Switches screens, but doesn't confirm the press to the dash."
        case .startAgain: return "Confirms the press, then repeats the \"navigation started\" message."
        case .reopen: return "Confirms the press, then stops the picture for a moment and starts it again."
        }
    }
}
