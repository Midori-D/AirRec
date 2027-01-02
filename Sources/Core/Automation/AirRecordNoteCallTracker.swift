// Copyright AirRecord contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Observed call timing, not the length of an audio attachment.
struct AirRecordNoteCall: Equatable, Sendable {
    let startedAt: Date
    let durationSeconds: Int
    let isOutgoing: Bool
}

/// Keeps at most one suggestion in memory. A completed suggestion retains no call ID.
struct AirRecordNoteCallTracker {
    static let lifetime: Duration = .seconds(600)
    private static let tolerance: TimeInterval = 5

    private struct Candidate {
        let id: UUID
        let isOutgoing: Bool
        var connection: (date: Date, instant: ContinuousClock.Instant)?
        var confirmed = false
    }

    private var candidate: Candidate?
    private var ignoreUntilIdle = false
    private var completed: (call: AirRecordNoteCall, end: ContinuousClock.Instant)?

    mutating func observe(_ calls: [AirRecordCallState], date: Date = Date(),
                          now: ContinuousClock.Instant = .now) {
        let active = calls.filter { !$0.hasEnded }
        guard let call = active.first else {
            defer {
                candidate = nil
                ignoreUntilIdle = false
            }
            guard let candidate, candidate.confirmed, let start = candidate.connection,
                  calls.allSatisfy({ $0.id == candidate.id }) else { return }
            let elapsed = start.instant.duration(to: now).components.seconds
            // Reject clock changes that could associate an unrelated note.
            guard elapsed > 0, abs(date.timeIntervalSince(start.date) - Double(elapsed)) <= Self.tolerance else { return }
            let call = AirRecordNoteCall(startedAt: start.date, durationSeconds: Int(elapsed),
                                         isOutgoing: candidate.isOutgoing)
            completed = (call, now)
            return
        }

        completed = nil
        guard !ignoreUntilIdle else { return }
        if candidate == nil && !call.hasConnected {
            candidate = Candidate(id: call.id, isOutgoing: call.isOutgoing)
        }
        // Never infer a start from an already connected call or an ambiguous handoff.
        guard active.count == 1, !call.isOnHold, candidate?.id == call.id,
              candidate?.isOutgoing == call.isOutgoing, call.hasConnected || candidate?.connection == nil else {
            candidate = nil
            ignoreUntilIdle = true
            return
        }
        if call.hasConnected && candidate?.connection == nil {
            candidate?.connection = (date, now)
        }
    }

    mutating func confirmRecording(for id: UUID) {
        guard candidate?.id == id, candidate?.connection != nil else { return }
        candidate?.confirmed = true
    }

    func recent(matching noteDate: Date? = nil, now: ContinuousClock.Instant = .now) -> AirRecordNoteCall? {
        guard let completed, now >= completed.end, now < completed.end.advanced(by: Self.lifetime) else { return nil }
        let call = completed.call
        if let noteDate {
            let offset = noteDate.timeIntervalSince(call.startedAt)
            guard offset >= -Self.tolerance, offset <= Double(call.durationSeconds) + Self.tolerance else { return nil }
        }
        return call
    }
}
