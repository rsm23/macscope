import ActivityKit
import Foundation
import React
import UIKit

@objc(MacScopeActivity)
final class MacScopeActivity: NSObject {
    @objc static func requiresMainQueueSetup() -> Bool { false }

    @objc(sync:resolve:reject:)
    func sync(_ values: NSDictionary, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock) {
        Task { @MainActor in
            do {
                try await Self.reconcile(values)
                resolve(nil)
            } catch {
                reject("activity_unavailable", "Check Live Activities in iOS Settings for MacScope Remote.", error)
            }
        }
    }

    @MainActor
    private static func reconcile(_ values: NSDictionary) async throws {
        typealias Session = Activity<SessionAttributes>
        let pairing = values["pairing"] as? String
        var existing: Session?
        for activity in Session.activities {
            if activity.attributes.pairing == pairing && existing == nil {
                existing = activity
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let pairing else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw NSError(domain: "MacScopeActivity", code: 1)
        }
        // While reconnecting, preserve a running countdown for this pairing only.
        if values["waiting"] as? Bool == true { return }
        func date(_ key: String) -> Date? {
            (values[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        }
        let state = SessionAttributes.ContentState(
            mode: values["mode"] as? String, timerAnchor: date("timerAnchor"),
            awake: values["awake"] as? Bool == true, awakeUntil: date("awakeUntil")
        )
        let content = ActivityContent(state: state, staleDate: state.staleDate)
        if let existing {
            await existing.update(content)
        } else if UIApplication.shared.applicationState == .active {
            _ = try Session.request(attributes: SessionAttributes(pairing: pairing), content: content, pushType: nil)
        }
    }
}
