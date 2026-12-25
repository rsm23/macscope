import AppKit
import Charts
import MacScopeCore
import SwiftUI

struct ProcessInspectorSheet: View {
    let model: AppModel
    @Binding var inspectedPID: Int32?
    let onAction: (ProcessActionKind, ProcessSnapshot) -> Void

    @State private var details: ProcessInspectionDetails?
    @State private var isLoadingDetails = false
    @State private var fileFilter = ""
    @State private var samples: [ProcessSamplePoint] = []

    private struct ProcessSamplePoint: Identifiable {
        let id = UUID()
        let timestamp: Date
        let cpu: Double
        let memoryMiB: Double
    }

    private var process: ProcessSnapshot? {
        guard let inspectedPID else { return nil }
        return model.snapshot.processes.first { $0.pid == inspectedPID }
    }

    private var children: [ProcessSnapshot] {
        guard let inspectedPID else { return [] }
        return model.snapshot.processes
            .filter { $0.parentPID == inspectedPID && $0.pid != inspectedPID }
            .sorted { $0.cpuPercent > $1.cpuPercent }
    }

    private var parentProcess: ProcessSnapshot? {
        guard let parentPID = process?.parentPID, parentPID > 0 else { return nil }
        return model.snapshot.processes.first { $0.pid == parentPID }
    }

