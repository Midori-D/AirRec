// Copyright 2026 AirRecord contributors. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import Combine
import Foundation

/// Records action invocations locally. A recording result says nothing about
/// whether the user's subsequent Shortcuts actions ran.
@MainActor
final class AirRecordShortcutPresence: ObservableObject {
    static let shared = AirRecordShortcutPresence()

    @Published private(set) var lastIncomingEndActionRunAt: Date?
    @Published private(set) var lastRecordingCheck: AirRecordRecordingCheck?

    private let defaults: UserDefaults
    private var currentCheckID: UUID?
    private static let recordingKey = "AirRecord.shortcuts.lastRecordingCheck"
    private static let incomingEndActionKey = "AirRecord.shortcuts.incomingCallEnd.lastActionRunAt"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastIncomingEndActionRunAt = defaults.object(forKey: Self.incomingEndActionKey) as? Date
        if let data = defaults.data(forKey: Self.recordingKey) {
            lastRecordingCheck = AirRecordRecordingCheck.restored(from: data)
        }
    }

    struct RecordingRun {
        let id = UUID()
        let startedAt = Date()
        let start = ContinuousClock.now
    }

    func beginRecordingCheck() -> RecordingRun {
        let run = RecordingRun()
        currentCheckID = run.id
        saveCheck(AirRecordRecordingCheck(startedAt: run.startedAt))
        return run
    }

    func finishRecordingCheck(_ run: RecordingRun, result: AirRecordRecordingCheck.Outcome) -> AirRecordRecordingCheck {
        var check = AirRecordRecordingCheck(startedAt: run.startedAt)
        check.finish(result, elapsed: run.start.duration(to: .now))
        // A late completion from a previous call must not replace a newer run.
        if currentCheckID == run.id {
            currentCheckID = nil
            saveCheck(check)
        }
        return check
    }

    private func saveCheck(_ check: AirRecordRecordingCheck) {
        lastRecordingCheck = check
        if let data = try? JSONEncoder().encode(check) {
            defaults.set(data, forKey: Self.recordingKey)
        }
    }

    func recordIncomingEndActionRun() {
        let now = Date()
        lastIncomingEndActionRunAt = now
        defaults.set(now, forKey: Self.incomingEndActionKey)
    }
}
#endif
