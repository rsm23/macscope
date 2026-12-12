import Foundation
import Observation
import UserNotifications

/// Shared by the menu bar and Dock. Only the visible readout needs a ticking clock.
@MainActor
@Observable
final class QuickTimer {
    enum Mode: Equatable {
        case focus, shortBreak, countdown(Int), stopwatch

        var title: String {
            switch self {
            case .focus: "Focus"
            case .shortBreak: "Break"
            case .countdown: "Timer"
            case .stopwatch: "Stopwatch"
            }
        }

        var minutes: Int? {
            switch self {
            case .focus: 25
            case .shortBreak: 5
            case .countdown(let minutes): minutes
            case .stopwatch: nil
            }
        }
    }

    enum Phase: Equatable {
        case idle, running(since: ContinuousClock.Instant), paused, finished
    }

    private(set) var phase: Phase = .idle
    private(set) var mode: Mode = .focus
    private var accumulated = Duration.zero
    @ObservationIgnored private var alarm: Task<Void, Never>?

    private let completion: @MainActor (Mode) async -> Void

    init(completion: @escaping @MainActor (Mode) async -> Void = QuickTimer.notify) {
        self.completion = completion
    }

    var isFinished: Bool { phase == .finished }
    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    func start(_ mode: Mode) {
        reset()
        self.mode = mode
        resume()
    }

    func reset() {
        alarm?.cancel()
        alarm = nil
        phase = .idle
        accumulated = .zero
        mode = .focus
    }

    func pause() {
        guard case .running(let since) = phase else { return }
        accumulated += since.duration(to: .now)
        alarm?.cancel()
        alarm = nil
        phase = .paused
    }

    func resume() {
        guard phase == .paused || phase == .idle else { return }
        let now = ContinuousClock.now
        phase = .running(since: now)
        guard let minutes = mode.minutes else { return }
        let deadline = now + .seconds(minutes * 60) - accumulated
        alarm = Task { [weak self] in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled, let self else { return }
            phase = .finished
            await completion(mode)
        }
    }

    private static func notify(_ mode: Mode) async {
        guard let minutes = mode.minutes else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard !Task.isCancelled, settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(mode.title) complete"
        content.body = mode == .focus ? "Time for a break." : "Your \(minutes)-minute session has ended."
        try? await center.add(UNNotificationRequest(identifier: "quick.timer", content: content, trigger: nil))
    }

    func readout(at now: ContinuousClock.Instant = .now) -> String {
        if isFinished { return "Done" }
        var elapsed = accumulated
        if case .running(let since) = phase { elapsed += since.duration(to: now) }
        let seconds = max(0, Int(elapsed.components.seconds))
        let value = mode.minutes.map { max(0, $0 * 60 - seconds) } ?? seconds
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
