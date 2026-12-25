import Foundation
import Testing
@testable import MacScopeCore

@Suite("Next update core features")
struct NextUpdateFeaturesTests {
    @Test("SQLite rollup queries return aggregated history points")
    func sqliteHistoryQueriesReturnPoints() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("macscope-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try TelemetryDatabase(url: tempDir.appendingPathComponent("telemetry.sqlite"))
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        for offset in stride(from: 0, through: 120, by: 10) {
            let ts = now.addingTimeInterval(TimeInterval(-offset))
            let cpu = 20.0 + Double(offset % 40)
            let snap = SystemSnapshot(
                timestamp: ts,
                cpuUsage: cpu,
                metrics: [
                    MetricSample(descriptorID: "cpu.total", timestamp: ts, value: .number(cpu)),
                    MetricSample(descriptorID: "power.system", timestamp: ts, value: .number(15.0 + Double(offset % 10)))
                ]
            )
            try await db.record(snap, includeMetrics: true, includeProcesses: false)
        }

        let result = try await db.queryMetricHistory(
            metricIDs: ["cpu.total", "power.system"],
            range: .oneHour,
            now: now.addingTimeInterval(5)
        )
        let cpuPoints = try #require(result["cpu.total"])
        let powerPoints = try #require(result["power.system"])
        #expect(cpuPoints.count >= 10)
        #expect(powerPoints.count >= 10)
        #expect(cpuPoints.first!.timestamp <= cpuPoints.last!.timestamp)
    }

    @Test("Below-threshold alerts fire and rearm above threshold")
    func belowThresholdDiskAndBatteryAlerts() {
        var evaluator = UsageAlertEvaluator()
        let config = UsageAlertConfiguration(
            enabled: true,
            rules: [
                UsageAlertRule(metric: .lowDiskSpaceGiB, threshold: 20, rearmThreshold: 25),
                UsageAlertRule(metric: .lowBatteryPercent, threshold: 15, rearmThreshold: 20),
                UsageAlertRule(metric: .thermalSensorCelsius, threshold: 90, rearmThreshold: 82),
                UsageAlertRule(metric: .batteryTemperatureCelsius, threshold: 42, rearmThreshold: 38)
            ],
            sustainedDuration: .seconds(5),
            cooldown: .seconds(60)
        )

        func makeSnap(availGiB: UInt64, batteryPct: Double, charging: Bool, battTemp: Double, hotTemp: Double) -> SystemSnapshot {
            var battery = BatterySnapshot()
            battery.chargePercent = batteryPct
            battery.isCharging = charging
            battery.temperatureCelsius = battTemp
            battery.availability = .available

            var deep = DeepTelemetrySnapshot()
            deep.sensors = ["CPU Die": hotTemp]
            deep.availability = .available

            return SystemSnapshot(
                battery: battery,
                disks: [
                    DiskSnapshot(
                        name: "Macintosh HD",
                        mountPoint: "/",
                        fileSystem: "apfs",
                        total: 500 * 1_073_741_824,
                        available: availGiB * 1_073_741_824,
                        isReadOnly: false
                    )
                ],
                deep: deep
            )
        }

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let critical = makeSnap(availGiB: 12, batteryPct: 10, charging: false, battTemp: 45, hotTemp: 94)
        #expect(evaluator.evaluate(snapshot: critical, configuration: config, at: t0).isEmpty)

        let fired = evaluator.evaluate(snapshot: critical, configuration: config, at: t0.addingTimeInterval(5))
        let metrics = Set(fired.map(\.metric))
        #expect(metrics == [.lowDiskSpaceGiB, .lowBatteryPercent, .thermalSensorCelsius, .batteryTemperatureCelsius])

        // While charging, low battery should not fire even if below threshold.
        var batteryEval = UsageAlertEvaluator()
        let chargingLow = makeSnap(availGiB: 100, batteryPct: 10, charging: true, battTemp: 30, hotTemp: 50)
        #expect(batteryEval.evaluate(snapshot: chargingLow, configuration: config, at: t0).isEmpty)
        #expect(batteryEval.evaluate(snapshot: chargingLow, configuration: config, at: t0.addingTimeInterval(10)).isEmpty)
    }

    @Test("ProcessSnapshot decodes legacy JSON without disk rate fields")
    func legacyProcessSnapshotDecodes() throws {
        let json = """
        {
          "pid": 42,
          "parentPID": 1,
          "name": "legacy-proc",
          "userID": 501,
          "state": "Running",
          "cpuPercent": 12.5,
          "residentMemory": 1024,
          "virtualMemory": 2048,
          "threads": 4,
          "bytesRead": 500,
          "bytesWritten": 250,
          "availability": "available"
        }
        """
        let decoded = try JSONDecoder().decode(ProcessSnapshot.self, from: Data(json.utf8))
        #expect(decoded.pid == 42)
        #expect(decoded.readBytesPerSecond == 0)
        #expect(decoded.writeBytesPerSecond == 0)
    }

    @Test("Widget snapshot round-trips cleanly on disk")
    func widgetSnapshotRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("macscope-widget-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sample = MacScopeWidgetSnapshot(
            macName: "Test Mac",
            cpuPercent: 31.5,
            memoryPercent: 64.0,
            batteryPercent: 82.0,
            systemPowerWatts: 13.2,
            keepAwakeActive: true,
            keepAwakeLabel: "Active",
            focusTimerActive: true,
            focusTimerLabel: "Focus 21:00"
        )
        try MacScopeWidgetSnapshotStore.write(sample, baseDirectory: tempDir)
        let loaded = try #require(MacScopeWidgetSnapshotStore.read(baseDirectory: tempDir))
        #expect(loaded.macName == "Test Mac")
        #expect(loaded.cpuPercent == 31.5)
        #expect(loaded.keepAwakeActive == true)
        #expect(loaded.focusTimerLabel == "Focus 21:00")
    }

    @Test("Process detail inspector and network connection collector run safely on live process")
    func liveSocketAndProcessInspector() async throws {
        let collector = NetworkConnectionCollector()
        let sockets = try await collector.sample()
        #expect(sockets.allSatisfy { $0.pid > 0 && !$0.protocolName.isEmpty })

        let details = ProcessDetailInspector.inspect(pid: getpid(), executablePath: Bundle.main.executablePath)
        #expect(details.pid == getpid())
    }
}
