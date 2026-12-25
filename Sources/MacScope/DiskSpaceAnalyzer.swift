import AppKit
import Foundation
import MacScopeCore
import SwiftUI

struct DiskSpaceEntry: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let size: Int64
    let isDirectory: Bool
    let itemCount: Int
    let children: [DiskSpaceEntry]
}

@MainActor
@Observable
final class DiskSpaceAnalyzerService {
    var rootEntry: DiskSpaceEntry?
    var navigationStack: [DiskSpaceEntry] = []
    var isScanning = false
    var scannedFiles = 0
    var scannedBytes: Int64 = 0
    var statusMessage: String?
    var lastError: String?

    private var scanTask: Task<Void, Never>?

    var currentEntry: DiskSpaceEntry? {
        navigationStack.last ?? rootEntry
    }

    func scan(url: URL) {
        cancel()
        isScanning = true
        scannedFiles = 0
        scannedBytes = 0
        lastError = nil
        statusMessage = "Scanning \(url.path)…"

        scanTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                Self.scanDirectory(root: url, maxDepth: 4)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.rootEntry = result
            self.navigationStack = result.map { [$0] } ?? []
            self.isScanning = false
            if let result {
                self.scannedBytes = result.size
                self.scannedFiles = result.itemCount
                self.statusMessage = "Scanned \(ByteCountFormatter.macScope(UInt64(max(result.size, 0)))) across \(result.itemCount.formatted()) items."
            } else {
                self.statusMessage = "No readable items found at \(url.path)."
            }
        }
    }

    func chooseFolderAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Analyze Space"
        if panel.runModal() == .OK, let url = panel.url {
            scan(url: url)
        }
    }

    func cancel() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func drillInto(_ entry: DiskSpaceEntry) {
        guard entry.isDirectory else { return }
        if !entry.children.isEmpty {
            navigationStack.append(entry)
        } else {
            // Scan deeper lazily when drilling past initial depth limit.
            scan(url: entry.url)
        }
    }

    func popTo(_ entry: DiskSpaceEntry) {
        guard let idx = navigationStack.firstIndex(where: { $0.id == entry.id }) else { return }
        navigationStack = Array(navigationStack.prefix(idx + 1))
    }

    func moveToTrash(_ entry: DiskSpaceEntry) {
        do {
            try FileManager.default.trashItem(at: entry.url, resultingItemURL: nil)
            statusMessage = "Moved \(entry.name) to Trash."
            if let current = currentEntry {
                scan(url: current.url)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    nonisolated private static func scanDirectory(root: URL, maxDepth: Int) -> DiskSpaceEntry? {
        let manager = FileManager.default
        let rootVolumeID = try? root.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        return buildNode(url: root, depth: 0, maxDepth: maxDepth, rootVolumeID: rootVolumeID, manager: manager)
    }

    nonisolated private static func buildNode(
        url: URL,
        depth: Int,
        maxDepth: Int,
        rootVolumeID: NSObject?,
        manager: FileManager
    ) -> DiskSpaceEntry? {
        if Task.isCancelled { return nil }
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey,
            .volumeIdentifierKey
        ]
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
        if values.isSymbolicLink == true { return nil }
        if depth > 0, let rootVolumeID,
           let itemVolumeID = values.volumeIdentifier as? NSObject,
           itemVolumeID != rootVolumeID {
            return nil
        }

        let name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        if values.isDirectory != true {
            let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
            return DiskSpaceEntry(url: url, name: name, size: max(size, 0), isDirectory: false, itemCount: 1, children: [])
        }

        // Skip virtual or duplicate mount subtrees when scanning root.
        let excludedPaths: Set<String> = ["/dev", "/Volumes", "/System/Volumes", "/private/var/vm"]
        if depth > 0 && excludedPaths.contains(url.path) { return nil }

        if depth >= maxDepth {
            let (totalSize, count) = fastDirectorySize(url, rootVolumeID: rootVolumeID, manager: manager)
            return DiskSpaceEntry(url: url, name: name, size: totalSize, isDirectory: true, itemCount: count, children: [])
        }

        guard let contents = try? manager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return DiskSpaceEntry(url: url, name: name, size: 0, isDirectory: true, itemCount: 0, children: [])
        }

        var children: [DiskSpaceEntry] = []
        var totalSize: Int64 = 0
        var totalCount = 0
        for child in contents {
            if Task.isCancelled { break }
            guard let childEntry = buildNode(
                url: child,
                depth: depth + 1,
                maxDepth: maxDepth,
                rootVolumeID: rootVolumeID,
                manager: manager
            ) else { continue }
            totalSize += childEntry.size
            totalCount += max(childEntry.itemCount, 1)
            if childEntry.size > 0 {
                children.append(childEntry)
            }
        }
        children.sort { $0.size > $1.size }
        return DiskSpaceEntry(
            url: url,
            name: name,
            size: totalSize,
            isDirectory: true,
            itemCount: totalCount,
            children: Array(children.prefix(80))
        )
    }

    nonisolated private static func fastDirectorySize(
        _ url: URL,
        rootVolumeID: NSObject?,
        manager: FileManager
    ) -> (Int64, Int) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey, .volumeIdentifierKey]
        guard let enumerator = manager.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else { return (0, 0) }
        var total: Int64 = 0
        var count = 0
        for case let item as URL in enumerator {
            if Task.isCancelled { break }
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            if let rootVolumeID,
               let itemVolumeID = values.volumeIdentifier as? NSObject,
               itemVolumeID != rootVolumeID {
                enumerator.skipDescendants()
                continue
            }
            if values.isRegularFile == true {
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
                count += 1
            }
        }
        return (total, count)
    }
}

