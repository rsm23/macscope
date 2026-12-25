import AppIntents
import Foundation
import MacScopeCore

@MainActor
enum MacScopeLiveAppRegistry {
    static weak var model: AppModel?
}

struct GetMacStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Mac System Status"
    static let description = IntentDescription("Returns a live summary of CPU, memory, battery, power, and thermal status from MacScope.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let summary: String
        if let model = MacScopeLiveAppRegistry.model {
            let snap = model.snapshot
            let memPct = snap.memory.total > 0 ? Double(snap.memory.used) / Double(snap.memory.total) * 100 : 0
            var parts: [String] = [
                String(format: "CPU %.0f%%", snap.cpuUsage),
                String(format: "Memory %.0f%%", memPct)
            ]
            if let charge = snap.battery.chargePercent {
                parts.append(String(format: "Battery %.0f%%", charge))
            }
            if let watts = snap.battery.systemPowerWatts {
                parts.append(String(format: "Power %.1fW", watts))
            }
            if let hottest = snap.deep.sensors.values.filter({ $0.isFinite && $0 > 0 && $0 < 150 }).max() {
                parts.append(String(format: "Temp %.0f°C", hottest))
            }
            summary = parts.joined(separator: " · ")
        } else if let cached = MacScopeWidgetSnapshotStore.read() {
            summary = String(format: "CPU %.0f%% · Memory %.0f%% (last sampled %@)", cached.cpuPercent, cached.memoryPercent, cached.updatedAt.formatted(date: .omitted, time: .shortened))
        } else {
            summary = "Open MacScope to collect live system status."
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

struct StartFocusTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Start MacScope Focus Timer"
    static let description = IntentDescription("Starts a focus or countdown timer in MacScope's Quick Panel.")
    static let openAppWhenRun = false

    @Parameter(title: "Minutes", default: 25)
    var minutes: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = MacScopeLiveAppRegistry.model else {
            return .result(dialog: "MacScope is not running. Open MacScope first to start the focus timer.")
        }
        let clamped = min(max(minutes, 1), 240)
        if clamped == 25 {
            model.quickTimer.start(.focus)
        } else if clamped == 5 {
            model.quickTimer.start(.shortBreak)
        } else {
            model.quickTimer.start(.countdown(clamped))
        }
        return .result(dialog: "Started a \(clamped)-minute MacScope timer.")
    }
}

struct ToggleKeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Set MacScope Keep Awake"
    static let description = IntentDescription("Enables or stops MacScope Keep Awake for a duration.")
    static let openAppWhenRun = false

    @Parameter(title: "Enable", default: true)
    var enabled: Bool

    @Parameter(title: "Minutes (0 for indefinite)", default: 60)
    var minutes: Int

    @Parameter(title: "Keep Display Awake", default: true)
    var keepDisplayAwake: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = MacScopeLiveAppRegistry.model else {
            return .result(dialog: "MacScope is not running. Open MacScope first to manage Keep Awake.")
        }
        if enabled {
            let duration: TimeInterval? = minutes > 0 ? TimeInterval(minutes * 60) : nil
            model.keepAwake.start(duration: duration, includesDisplay: keepDisplayAwake)
            let label = minutes > 0 ? "for \(minutes) minutes" : "indefinitely"
            return .result(dialog: "Keep Awake enabled \(label).")
        } else {
            model.keepAwake.stop()
            return .result(dialog: "Keep Awake stopped.")
        }
    }
}

struct CleanClipboardLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Clean Clipboard Link"
    static let description = IntentDescription("Removes tracking parameters from the URL currently on the clipboard.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = MacScopeLiveAppRegistry.model else {
            return .result(dialog: "MacScope is not running.")
        }
        model.clipboard.cleanCurrentURL()
        let message = model.clipboard.statusMessage ?? "Checked clipboard link."
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct ToggleAppearanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Mac Appearance"
    static let description = IntentDescription("Switches macOS between Light and Dark Mode using MacScope.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = MacScopeLiveAppRegistry.model else {
            return .result(dialog: "MacScope is not running.")
        }
        model.quickToggles.toggleAppearance()
        return .result(dialog: "Toggled macOS appearance.")
    }
}

struct ToggleDesktopIconsIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Desktop Icons"
    static let description = IntentDescription("Shows or hides desktop icons using MacScope.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = MacScopeLiveAppRegistry.model else {
            return .result(dialog: "MacScope is not running.")
        }
        model.quickToggles.setShowsDesktopIcons(!model.quickToggles.showsDesktopIcons)
        return .result(dialog: "Toggled desktop icons.")
    }
}

struct CaptureScreenOCRIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Text with OCR"
    static let description = IntentDescription("Captures a screen region and copies recognized text to the clipboard.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = MacScopeLiveAppRegistry.model else {
            return .result(dialog: "MacScope is starting up.")
        }
        model.screenOCR.recognizeSelection(copy: .text)
        return .result(dialog: "Started screen OCR capture.")
    }
}

struct MacScopeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetMacStatusIntent(),
            phrases: [
                "Get Mac status in \(.applicationName)",
                "Check Mac health with \(.applicationName)"
            ],
            shortTitle: "Mac Status",
            systemImageName: "waveform.path.ecg"
        )
        AppShortcut(
            intent: StartFocusTimerIntent(),
            phrases: [
                "Start focus timer in \(.applicationName)",
                "Start a timer with \(.applicationName)"
            ],
            shortTitle: "Start Focus Timer",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: ToggleKeepAwakeIntent(),
            phrases: [
                "Keep Mac awake with \(.applicationName)",
                "Toggle Keep Awake in \(.applicationName)"
            ],
            shortTitle: "Keep Awake",
            systemImageName: "cup.and.saucer"
        )
        AppShortcut(
            intent: CleanClipboardLinkIntent(),
            phrases: [
                "Clean clipboard link with \(.applicationName)"
            ],
            shortTitle: "Clean Link",
            systemImageName: "link"
        )
    }
}
