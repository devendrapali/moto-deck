import ActivityKit
import WidgetKit
import SwiftUI

struct RideLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideActivityAttributes.self) { context in
            LockScreenRideView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(Color.orange)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(Int(context.state.speedKmh.rounded()))")
                            .font(.title.bold())
                            .monospacedDigit()
                        Text("km/h")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "%.1f km", context.state.distanceKm))
                            .font(.headline)
                            .monospacedDigit()
                        Text(timerInterval: context.attributes.startDate...Date.distantFuture, countsDown: false)
                            .font(.caption)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let turn = context.state.nextTurnText {
                        HStack {
                            Image(systemName: context.state.maneuverSymbol ?? "arrow.up")
                            Text(turn).lineLimit(1)
                            Spacer()
                            Text(context.state.nextTurnDistanceText ?? "")
                                .monospacedDigit()
                        }
                        .font(.subheadline)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.maneuverSymbol ?? "speedometer")
                    .foregroundStyle(Color.orange)
            } compactTrailing: {
                Text("\(Int(context.state.speedKmh.rounded()))")
                    .monospacedDigit()
            } minimal: {
                Image(systemName: "speedometer")
                    .foregroundStyle(Color.orange)
            }
        }
    }
}

struct LockScreenRideView: View {
    let context: ActivityViewContext<RideActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(context.attributes.rideName, systemImage: "motorcycle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.orange)
                Spacer()
                if context.state.dashConnected {
                    Label("Dash", systemImage: "dot.radiowaves.left.and.right")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Int(context.state.speedKmh.rounded()))")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("km/h").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.1f km", context.state.distanceKm))
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(timerInterval: context.attributes.startDate...Date.distantFuture, countsDown: false)
                        .font(.subheadline)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                }
            }
            if let turn = context.state.nextTurnText {
                HStack(spacing: 8) {
                    Image(systemName: context.state.maneuverSymbol ?? "arrow.up")
                        .font(.title3.weight(.bold))
                    Text(turn).lineLimit(1)
                    Spacer()
                    Text(context.state.nextTurnDistanceText ?? "")
                        .font(.headline)
                        .monospacedDigit()
                }
                .padding(8)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .foregroundStyle(.white)
        .padding()
    }
}