struct DiskSpaceExplorerView: View {
    @Bindable var analyzer: DiskSpaceAnalyzerService
    @State private var trashTarget: DiskSpaceEntry?

    private static let palette: [Color] = [
        MacScopeTheme.accent,
        MacScopeTheme.cyan,
        .orange,
        .purple,
        .green,
        .pink,
        .indigo,
        .teal
    ]

    var body: some View {
        VisualPanel(
            title: "Disk space map",
            subtitle: analyzer.statusMessage ?? "Inspect what folders and files consume space on your drive",
            availability: .available
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button("Scan Home Folder", systemImage: "house") {
                        analyzer.scan(url: FileManager.default.homeDirectoryForCurrentUser)
                    }
                    .disabled(analyzer.isScanning)
                    .macScopeGlassButton(prominent: analyzer.currentEntry == nil)

                    Button("Choose Folder…", systemImage: "folder.badge.questionmark") {
                        analyzer.chooseFolderAndScan()
                    }
                    .disabled(analyzer.isScanning)
                    .macScopeGlassButton()

                    if analyzer.isScanning {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { analyzer.cancel() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }

                    Spacer()
                }

                if !analyzer.navigationStack.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(Array(analyzer.navigationStack.enumerated()), id: \.element.id) { index, crumb in
                                if index > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Button(crumb.name) {
                                    analyzer.popTo(crumb)
                                }
                                .buttonStyle(.plain)
                                .font(.caption.weight(index == analyzer.navigationStack.count - 1 ? .semibold : .regular))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(index == analyzer.navigationStack.count - 1 ? 0.08 : 0), in: Capsule())
                            }
                        }
                    }
                }

                if let current = analyzer.currentEntry, !current.children.isEmpty {
                    treemapBar(for: current)
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(current.children.prefix(20).enumerated()), id: \.element.id) { index, child in
                            let share = current.size > 0 ? Double(child.size) / Double(current.size) : 0
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Self.palette[index % Self.palette.count])
                                    .frame(width: 10, height: 10)
                                Image(systemName: child.isDirectory ? "folder.fill" : "doc.fill")
                                    .foregroundStyle(child.isDirectory ? MacScopeTheme.cyan : .secondary)
                                    .frame(width: 16)
                                Button {
                                    if child.isDirectory {
                                        analyzer.drillInto(child)
                                    } else {
                                        NSWorkspace.shared.activateFileViewerSelecting([child.url])
                                    }
                                } label: {
                                    Text(child.name)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Text(String(format: "%.1f%%", share * 100))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, alignment: .trailing)
                                Text(ByteCountFormatter.macScope(UInt64(max(child.size, 0))))
                                    .font(.callout.monospacedDigit().weight(.medium))
                                    .frame(width: 82, alignment: .trailing)
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([child.url])
                                } label: {
                                    Image(systemName: "magnifyingglass")
                                }
                                .buttonStyle(.borderless)
                                .help("Reveal in Finder")
                                Button(role: .destructive) {
                                    trashTarget = child
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Move to Trash")
                            }
                            .padding(.vertical, 3)
                        }
                    }
                } else if !analyzer.isScanning {
                    Text("Run a scan on your Home folder or any directory to visualize its largest folders and drill down.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = analyzer.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .confirmationDialog(
            "Move \"\(trashTarget?.name ?? "")\" to Trash?",
            isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } })
        ) {
            if let target = trashTarget {
                Button("Move to Trash", role: .destructive) {
                    analyzer.moveToTrash(target)
                    trashTarget = nil
                }
            }
            Button("Cancel", role: .cancel) { trashTarget = nil }
        } message: {
            if let target = trashTarget {
                Text("This moves \(ByteCountFormatter.macScope(UInt64(max(target.size, 0)))) at \(target.url.path) to Trash so you can still recover it.")
            }
        }
    }

    private func treemapBar(for parent: DiskSpaceEntry) -> some View {
        let topItems = Array(parent.children.prefix(8))
        let total = max(Double(parent.size), 1)
        return GeometryReader { geo in
            HStack(spacing: 3) {
                ForEach(Array(topItems.enumerated()), id: \.element.id) { index, item in
                    let fraction = max(Double(item.size) / total, 0.02)
                    let width = max(geo.size.width * fraction - 3, 18)
                    Button {
                        if item.isDirectory { analyzer.drillInto(item) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                            Text(ByteCountFormatter.macScope(UInt64(max(item.size, 0))))
                                .font(.caption2.monospacedDigit())
                                .opacity(0.85)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(8)
                        .frame(width: width, height: 64, alignment: .topLeading)
                        .background(Self.palette[index % Self.palette.count].gradient, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("\(item.name) — \(ByteCountFormatter.macScope(UInt64(max(item.size, 0))))")
                }
            }
        }
        .frame(height: 68)
    }
}
