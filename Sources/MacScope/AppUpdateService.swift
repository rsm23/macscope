import AppKit
import CryptoKit
import Foundation
import Observation
import SwiftUI

struct AppSemanticVersion: Comparable, Hashable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrefix = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        let core = withoutPrefix.split(separator: "-", maxSplits: 1).first.map(String.init) ?? withoutPrefix
        let parts = core.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        major = parts[0]
        minor = parts.count > 1 ? parts[1] : 0
        patch = parts.count > 2 ? parts[2] : 0
    }

    var formatted: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

struct AppReleaseUpdate: Identifiable, Hashable, Sendable {
    var id: String { version }
    let version: String
    let title: String
    let releaseNotes: String
    let releasePageURL: URL
    let dmgDownloadURL: URL?
    let sha256URL: URL?
    let publishedAt: Date?
}

@MainActor
@Observable
final class AppUpdateService {
    static let autoCheckKey = "appUpdate.autoCheckEnabled"
    static let lastCheckedKey = "appUpdate.lastCheckedAt"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/rsm23/macscope/releases/latest")!

    var currentVersion: String
    var availableUpdate: AppReleaseUpdate?
    var isChecking = false
    var isDownloading = false
    var downloadProgress: Double?
    var lastCheckedAt: Date?
    var statusMessage: String?
    var errorMessage: String?
    var verifiedInstallerURL: URL?

    var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoCheckKey)
        }
    }

    private let session: URLSession

    init(
        currentVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.7",
        session: URLSession = .shared
    ) {
        self.currentVersion = currentVersion
        self.session = session
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.autoCheckKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = defaults.bool(forKey: Self.autoCheckKey)
        }
        let lastEpoch = defaults.double(forKey: Self.lastCheckedKey)
        if lastEpoch > 0 {
            self.lastCheckedAt = Date(timeIntervalSince1970: lastEpoch)
        }
    }

    func checkAutomaticallyIfDue() {
        guard autoCheckEnabled, !isChecking else { return }
        if let lastCheckedAt, Date.now.timeIntervalSince(lastCheckedAt) < 24 * 3_600 {
            return
        }
        Task { await checkForUpdates(userInitiated: false) }
    }

    func checkForUpdates(userInitiated: Bool = true) async {
        guard !isChecking else { return }
        isChecking = true
        errorMessage = nil
        if userInitiated { statusMessage = "Checking GitHub Releases…" }
        defer { isChecking = false }

        do {
            var request = URLRequest(url: Self.latestReleaseAPIURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("MacScope/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 15

            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }

            let parsed = try Self.parseGitHubRelease(data: data)
            let now = Date.now
            lastCheckedAt = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastCheckedKey)

            if Self.isNewer(candidate: parsed.version, than: currentVersion) {
                availableUpdate = parsed
                statusMessage = "MacScope \(parsed.version) is available."
            } else {
                availableUpdate = nil
                statusMessage = "MacScope \(currentVersion) is up to date."
            }
        } catch {
            if userInitiated {
                errorMessage = "Unable to check for updates: \(error.localizedDescription)"
                statusMessage = nil
            }
        }
    }

    func downloadAndVerifyUpdate() async {
        guard let update = availableUpdate, let dmgURL = update.dmgDownloadURL, !isDownloading else { return }
        isDownloading = true
        errorMessage = nil
        verifiedInstallerURL = nil
        downloadProgress = 0
        statusMessage = "Downloading MacScope \(update.version)…"
        defer {
            isDownloading = false
            downloadProgress = nil
        }

        do {
            var dmgRequest = URLRequest(url: dmgURL)
            dmgRequest.setValue("MacScope/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (tempURL, response) = try await session.download(for: dmgRequest)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            defer { try? FileManager.default.removeItem(at: tempURL) }

            let downloadedDigest = try Self.sha256Hex(ofFileAt: tempURL)

            if let shaURL = update.sha256URL {
                statusMessage = "Verifying SHA-256 checksum…"
                var shaRequest = URLRequest(url: shaURL)
                shaRequest.setValue("MacScope/\(currentVersion)", forHTTPHeaderField: "User-Agent")
                let (shaData, shaResponse) = try await session.data(for: shaRequest)
                guard let shaHTTP = shaResponse as? HTTPURLResponse, (200..<300).contains(shaHTTP.statusCode),
                      let expectedDigest = Self.parseSHA256Text(String(decoding: shaData, as: UTF8.self)) else {
                    throw NSError(
                        domain: "MacScopeUpdate",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Unable to read the release SHA-256 checksum file."]
                    )
                }
                guard downloadedDigest.caseInsensitiveCompare(expectedDigest) == .orderedSame else {
                    throw NSError(
                        domain: "MacScopeUpdate",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Downloaded DMG failed SHA-256 verification and was discarded."]
                    )
                }
            }

            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let destination = downloads.appendingPathComponent("MacScope-\(update.version)-arm64.dmg")
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: tempURL, to: destination)

            verifiedInstallerURL = destination
            statusMessage = update.sha256URL != nil
                ? "Verified SHA-256 checksum. Ready to open \(destination.lastPathComponent)."
                : "Downloaded \(destination.lastPathComponent)."
            NSWorkspace.shared.open(destination)
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = nil
        }
    }

    nonisolated static func isNewer(candidate: String, than current: String) -> Bool {
        guard let lhs = AppSemanticVersion(candidate), let rhs = AppSemanticVersion(current) else {
            return false
        }
        return lhs > rhs
    }

    nonisolated static func parseSHA256Text(_ text: String) -> String? {
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            if token.count == 64, token.allSatisfy({ $0.isHexDigit }) {
                return String(token).lowercased()
            }
        }
        return nil
    }

    nonisolated static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 256 * 1_024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func parseGitHubRelease(data: Data) throws -> AppReleaseUpdate {
        struct AssetPayload: Decodable {
            let name: String
            let browser_download_url: String
        }
        struct ReleasePayload: Decodable {
            let tag_name: String
            let name: String?
            let body: String?
            let html_url: String
            let published_at: String?
            let assets: [AssetPayload]?
        }

        let payload = try JSONDecoder().decode(ReleasePayload.self, from: data)
        guard let version = AppSemanticVersion(payload.tag_name)?.formatted,
              let releaseURL = URL(string: payload.html_url) else {
            throw URLError(.cannotParseResponse)
        }

        let assets = payload.assets ?? []
        let dmgAsset = assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        let shaAsset = assets.first { $0.name.lowercased().hasSuffix(".dmg.sha256") }
        let formatter = ISO8601DateFormatter()

        return AppReleaseUpdate(
            version: version,
            title: payload.name?.isEmpty == false ? payload.name! : "MacScope \(version)",
            releaseNotes: payload.body ?? "",
            releasePageURL: releaseURL,
            dmgDownloadURL: dmgAsset.flatMap { URL(string: $0.browser_download_url) },
            sha256URL: shaAsset.flatMap { URL(string: $0.browser_download_url) },
            publishedAt: payload.published_at.flatMap { formatter.date(from: $0) }
        )
    }
}
