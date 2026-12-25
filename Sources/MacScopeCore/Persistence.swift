import CryptoKit
import Foundation
import Security
import SQLite3

public enum HistoryTimeRange: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case oneHour = "1h"
    case sixHours = "6h"
    case twentyFourHours = "24h"
    case sevenDays = "7d"
    case thirtyDays = "30d"

    public var id: String { rawValue }

    public var label: String { rawValue }

    public var durationSeconds: TimeInterval {
        switch self {
        case .oneHour: 3_600
        case .sixHours: 6 * 3_600
        case .twentyFourHours: 24 * 3_600
        case .sevenDays: 7 * 86_400
        case .thirtyDays: 30 * 86_400
        }
    }

    public var bucketSize: Int32 {
        switch self {
        case .oneHour, .sixHours: 10
        case .twentyFourHours, .sevenDays, .thirtyDays: 60
        }
    }
}

public struct MetricHistoryPoint: Identifiable, Codable, Hashable, Sendable {
    public var id: TimeInterval { timestamp.timeIntervalSince1970 }
    public let timestamp: Date
    public let minimum: Double
    public let maximum: Double
    public let average: Double
    public let last: Double
    public let sampleCount: Int

    public init(timestamp: Date, minimum: Double, maximum: Double, average: Double, last: Double, sampleCount: Int) {
        self.timestamp = timestamp
        self.minimum = minimum
        self.maximum = maximum
        self.average = average
        self.last = last
        self.sampleCount = sampleCount
    }
}

public struct ProcessHistorySnapshot: Identifiable, Codable, Hashable, Sendable {
    public var id: TimeInterval { timestamp.timeIntervalSince1970 }
    public let timestamp: Date
    public let processes: [ProcessSnapshot]

    public init(timestamp: Date, processes: [ProcessSnapshot]) {
        self.timestamp = timestamp
        self.processes = processes
    }
}

