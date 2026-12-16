import Foundation
import ActivityKit

/// Shared between the app and the widget extension: describes the
/// lock-screen / Dynamic Island "Live Activity" shown while riding.
struct RideActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var speedKmh: Double
        var distanceKm: Double
        var nextTurnText: String?
        var nextTurnDistanceText: String?
        var maneuverSymbol: String?
        var dashConnected: Bool
    }

    var rideName: String
    var startDate: Date
}
