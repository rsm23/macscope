import Foundation
import MacScopeCore
import SwiftUI
import WidgetKit

struct MacScopeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: MacScopeWidgetSnapshot
    let isStale: Bool
}

struct MacScopeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacScopeWidgetEntry {
        MacScopeWidgetEntry(
            date: .now,
            snapshot: MacScopeWidgetSnapshot(
                macName: "MacBook Pro",
                cpuPercent: 24,
                memoryPercent: 58,
                memoryUsedBytes: 18 * 1_073_741_824,
                memoryTotalBytes: 32 * 1_073_741_824,
                batteryPercent: 86,
                batteryCharging: false,
                systemPowerWatts: 11.4,
                hottestSensorCelsius: 48
            ),
            isStale: false
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MacScopeWidgetEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacScopeWidgetEntry>) -> Void) {
        let entry = loadEntry()
        let nextRefresh = Date.now.addingTimeInterval(60)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry() -> MacScopeWidgetEntry {
        if let stored = MacScopeWidgetSnapshotStore.read() {
            let stale = Date.now.timeIntervalSince(stored.updatedAt) > 180
            return MacScopeWidgetEntry(date: .now, snapshot: stored, isStale: stale)
        }
        return MacScopeWidgetEntry(date: .now, snapshot: MacScopeWidgetSnapshot(), isStale: true)
    }
}

struct SystemPulseWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacScopeWidgetEntry

    private var snap: MacScopeWidgetSnapshot { entry.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(.cyan)
                    .font(.caption.weight(.bold))
                Text(snap.macName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                if snap.keepAwakeActive {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            if family == .systemSmall {
                smallGrid
            } else {
                mediumGrid
            }

            Spacer(minLength: 0)

            HStack {
                if snap.focusTimerActive, let label = snap.focusTimerLabel {
                    Label(label, systemImage: "timer")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.cyan)
                        .lineLimit(1)
                } else {
                    Text(entry.isStale ? "Open MacScope to refresh" : "Updated \(snap.updatedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        }
        .padding(14)
        .containerBackground(for: .widget) {
            Color(nsColor: .windowBackgroundColor)
        }
    }

    private var smallGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            metricRow(label: "CPU", value: String(format: "%.0f%%", snap.cpuPercent), fraction: snap.cpuPercent / 100, tint: .blue)
            metricRow(label: "MEM", value: String(format: "%.0f%%", snap.memoryPercent), fraction: snap.memoryPercent / 100, tint: .cyan)
            HStack(spacing: 10) {
                if let battery = snap.batteryPercent {
                    Label(String(format: "%.0f%%", battery), systemImage: snap.batteryCharging ? "bolt.fill" : "battery.75percent")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let watts = snap.systemPowerWatts {
                    Text(String(format: "%.1fW", watts))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var mediumGrid: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                metricRow(label: "CPU", value: String(format: "%.0f%%", snap.cpuPercent), fraction: snap.cpuPercent / 100, tint: .blue)
                metricRow(label: "MEM", value: String(format: "%.0f%%", snap.memoryPercent), fraction: snap.memoryPercent / 100, tint: .cyan)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                statLine(icon: snap.batteryCharging ? "bolt.fill" : "battery.75percent", title: "Battery", value: snap.batteryPercent.map { String(format: "%.0f%%", $0) } ?? "—")
                statLine(icon: "bolt", title: "Power", value: snap.systemPowerWatts.map { String(format: "%.1f W", $0) } ?? "—")
                statLine(icon: "thermometer.medium", title: "Thermal", value: snap.hottestSensorCelsius.map { String(format: "%.0f°C", $0) } ?? "—")
            }
        }
    }

    private func metricRow(label: String, value: String, fraction: Double, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.caption.weight(.bold).monospacedDigit())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint)
                        .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
                }
            }
            .frame(height: 5)
        }
    }

    private func statLine(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption2).foregroundStyle(.secondary).frame(width: 14)
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption2.weight(.semibold).monospacedDigit())
        }
    }
}

struct SystemPulseWidget: Widget {
    let kind = "local.taskmanager.MacScope.SystemPulseWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MacScopeWidgetProvider()) { entry in
            SystemPulseWidgetView(entry: entry)
        }
        .configurationDisplayName("MacScope System Pulse")
        .description("Live CPU, memory, battery, power, and active timer status from MacScope.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct MacScopeWidgetBundle: WidgetBundle {
    var body: some Widget {
        SystemPulseWidget()
    }
}
