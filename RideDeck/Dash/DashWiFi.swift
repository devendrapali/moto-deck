import Foundation
import NetworkExtension

/// Joins the dash Wi-Fi from inside the app, like the official RE app does
/// ("Moto Deck" Wants to Join Wi-Fi Network "RE_…"?). Without this, an
/// iPhone that already knows another network (home Wi-Fi, a hotspot) often
/// stays on it and the dash never answers.
///
/// Needs the Hotspot Configuration entitlement. Only the "wifi-join" IPA
/// from GitHub Actions carries it, and a free Apple ID may not be allowed
/// to sign it; without it iOS answers with an error and the rider joins the
/// dash Wi-Fi in iPhone Settings as before.
enum DashWiFi {
    enum Outcome {
        case joined          // iOS accepted (it may take a few seconds to switch)
        case alreadyJoined
        case declined        // rider tapped Cancel
        case unavailable(String)

        var logText: String {
            switch self {
            case .joined: return "Wi-Fi: iOS joined the dash network"
            case .alreadyJoined: return "Wi-Fi: already on the dash network"
            case .declined: return "Wi-Fi: join prompt cancelled"
            case .unavailable(let why): return "Wi-Fi: couldn't join from the app (\(why)) – join it in iPhone Settings"
            }
        }
    }

    /// Calls back on the main queue.
    static func join(ssid: String, password: String, completion: @escaping (Outcome) -> Void) {
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        // Stay joined while the app runs in the background (joinOnce would
        // drop the network as soon as the phone is locked).
        config.joinOnce = false
        NEHotspotConfigurationManager.shared.apply(config) { error in
            let outcome: Outcome
            if let error = error as NSError? {
                if error.domain == NEHotspotConfigurationErrorDomain {
                    switch NEHotspotConfigurationError(rawValue: error.code) {
                    case .alreadyAssociated: outcome = .alreadyJoined
                    case .userDenied: outcome = .declined
                    default: outcome = .unavailable("code \(error.code): \(error.localizedDescription)")
                    }
                } else {
                    outcome = .unavailable(error.localizedDescription)
                }
            } else {
                outcome = .joined
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }
}
