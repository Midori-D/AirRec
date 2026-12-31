// Copyright 2026 AirRecord contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Track alert requests separately from calls already observed without an alert.
struct AirRecordCallAlertPolicy {
    private var observed = Set<UUID>()
    private var requested = Set<UUID>()

    mutating func beginMonitoring(calls: [AirRecordCallState]) {
        let active = calls.filter { !$0.hasEnded }
        requested.formIntersection(active.map(\.id))
        // Leave ringing calls eligible even if answered before the first evaluation.
        observed = Set(active.filter { $0.hasConnected || $0.isOnHold }.map(\.id))
    }

    mutating func notifications(calls: [AirRecordCallState], enabled: Bool) -> [AirRecordCallState] {
        let active = calls.filter { !$0.hasEnded }
        let previous = observed
        observed = Set(active.map(\.id))
        requested.formIntersection(observed)
        guard enabled else { return [] }

        return active.filter { call in
            guard !call.isOnHold else { return false }
            if call.hasConnected {
                // A quick answer can skip the ringing snapshot. Never replay a
                // call on unhold, re-enabling alerts, or returning to one call.
                guard !call.isOutgoing, active.count == 1, !previous.contains(call.id) else { return false }
            } else if call.isOutgoing && active.count != 1 {
                return false
            }
            return requested.insert(call.id).inserted
        }
    }
}
