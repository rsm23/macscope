import Charts
import MacScopeCore
import SwiftUI

enum HistoryMetricPreset: String, CaseIterable, Identifiable {
    case system = "CPU & Memory"
    case power = "Power & Battery"
    case thermals = "Thermals"
    case network = "Network"
    case disk = "Disk I/O"

    var id: String { rawValue }

    var metricIDs: [String] {
        switch self {
        case .system: ["cpu.total", "memory.percent", "gpu.usage"]
        case .power: ["power.system", "battery.charge"]
        case .thermals: ["thermal.hottest"]
        case .network: ["network.download", "network.upload"]
        case .disk: ["disk.read", "disk.write"]
        }
    }

    var primaryMetricID: String { metricIDs[0] }

    var unit: String {
        switch self {
        case .system: "%"
        case .power: "W / %"
        case .thermals: "°C"
        case .network, .disk: "B/s"
        }
    }

    func title(for metricID: String) -> String {
        switch metricID {
        case "cpu.total": "CPU"
        case "memory.percent": "Memory"
        case "gpu.usage": "GPU"
        case "power.system": "Power (W)"
        case "battery.charge": "Battery (%)"
        case "thermal.hottest": "Hottest Sensor"
        case "network.download": "Download"
        case "network.upload": "Upload"
        case "disk.read": "Disk Read"
        case "disk.write": "Disk Write"
        default: metricID
        }
    }

    func tint(for metricID: String) -> Color {
        switch metricID {
        case "cpu.total": MacScopeTheme.accent
        case "memory.percent": MacScopeTheme.cyan
        case "gpu.usage": .orange
        case "power.system": .orange
        case "battery.charge": .green
        case "thermal.hottest": .red
        case "network.download": MacScopeTheme.cyan
        case "network.upload": MacScopeTheme.accent
        case "disk.read": MacScopeTheme.cyan
        case "disk.write": .orange
        default: MacScopeTheme.accent
        }
    }

    func formatValue(_ value: Double, metricID: String) -> String {
        switch metricID {
        case "cpu.total", "memory.percent", "gpu.usage", "battery.charge":
            return String(format: "%.1f%%", value)
        case "power.system":
            return String(format: "%.1f W", value)
        case "thermal.hottest":
            return String(format: "%.1f °C", value)
        case "network.download", "network.upload", "disk.read", "disk.write":
            return "\(ByteCountFormatter.macScope(UInt64(max(value, 0))))/s"
        default:
            return value.formatted(.number.precision(.fractionLength(1)))
        }
    }
}

struct HistoryExplorerPanel: View {
    let model: AppModel
    var initialPreset: HistoryMetricPreset = .system
    var allowsPresetSwitching: Bool = true

    @AppStorage("processHistoryEnabled") private var processHistoryEnabled = false
    @State private var preset: HistoryMetricPreset
    @State private var range: HistoryTimeRange = .oneHour
    @State private var seriesMap: [String: [MetricHistoryPoint]] = [:]
    @State private var selectedDate: Date?
    @State private var replaySnapshot: ProcessHistorySnapshot?
    @State private var isLoading = false
    @State private var isLoadingReplay = false

    init(
        model: AppModel,
        initialPreset: HistoryMetricPreset = .system,
        allowsPresetSwitching: Bool = true
    ) {
        self.model = model
        self.initialPreset = initialPreset
        self.allowsPresetSwitching = allowsPresetSwitching
        _preset = State(initialValue: initialPreset)
    }

    private var primaryPoints: [MetricHistoryPoint] {
        seriesMap[preset.primaryMetricID] ?? []
    }

    private var peakPoint: MetricHistoryPoint? {
        primaryPoints.max(by: { $0.maximum < $1.maximum })
    }

    private var averageValue: Double? {
        guard !primaryPoints.isEmpty else { return nil }
        return primaryPoints.reduce(0.0) { $0 + $1.average } / Double(primaryPoints.count)
    }

    private var minimumValue: Double? {
        primaryPoints.map(\.minimum).min()
    }

    private var hasAnyData: Bool {
        seriesMap.values.contains { !$0.isEmpty }
    }

