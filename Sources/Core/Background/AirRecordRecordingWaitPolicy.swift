// Copyright 2026 AirRecord contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// A Shortcut watches the call and monitor session that existed at invocation.
/// A later call, including an immediate redial, must not satisfy this wait.
struct AirRecordRecordingWaitPolicy: Sendable {
    enum NativeOutcome {
        case confirmed, alreadyRecording, submittedUnconfirmed, failedAfterReservation, expired
    }

    struct NativeResult {
        let outcome: NativeOutcome
        let generation: UInt64
    }

    enum Result: String, Codable, Sendable {
        case confirmed, unconfirmed, stopped, superseded, timedOut, cancelled
        case callEnded, callChanged, multipleCalls
        case notReady, noSingleCall, interrupted
    }

    static let timeoutSeconds: Int64 = 60
    let startedAt: ContinuousClock.Instant
    let deadline: ContinuousClock.Instant
    let callID: UUID
    private let generation: UInt64

    init?(calls: [AirRecordCallState], generation: UInt64,
          startedAt: ContinuousClock.Instant = .now) {
        let active = calls.filter { !$0.hasEnded }
        guard active.count == 1, let call = active.first else { return nil }
        self.callID = call.id
        self.generation = generation
        self.startedAt = startedAt
        deadline = startedAt.advanced(by: .seconds(Self.timeoutSeconds))
    }

    /// nil means the same call is still waiting for a definitive result.
    func result(now: ContinuousClock.Instant, calls: [AirRecordCallState],
                currentGeneration: UInt64?, nativeResult: NativeResult?,
                nativeWorkInFlight: Bool, cancelled: Bool) -> Result? {
        if cancelled { return .cancelled }
        guard let currentGeneration else { return .stopped }
        guard currentGeneration == generation else { return .superseded }
        guard now < deadline else { return .timedOut }

        let active = calls.filter { !$0.hasEnded }
        guard active.count <= 1 else { return .multipleCalls }
        guard let call = active.first else { return .callEnded }
        guard call.id == callID else { return .callChanged }
        guard let nativeResult, !nativeWorkInFlight else { return nil }
        guard nativeResult.generation == generation else { return .superseded }
        switch nativeResult.outcome {
        case .confirmed, .alreadyRecording:
            return call.hasConnected && !call.isOnHold ? .confirmed : nil
        case .submittedUnconfirmed, .failedAfterReservation, .expired:
            return .unconfirmed
        }
    }
}
