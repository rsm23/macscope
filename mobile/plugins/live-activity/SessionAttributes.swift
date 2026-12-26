import ActivityKit
import Foundation

struct SessionAttributes: ActivityAttributes {
    // Opaque pairing identifier. No Mac name, metrics or credentials on the Lock Screen.
    let pairing: String

    struct ContentState: Codable, Hashable {
        var mode: String?
        var timerAnchor: Date?
        var awake: Bool
        var awakeUntil: Date?

        var staleDate: Date {
            let deadlines = [mode == "Stopwatch" ? nil : timerAnchor, awakeUntil].compactMap { $0 }
            return deadlines.min() ?? Date.now.addingTimeInterval(15 * 60)
        }
    }
}