    var body: some View {
        VisualPanel(
            title: "Historical trends & spike replay",
            subtitle: "Stored SQLite rollups across \(range.label) · click or drag the chart to inspect past peaks",
            availability: hasAnyData ? .available : .degraded
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    if allowsPresetSwitching {
                        Picker("Metric", selection: $preset) {
                            ForEach(HistoryMetricPreset.allCases) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 460)
                    }

                    Spacer(minLength: 8)

                    Picker("Range", selection: $range) {
                        ForEach(HistoryTimeRange.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)

                    Button {
                        Task { await loadHistory() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Reload stored history")
                }

                if hasAnyData {
                    HStack(spacing: 12) {
                        summaryPill(
                            label: "Min",
                            value: minimumValue.map { preset.formatValue($0, metricID: preset.primaryMetricID) } ?? "—",
                            tint: .secondary
                        )
                        summaryPill(
                            label: "Avg",
                            value: averageValue.map { preset.formatValue($0, metricID: preset.primaryMetricID) } ?? "—",
                            tint: MacScopeTheme.cyan
                        )
                        summaryPill(
                            label: "Peak",
                            value: peakPoint.map { preset.formatValue($0.maximum, metricID: preset.primaryMetricID) } ?? "—",
                            tint: .orange
                        )
                        Spacer()
                        if let peakPoint {
                            Button("Inspect Peak", systemImage: "scope") {
                                selectedDate = peakPoint.timestamp
                                Task { await loadReplay(around: peakPoint.timestamp) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    historyChart
                        .frame(height: 185)

                    spikeReplaySection
                } else if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading stored rollups…").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                } else {
                    ContentUnavailableView(
                        "No stored history in this window yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("MacScope writes 10-second and 1-minute rollups while running. Leave MacScope open to accumulate multi-hour and 30-day trends.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 130)
                }
            }
        }
        .task(id: "\(preset.rawValue)-\(range.rawValue)") {
            await loadHistory()
        }
        .onChange(of: selectedDate) { _, newValue in
            guard let newValue else { return }
            Task { await loadReplay(around: newValue) }
        }
    }

    private var historyChart: some View {
        Chart {
            ForEach(preset.metricIDs, id: \.self) { metricID in
                let points = seriesMap[metricID] ?? []
                let seriesTitle = preset.title(for: metricID)
                let tint = preset.tint(for: metricID)
                ForEach(points) { point in
                    if metricID == preset.primaryMetricID {
                        AreaMark(
                            x: .value("Time", point.timestamp),
                            yStart: .value("Min", point.minimum),
                            yEnd: .value("Max", point.maximum)
                        )
                        .foregroundStyle(tint.opacity(0.14))
                    }
                    LineMark(
                        x: .value("Time", point.timestamp),
                        y: .value(seriesTitle, point.average),
                        series: .value("Metric", seriesTitle)
                    )
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            if let selectedDate {
                RuleMark(x: .value("Selected", selectedDate))
                    .foregroundStyle(Color.primary.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartLegend(.visible)
        .chartYAxis {
            AxisMarks(position: .leading)
        }
    }

    @ViewBuilder
    private var spikeReplaySection: some View {
        Divider()
        if let selectedDate {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(
                        "Snapshot near \(selectedDate.formatted(date: .abbreviated, time: .shortened))",
                        systemImage: "clock.badge.questionmark"
                    )
                    .font(.caption.weight(.semibold))

                    Spacer()

                    ForEach(preset.metricIDs, id: \.self) { metricID in
                        if let nearest = nearestPoint(for: metricID, to: selectedDate) {
                            Text("\(preset.title(for: metricID)): \(preset.formatValue(nearest.average, metricID: metricID)) (peak \(preset.formatValue(nearest.maximum, metricID: metricID)))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button("Clear") {
                        self.selectedDate = nil
                        replaySnapshot = nil
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if isLoadingReplay {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Decrypting closest process snapshot…").font(.caption).foregroundStyle(.secondary)
                    }
                } else if let replaySnapshot {
                    let topCPU = Array(replaySnapshot.processes.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(5))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Top processes at \(replaySnapshot.timestamp.formatted(date: .omitted, time: .standard))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ForEach(topCPU) { proc in
                            HStack(spacing: 10) {
                                Text(proc.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text("PID \(proc.pid)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.1f%% CPU", proc.cpuPercent))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(MacScopeTheme.accent)
                                Text(ByteCountFormatter.macScope(proc.residentMemory))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 72, alignment: .trailing)
                                Button("Locate") {
                                    model.revealProcess(pid: proc.pid, name: proc.name)
                                }
                                .buttonStyle(.borderless)
                                .font(.caption2)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                } else if !processHistoryEnabled {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.shield")
                            .foregroundStyle(.secondary)
                        Text("Enable encrypted process history to inspect which apps caused past spikes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Enable Process History") {
                            processHistoryEnabled = true
                            model.setProcessHistoryEnabled(true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    Text("No encrypted process snapshot was recorded within ±5 minutes of this timestamp.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            HStack {
                Text("Select a timestamp on the chart or click Inspect Peak to replay the processes active during a spike.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !processHistoryEnabled {
                    Button("Enable Process History") {
                        processHistoryEnabled = true
                        model.setProcessHistoryEnabled(true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    private func summaryPill(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private func nearestPoint(for metricID: String, to date: Date) -> MetricHistoryPoint? {
        guard let points = seriesMap[metricID], !points.isEmpty else { return nil }
        return points.min { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) }
    }

    private func loadHistory() async {
        isLoading = true
        defer { isLoading = false }
        let loaded = await model.queryMetricHistory(metricIDs: preset.metricIDs, range: range)
        seriesMap = loaded
        if let selectedDate {
            await loadReplay(around: selectedDate)
        }
    }

    private func loadReplay(around date: Date) async {
        isLoadingReplay = true
        defer { isLoadingReplay = false }
        replaySnapshot = await model.queryProcessHistory(around: date, windowSeconds: 300)
    }
}
