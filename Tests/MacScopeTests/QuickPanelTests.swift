import AppKit
import SwiftUI
import Testing
@testable import MacScope

@Suite("Quick controls")
struct QuickPanelTests {
    @Test("Pinned shortcuts preserve order and ignore unknown or repeated IDs")
    func pinnedShortcuts() {
        #expect(QuickShortcut.pins(from: "notes|missing|lock|notes") == [.notes, .lock])
        #expect(QuickShortcut.pins(from: "missing") == QuickShortcut.defaults)
        #expect(QuickShortcut.pins(from: "") == QuickShortcut.defaults)
        let available = QuickShortcut.available(disabled: "clipboard|notes")
        #expect(!available.contains(.notes))
        #expect(!available.contains(.cleanLink))
        #expect(!available.contains(.shelf))
        #expect(available.contains(.sound))
    }

    @Test("Focus, break and stopwatch use elapsed time and stop while paused")
    @MainActor
    func timerModes() throws {
        let timer = QuickTimer()
        timer.start(.focus)
        guard case .running(let start) = timer.phase else {
            Issue.record("Focus did not start")
            return
        }
        #expect(timer.readout(at: start + .seconds(61)) == "23:59")
        #expect(timer.readout(at: start + .seconds(1600)) == "00:00")
        timer.start(.shortBreak)
        #expect(timer.readout() == "05:00")
        timer.pause()
        #expect(timer.phase == .paused)
        #expect(timer.readout(at: .now + .seconds(90)) == "05:00")
        timer.resume()
        #expect(timer.isRunning)
        timer.start(.stopwatch)
        guard case .running(let secondStart) = timer.phase else {
            Issue.record("Stopwatch did not start")
            return
        }
        #expect(timer.readout(at: secondStart + .seconds(3601)) == "60:01")
        timer.reset()
        #expect(timer.phase == .idle)
        #expect(timer.readout() == "25:00")
    }

    @Test("A replaced timer cannot signal completion")
    @MainActor
    func timerCompletion() async throws {
        var completions: [QuickTimer.Mode] = []
        let timer = QuickTimer { completions.append($0) }
        timer.start(.countdown(0))
        timer.start(.stopwatch)
        try await Task.sleep(for: .milliseconds(20))
        #expect(completions.isEmpty)
        timer.start(.countdown(0))
        let limit = ContinuousClock.now + .seconds(2)
        while !timer.isFinished && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(completions == [.countdown(0)])
        #expect(timer.readout() == "Done")
        timer.reset()
        #expect(!timer.isFinished)
    }

    @Test("Default Quick controls fit without scrolling", arguments: [ColorScheme.light, .dark])
    @MainActor
    func quickLayout(scheme: ColorScheme) {
        let defaults = UserDefaults(suiteName: "QuickPanelLayout.\(UUID().uuidString)")!
        let model = AppModel(alertNotifications: UsageAlertNotificationController(center: nil), startsUtilityServer: false)
        let view = NSHostingView(rootView: MenuBarQuickPanel(model: model, openUtilities: {})
            .defaultAppStorage(defaults)
            .environment(\.colorScheme, scheme)
            .frame(width: 372))
        #expect(view.fittingSize.height <= 290)
        #expect(view.fittingSize.height > 240)
    }
}
