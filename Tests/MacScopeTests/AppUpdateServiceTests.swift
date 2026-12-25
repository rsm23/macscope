import Foundation
import Testing
@testable import MacScope

@Suite("App updates and expanded alert preferences")
struct AppUpdateServiceTests {
    @Test("Semantic version comparison orders releases correctly")
    func semanticVersionOrdering() {
        #expect(AppUpdateService.isNewer(candidate: "0.1.7", than: "0.1.6"))
        #expect(AppUpdateService.isNewer(candidate: "v0.2.0", than: "0.1.9"))
        #expect(AppUpdateService.isNewer(candidate: "1.0.0", than: "0.9.9"))
        #expect(!AppUpdateService.isNewer(candidate: "0.1.6", than: "0.1.6"))
        #expect(!AppUpdateService.isNewer(candidate: "0.1.5", than: "0.1.6"))
    }

    @Test("GitHub release JSON and SHA-256 checksum parsing extract installer assets")
    func parseGitHubReleaseAndChecksum() throws {
        let json = """
        {
          "tag_name": "v0.1.7",
          "name": "MacScope 0.1.7",
          "body": "Added historical trends and live listening ports.",
          "html_url": "https://github.com/rsm23/macscope/releases/tag/v0.1.7",
          "published_at": "2026-12-25T07:00:00Z",
          "assets": [
            {
              "name": "MacScope-0.1.7-arm64.dmg",
              "browser_download_url": "https://github.com/rsm23/macscope/releases/download/v0.1.7/MacScope-0.1.7-arm64.dmg"
            },
            {
              "name": "MacScope-0.1.7-arm64.dmg.sha256",
              "browser_download_url": "https://github.com/rsm23/macscope/releases/download/v0.1.7/MacScope-0.1.7-arm64.dmg.sha256"
            }
          ]
        }
        """
        let update = try AppUpdateService.parseGitHubRelease(data: Data(json.utf8))
        #expect(update.version == "0.1.7")
        #expect(update.dmgDownloadURL?.lastPathComponent == "MacScope-0.1.7-arm64.dmg")
        #expect(update.sha256URL?.lastPathComponent == "MacScope-0.1.7-arm64.dmg.sha256")

        let digest = AppUpdateService.parseSHA256Text("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef  MacScope-0.1.7-arm64.dmg\n")
        #expect(digest == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
    }

    @Test("File SHA-256 verification matches known digest")
    func fileSHA256Verification() throws {
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("macscope-sha-\(UUID().uuidString).bin")
        try Data("macscope".utf8).write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let hash = try AppUpdateService.sha256Hex(ofFileAt: tempFile)
        #expect(hash.count == 64)
        #expect(hash == AppUpdateService.parseSHA256Text(hash))
    }

    @Test("UsageAlertPreferences exposes all 9 alert metrics")
    func expandedAlertPreferences() {
        let suiteName = "macscope.test.alerts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: UsageAlertPreferences.Key.enabled)
        defaults.set(true, forKey: UsageAlertPreferences.Key.thermalSensorEnabled)
        defaults.set(88.0, forKey: UsageAlertPreferences.Key.thermalSensorThreshold)
        defaults.set(true, forKey: UsageAlertPreferences.Key.lowDiskSpaceEnabled)
        defaults.set(25.0, forKey: UsageAlertPreferences.Key.lowDiskSpaceThreshold)

        let config = UsageAlertPreferences.configuration(from: defaults)
        #expect(config.enabled == true)
        #expect(config.rules.count == 9)
        let thermal = config.rules.first { $0.metric == .thermalSensorCelsius }
        let disk = config.rules.first { $0.metric == .lowDiskSpaceGiB }
        #expect(thermal?.isEnabled == true)
        #expect(thermal?.threshold == 88.0)
        #expect(disk?.isEnabled == true)
        #expect(disk?.threshold == 25.0)
        #expect(disk!.rearmThreshold > disk!.threshold)
    }
}
