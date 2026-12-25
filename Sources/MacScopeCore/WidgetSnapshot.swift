import Foundation

/// Compact, privacy-safe snapshot written periodically by MacScope for the
/// macOS Desktop/Notification Center WidgetKit extension.
public struct MacScopeWidgetSnapshot: Codable, Hashable, Sendable {
    public let updatedAt: Date
    public let macName: String
    public let cpuPercent: Double
    public let memoryPercent: Double
    public let memoryUsedBytes: UInt64
    public let memoryTotalBytes: UInt64
    public let batteryPercent: Double?
    public let batteryCharging: Bool
    public let systemPowerWatts: Double?
    public let hottestSensorCelsius: Double?
    public let networkDownloadBytesPerSecond: Double
    public let networkUploadBytesPerSecond: Double
    public let keepAwakeActive: Bool
    public let keepAwakeLabel: String?
    public let focusTimerActive: Bool
    public let focusTimerLabel: String?
    public let focusTimerEndsAt: Date?

    public init(
        updatedAt: Date = .now,
        macName: String = Host.current().localizedName ?? "Mac",
        cpuPercent: Double = 0,
        memoryPercent: Double = 0,
        memoryUsedBytes: UInt64 = 0,
        memoryTotalBytes: UInt64 = 0,
        batteryPercent: Double? = nil,
        batteryCharging: Bool = false,
        systemPowerWatts: Double? = nil,
        hottestSensorCelsius: Double? = nil,
        networkDownloadBytesPerSecond: Double = 0,
        networkUploadBytesPerSecond: Double = 0,
        keepAwakeActive: Bool = false,
        keepAwakeLabel: String? = nil,
        focusTimerActive: Bool = false,
        focusTimerLabel: String? = nil,
        focusTimerEndsAt: Date? = nil
    ) {
        self.updatedAt = updatedAt
        self.macName = macName
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.batteryPercent = batteryPercent
        self.batteryCharging = batteryCharging
        self.systemPowerWatts = systemPowerWatts
        self.hottestSensorCelsius = hottestSensorCelsius
        self.networkDownloadBytesPerSecond = networkDownloadBytesPerSecond
        self.networkUploadBytesPerSecond = networkUploadBytesPerSecond
        self.keepAwakeActive = keepAwakeActive
        self.keepAwakeLabel = keepAwakeLabel
        self.focusTimerActive = focusTimerActive
        self.focusTimerLabel = focusTimerLabel
        self.focusTimerEndsAt = focusTimerEndsAt
    }

    public static func from(
        snapshot: SystemSnapshot,
        keepAwakeActive: Bool = false,
        keepAwakeLabel: String? = nil,
        focusTimerActive: Bool = false,
        focusTimerLabel: String? = nil,
        focusTimerEndsAt: Date? = nil
    ) -> MacScopeWidgetSnapshot {
        let memPercent = snapshot.memory.total > 0
            ? Double(snapshot.memory.used) / Double(snapshot.memory.total) * 100
            : 0
        return MacScopeWidgetSnapshot(
            updatedAt: snapshot.timestamp,
            macName: snapshot.inventory.modelName == "Unknown Mac"
                ? (Host.current().localizedName ?? "Mac")
                : snapshot.inventory.modelName,
            cpuPercent: snapshot.cpuUsage,
            memoryPercent: memPercent,
            memoryUsedBytes: snapshot.memory.used,
            memoryTotalBytes: snapshot.memory.total,
            batteryPercent: snapshot.battery.chargePercent,
            batteryCharging: snapshot.battery.isCharging,
            systemPowerWatts: snapshot.battery.systemPowerWatts,
            hottestSensorCelsius: snapshot.deep.sensors.values.filter { $0.isFinite && $0 > 0 && $0 < 150 }.max(),
            networkDownloadBytesPerSecond: snapshot.networks.reduce(0) { $0 + $1.downloadRate },
            networkUploadBytesPerSecond: snapshot.networks.reduce(0) { $0 + $1.uploadRate },
            keepAwakeActive: keepAwakeActive,
            keepAwakeLabel: keepAwakeLabel,
            focusTimerActive: focusTimerActive,
            focusTimerLabel: focusTimerLabel,
            focusTimerEndsAt: focusTimerEndsAt
        )
    }
}

public enum MacScopeWidgetSnapshotStore {
    public static func fileURL(baseDirectory: URL? = nil) throws -> URL {
        let base = try baseDirectory
            ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base
            .appendingPathComponent("MacScope", isDirectory: true)
            .appendingPathComponent("widget-snapshot.json", isDirectory: false)
    }

    public static func write(_ snapshot: MacScopeWidgetSnapshot, baseDirectory: URL? = nil) throws {
        let url = try fileURL(baseDirectory: baseDirectory)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    public static func read(baseDirectory: URL? = nil) -> MacScopeWidgetSnapshot? {
        guard let url = try? fileURL(baseDirectory: baseDirectory),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MacScopeWidgetSnapshot.self, from: data)
    }
}