    private var filteredFiles: [String] {
        guard let files = details?.openFiles else { return [] }
        guard !fileFilter.isEmpty else { return files }
        return files.filter { $0.localizedCaseInsensitiveContains(fileFilter) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if let process {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        metricsGrid(for: process)
                        sparklinesCard
                        metadataCard(for: process)
                        socketsCard
                        if !children.isEmpty {
                            childrenCard
                        }
                        openFilesCard
                    }
                    .padding(20)
                }
            } else {
                ContentUnavailableView(
                    "Process exited",
                    systemImage: "xmark.circle",
                    description: Text("PID \(inspectedPID ?? 0) is no longer running.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, minHeight: 560)
        .task(id: inspectedPID) {
            samples = []
            await refreshDetails()
        }
        .onChange(of: model.snapshot.timestamp) { _, newTimestamp in
            guard let process else { return }
            samples.append(
                ProcessSamplePoint(
                    timestamp: newTimestamp,
                    cpu: process.cpuPercent,
                    memoryMiB: Double(process.residentMemory) / 1_048_576
                )
            )
            if samples.count > 60 {
                samples.removeFirst(samples.count - 60)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: process?.executablePath?.contains(".app/") == true ? "app.fill" : "terminal.fill")
                .font(.title2)
                .foregroundStyle(MacScopeTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(process?.name ?? "PID \(inspectedPID ?? 0)")
                    .font(.headline)
                HStack(spacing: 8) {
                    if let process {
                        Text("PID \(process.pid)")
                        Text("·")
                        Text("PPID \(process.parentPID)")
                        Text("·")
                        Text("UID \(process.userID)")
                        Text("·")
                        Text(process.state)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let process {
                if let path = process.executablePath {
                    Button("Reveal", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button(process.state == "Stopped" ? "Resume" : "Pause") {
                    onAction(process.state == "Stopped" ? .resume : .stop, process)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Terminate", role: .destructive) {
                    onAction(.terminate, process)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button("Done") { inspectedPID = nil }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func metricsGrid(for process: ProcessSnapshot) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
            MetricCard(title: "CPU", value: String(format: "%.1f%%", process.cpuPercent), subtitle: "\(process.threads) threads", icon: "cpu")
            MetricCard(title: "Memory", value: ByteCountFormatter.macScope(process.residentMemory), subtitle: "Virtual \(ByteCountFormatter.macScope(process.virtualMemory))", icon: "memorychip", tint: MacScopeTheme.cyan)
            MetricCard(title: "Disk Read", value: "\(ByteCountFormatter.macScope(UInt64(max(process.readBytesPerSecond, 0))))/s", subtitle: "Total \(ByteCountFormatter.macScope(process.bytesRead))", icon: "arrow.down.doc")
            MetricCard(title: "Disk Write", value: "\(ByteCountFormatter.macScope(UInt64(max(process.writeBytesPerSecond, 0))))/s", subtitle: "Total \(ByteCountFormatter.macScope(process.bytesWritten))", icon: "arrow.up.doc", tint: .orange)
        }
    }

    private var sparklinesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Live activity").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(samples.count)s window").font(.caption2).foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("CPU (%)").font(.caption2).foregroundStyle(.secondary)
                        Chart(samples) { point in
                            LineMark(x: .value("Time", point.timestamp), y: .value("CPU", point.cpu))
                                .foregroundStyle(MacScopeTheme.accent)
                            AreaMark(x: .value("Time", point.timestamp), y: .value("CPU", point.cpu))
                                .foregroundStyle(MacScopeTheme.accent.opacity(0.15))
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 82)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Resident Memory (MiB)").font(.caption2).foregroundStyle(.secondary)
                        Chart(samples) { point in
                            LineMark(x: .value("Time", point.timestamp), y: .value("Memory", point.memoryMiB))
                                .foregroundStyle(MacScopeTheme.cyan)
                            AreaMark(x: .value("Time", point.timestamp), y: .value("Memory", point.memoryMiB))
                                .foregroundStyle(MacScopeTheme.cyan.opacity(0.15))
                        }
                        .chartXAxis(.hidden)
                        .frame(height: 82)
                    }
                }
            }
        }
    }

    private func metadataCard(for process: ProcessSnapshot) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Process identity").font(.subheadline.weight(.semibold))
                if let path = process.executablePath {
                    LabeledContent("Executable") {
                        Text(path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                    }
                }
                if let startedAt = process.startedAt {
                    LabeledContent("Started", value: startedAt.formatted(date: .abbreviated, time: .standard))
                }
                if let parentProcess {
                    LabeledContent("Parent") {
                        Button("\(parentProcess.name) (PID \(parentProcess.pid))") {
                            inspectedPID = parentProcess.pid
                        }
                        .buttonStyle(.link)
                    }
                }
                if let details {
                    LabeledContent("Code signature") {
                        if details.isSigned {
                            Text([details.signingIdentifier, details.teamIdentifier.map { "Team \($0)" }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        } else {
                            Text("Unsigned or restricted").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var socketsCard: some View {
        let connections = details?.openConnections ?? []
        return Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Open sockets & ports (\(connections.count))", systemImage: "network")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task { await refreshDetails() }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isLoadingDetails)
                }
                if connections.isEmpty {
                    Text(isLoadingDetails ? "Inspecting sockets…" : "No accessible TCP/UDP sockets found for this process.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(connections.prefix(25)) { conn in
                        HStack(spacing: 8) {
                            Text(conn.protocolName)
                                .font(.caption2.weight(.semibold).monospaced())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                            Text(conn.localAddress).font(.caption.monospaced()).textSelection(.enabled)
                            Text("→").foregroundStyle(.secondary)
                            Text(conn.remoteAddress).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            Spacer()
                            Text(conn.state)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(conn.isListening ? .green : .secondary)
                        }
                    }
                }
            }
        }
    }

    private var childrenCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Child processes (\(children.count))", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.subheadline.weight(.semibold))
                ForEach(children.prefix(12)) { child in
                    HStack {
                        Button("\(child.name) (PID \(child.pid))") {
                            inspectedPID = child.pid
                        }
                        .buttonStyle(.link)
                        Spacer()
                        Text(String(format: "%.1f%% CPU", child.cpuPercent))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(ByteCountFormatter.macScope(child.residentMemory))
                            .font(.caption.monospacedDigit())
                            .frame(width: 72, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var openFilesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Open files (\(filteredFiles.count))", systemImage: "doc.text.magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    TextField("Filter path", text: $fileFilter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
                if filteredFiles.isEmpty {
                    Text(isLoadingDetails ? "Reading file descriptors…" : "No accessible file descriptors matched.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredFiles.prefix(40), id: \.self) { path in
                        HStack(spacing: 8) {
                            Text(path)
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            } label: {
                                Image(systemName: "arrow.right.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func refreshDetails() async {
        guard let inspectedPID else { return }
        let path = process?.executablePath
        isLoadingDetails = true
        defer { isLoadingDetails = false }
        details = await Task.detached(priority: .userInitiated) {
            ProcessDetailInspector.inspect(pid: inspectedPID, executablePath: path)
        }.value
    }
}
