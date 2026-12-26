import ActivityKit
import SwiftUI
import WidgetKit

private typealias Context = ActivityViewContext<SessionAttributes>
private let mint = Color(red: 0.43, green: 0.94, blue: 0.76)
private let cyan = Color(red: 0.42, green: 0.83, blue: 1)

private struct SessionRow: View {
    let context: Context
    let timer: Bool
    var compact = false

    var body: some View {
        let state = context.state
        let up = timer && state.mode == "Stopwatch"
        let anchor = timer ? state.timerAnchor : state.awakeUntil
        let expired = !up && (anchor.map { $0 <= Date.now } ?? false)
        HStack(spacing: 8) {
            if !compact {
                Label(timer ? state.mode ?? "Timer" : "Keep Awake", systemImage: timer ? "timer" : "sun.max.fill")
                    .foregroundStyle(timer ? cyan : mint)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            Group {
                if expired {
                    Text("Ended")
                } else if let anchor {
                    if up {
                        Text(anchor, style: .timer)
                    } else {
                        Text(timerInterval: min(.now, anchor)...anchor, countsDown: true)
                    }
                } else {
                    Text(context.isStale ? "Check" : "On")
                }
            }
            .font(.system(compact ? .caption : .title3, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .frame(width: compact ? 56 : 112, alignment: .trailing)
        }
    }
}

private struct SessionRows: View {
    let context: Context

    var body: some View {
        VStack(spacing: 8) {
            if context.state.mode != nil { SessionRow(context: context, timer: true) }
            if context.state.awake { SessionRow(context: context, timer: false) }
            if context.isStale {
                Text("Open MacScope to refresh").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

@main
struct SessionWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                Label("MacScope", systemImage: "desktopcomputer").font(.caption.bold()).foregroundStyle(.secondary)
                SessionRows(context: context)
            }
            .padding(16)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.03, green: 0.07, blue: 0.11))
            .activitySystemActionForegroundColor(cyan)
        } dynamicIsland: { context in
            let timer = context.state.mode != nil
            let icon = Image(systemName: timer ? "timer" : "sun.max.fill").foregroundStyle(timer ? cyan : mint)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("MacScope", systemImage: "desktopcomputer").font(.caption.bold())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SessionRows(context: context).padding(.horizontal, 4)
                }
            } compactLeading: {
                icon
            } compactTrailing: {
                SessionRow(context: context, timer: timer, compact: true)
            } minimal: {
                icon
            }
            .keylineTint(timer ? cyan : mint)
        }
    }
}