public actor TelemetryDatabase {
    nonisolated(unsafe) private var database: OpaquePointer?
    private let url: URL

    public init(url: URL? = nil) throws {
        let resolvedURL = try url ?? Self.defaultURL()
        self.url = resolvedURL
        let directory = resolvedURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard sqlite3_open_v2(resolvedURL.path, &database, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw CollectorError.unavailable("Unable to open telemetry database")
        }
        try Self.execute(database, sql: "PRAGMA journal_mode=WAL;")
        try Self.execute(database, sql: "PRAGMA synchronous=NORMAL;")
        try Self.execute(database, sql: """
            CREATE TABLE IF NOT EXISTS metric_rollups (
                bucket_size INTEGER NOT NULL,
                bucket REAL NOT NULL,
                metric_id TEXT NOT NULL,
                minimum REAL NOT NULL,
                maximum REAL NOT NULL,
                total REAL NOT NULL,
                sample_count INTEGER NOT NULL,
                last_value REAL NOT NULL,
                quality TEXT NOT NULL,
                PRIMARY KEY (bucket_size, bucket, metric_id)
            );
            CREATE INDEX IF NOT EXISTS metric_rollups_metric_time
              ON metric_rollups(metric_id, bucket_size, bucket);
            CREATE TABLE IF NOT EXISTS process_history (
                timestamp REAL PRIMARY KEY,
                encrypted_payload BLOB NOT NULL
            );
            """)
    }

    deinit { sqlite3_close(database) }

    public func record(_ snapshot: SystemSnapshot, includeMetrics: Bool = true, includeProcesses: Bool = false) throws {
        try Self.execute(database, sql: "BEGIN IMMEDIATE;")
        do {
            if includeMetrics {
                for sample in snapshot.metrics {
                    guard let value = sample.value.number else { continue }
                    try insertMetric(sample, value: value, bucketSize: 10)
                    try insertMetric(sample, value: value, bucketSize: 60)
                }
            }
            if includeProcesses {
                let data = try JSONEncoder().encode(snapshot.processes)
                let encrypted = try ProcessHistoryCipher.encrypt(data)
                try insertProcessHistory(timestamp: snapshot.timestamp, data: encrypted)
            }
            try Self.execute(database, sql: "COMMIT;")
        } catch {
            try? Self.execute(database, sql: "ROLLBACK;")
            throw error
        }
    }

    public func prune(metricRetention: TimeInterval = 30 * 86_400, processRetention: TimeInterval = 7 * 86_400) throws {
        let now = Date.now.timeIntervalSince1970
        try Self.execute(database, sql: "DELETE FROM metric_rollups WHERE (bucket_size = 10 AND bucket < \(now - 86_400)) OR (bucket_size = 60 AND bucket < \(now - metricRetention));")
        try Self.execute(database, sql: "DELETE FROM process_history WHERE timestamp < \(Date.now.timeIntervalSince1970 - processRetention);")
        try Self.execute(database, sql: "PRAGMA wal_checkpoint(PASSIVE);")
    }

    public func deleteAll() throws {
        try Self.execute(database, sql: "DELETE FROM metric_rollups; DELETE FROM process_history; VACUUM;")
    }

    public func fileURL() -> URL { url }

    public func queryMetricHistory(
        metricIDs: [String],
        range: HistoryTimeRange,
        now: Date = .now,
        maxPoints: Int = 360
    ) throws -> [String: [MetricHistoryPoint]] {
        guard !metricIDs.isEmpty else { return [:] }
        let since = now.timeIntervalSince1970 - range.durationSeconds
        var result: [String: [MetricHistoryPoint]] = [:]
        for metricID in metricIDs {
            var points = try fetchRollups(metricID: metricID, bucketSize: range.bucketSize, since: since)
            if points.isEmpty && range.bucketSize == 10 {
                points = try fetchRollups(metricID: metricID, bucketSize: 60, since: since)
            }
            if points.count > maxPoints, maxPoints > 0 {
                points = Self.downsample(points, to: maxPoints)
            }
            result[metricID] = points
        }
        return result
    }

    public func queryProcessHistoryTimestamps(
        range: HistoryTimeRange,
        now: Date = .now,
        limit: Int = 500
    ) throws -> [Date] {
        let since = now.timeIntervalSince1970 - range.durationSeconds
        let sql = "SELECT timestamp FROM process_history WHERE timestamp >= ? ORDER BY timestamp ASC LIMIT ?;"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, since)
        sqlite3_bind_int(statement, 2, Int32(max(limit, 1)))
        var dates: [Date] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            dates.append(Date(timeIntervalSince1970: sqlite3_column_double(statement, 0)))
        }
        return dates
    }

    public func queryProcessHistory(
        around target: Date,
        windowSeconds: TimeInterval = 300
    ) throws -> ProcessHistorySnapshot? {
        let targetEpoch = target.timeIntervalSince1970
        let sql = """
            SELECT timestamp, encrypted_payload
            FROM process_history
            WHERE timestamp BETWEEN ? AND ?
            ORDER BY ABS(timestamp - ?) ASC
            LIMIT 1;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, targetEpoch - windowSeconds)
        sqlite3_bind_double(statement, 2, targetEpoch + windowSeconds)
        sqlite3_bind_double(statement, 3, targetEpoch)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        let timestamp = Date(timeIntervalSince1970: sqlite3_column_double(statement, 0))
        guard let blob = sqlite3_column_blob(statement, 1) else { return nil }
        let length = Int(sqlite3_column_bytes(statement, 1))
        let encrypted = Data(bytes: blob, count: length)
        let decrypted = try ProcessHistoryCipher.decrypt(encrypted)
        let processes = try JSONDecoder().decode([ProcessSnapshot].self, from: decrypted)
        return ProcessHistorySnapshot(timestamp: timestamp, processes: processes)
    }

    private func fetchRollups(metricID: String, bucketSize: Int32, since: TimeInterval) throws -> [MetricHistoryPoint] {
        let sql = """
            SELECT bucket, minimum, maximum, total, sample_count, last_value
            FROM metric_rollups
            WHERE metric_id = ? AND bucket_size = ? AND bucket >= ?
            ORDER BY bucket ASC;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_text(statement, 1, metricID, -1, sqliteTransient)
        sqlite3_bind_int(statement, 2, bucketSize)
        sqlite3_bind_double(statement, 3, since)

        var points: [MetricHistoryPoint] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let bucket = sqlite3_column_double(statement, 0)
            let minimum = sqlite3_column_double(statement, 1)
            let maximum = sqlite3_column_double(statement, 2)
            let total = sqlite3_column_double(statement, 3)
            let count = max(Int(sqlite3_column_int(statement, 4)), 1)
            let last = sqlite3_column_double(statement, 5)
            points.append(
                MetricHistoryPoint(
                    timestamp: Date(timeIntervalSince1970: bucket),
                    minimum: minimum,
                    maximum: maximum,
                    average: total / Double(count),
                    last: last,
                    sampleCount: count
                )
            )
        }
        return points
    }

    private static func downsample(_ points: [MetricHistoryPoint], to targetCount: Int) -> [MetricHistoryPoint] {
        guard points.count > targetCount, targetCount > 0 else { return points }
        let strideSize = Double(points.count) / Double(targetCount)
        var aggregated: [MetricHistoryPoint] = []
        aggregated.reserveCapacity(targetCount)
        var cursor = 0.0
        while Int(cursor) < points.count {
            let start = Int(cursor)
            let end = min(Int((cursor + strideSize).rounded(.up)), points.count)
            let slice = points[start..<max(end, start + 1)]
            let minVal = slice.map(\.minimum).min() ?? 0
            let maxVal = slice.map(\.maximum).max() ?? 0
            let totalSamples = slice.reduce(0) { $0 + $1.sampleCount }
            let weightedAvg = slice.reduce(0.0) { $0 + $1.average * Double($1.sampleCount) } / Double(max(totalSamples, 1))
            if let last = slice.last {
                aggregated.append(
                    MetricHistoryPoint(
                        timestamp: last.timestamp,
                        minimum: minVal,
                        maximum: maxVal,
                        average: weightedAvg,
                        last: last.last,
                        sampleCount: totalSamples
                    )
                )
            }
            cursor += strideSize
        }
        return aggregated
    }

    private func insertMetric(_ sample: MetricSample, value: Double, bucketSize: Int32) throws {
        let sql = """
            INSERT INTO metric_rollups(bucket_size, bucket, metric_id, minimum, maximum, total, sample_count, last_value, quality)
            VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?)
            ON CONFLICT(bucket_size, bucket, metric_id) DO UPDATE SET
              minimum = MIN(minimum, excluded.minimum),
              maximum = MAX(maximum, excluded.maximum),
              total = total + excluded.total,
              sample_count = sample_count + 1,
              last_value = excluded.last_value,
              quality = excluded.quality;
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        let timestamp = sample.timestamp.timeIntervalSince1970
        let bucket = floor(timestamp / Double(bucketSize)) * Double(bucketSize)
        sqlite3_bind_int(statement, 1, bucketSize)
        sqlite3_bind_double(statement, 2, bucket)
        sqlite3_bind_text(statement, 3, sample.descriptorID, -1, sqliteTransient)
        sqlite3_bind_double(statement, 4, value)
        sqlite3_bind_double(statement, 5, value)
        sqlite3_bind_double(statement, 6, value)
        sqlite3_bind_double(statement, 7, value)
        sqlite3_bind_text(statement, 8, sample.quality.rawValue, -1, sqliteTransient)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError() }
    }

    private func insertProcessHistory(timestamp: Date, data: Data) throws {
        let sql = "INSERT OR REPLACE INTO process_history(timestamp, encrypted_payload) VALUES (?, ?);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw databaseError()
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_double(statement, 1, timestamp.timeIntervalSince1970)
        _ = data.withUnsafeBytes { bytes in
            sqlite3_bind_blob(statement, 2, bytes.baseAddress, Int32(bytes.count), sqliteTransient)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw databaseError() }
    }

    private nonisolated static func execute(_ database: OpaquePointer?, sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &message) == SQLITE_OK else {
            let detail = message.map { String(cString: UnsafePointer($0)) } ?? "SQLite error"
            sqlite3_free(message)
            throw CollectorError.unavailable(detail)
        }
    }

    private func databaseError() -> CollectorError {
        CollectorError.unavailable(database.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error")
    }

    private static func defaultURL() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appending(path: "MacScope", directoryHint: .isDirectory).appending(path: "telemetry.sqlite")
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum ProcessHistoryCipher {
    private static let service = "local.taskmanager.MacScope"
    private static let account = "process-history-key"

    public static func encrypt(_ data: Data) throws -> Data {
        let sealed = try AES.GCM.seal(data, using: try key())
        guard let combined = sealed.combined else { throw CollectorError.unavailable("Unable to encode encrypted process history") }
        return combined
    }

    public static func decrypt(_ data: Data) throws -> Data {
        try AES.GCM.open(try AES.GCM.SealedBox(combined: data), using: try key())
    }

    private static func key() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else {
            throw CollectorError.unavailable("Keychain error \(status)")
        }

        let data = Data(SymmetricKey(size: .bits256).withUnsafeBytes(Array.init))
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CollectorError.unavailable("Unable to store process-history key: \(addStatus)")
        }
        return SymmetricKey(data: data)
    }
}
