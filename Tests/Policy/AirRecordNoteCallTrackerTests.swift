// Copyright AirRecord contributors. SPDX-License-Identifier: Apache-2.0
import Foundation

func testAirRecordNoteCallTracker() {
    let caller = UUID()
    let other = UUID()
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    let origin = ContinuousClock.now
    var tracker = AirRecordNoteCallTracker()

    func state(_ id: UUID, connected: Bool = true, ended: Bool = false,
               held: Bool = false, outgoing: Bool = false) -> AirRecordCallState {
        AirRecordCallState(id: id, isOutgoing: outgoing, hasConnected: connected,
                           hasEnded: ended, isOnHold: held)
    }
    func instant(_ seconds: Int) -> ContinuousClock.Instant {
        origin.advanced(by: .seconds(seconds))
    }
    func observe(_ calls: [AirRecordCallState], at seconds: Int, clockShift: TimeInterval = 0) {
        tracker.observe(calls, date: date.addingTimeInterval(Double(seconds) + clockShift), now: instant(seconds))
    }

    for outgoing in [false, true] {
        tracker = AirRecordNoteCallTracker()
        observe([state(caller, connected: false, outgoing: outgoing)], at: 0)
        observe([state(caller, outgoing: outgoing)], at: 8)
        tracker.confirmRecording(for: caller)
        observe([state(caller, outgoing: outgoing)], at: 12)
        check(tracker.recent(now: instant(12)) == nil, "do not suggest a title during a live call")
        observe([state(caller, ended: true, outgoing: outgoing)], at: 68)
        observe([], at: 69)
        let expected = AirRecordNoteCall(startedAt: date.addingTimeInterval(8),
                                         durationSeconds: 60, isOutgoing: outgoing)
        check(tracker.recent(now: instant(69)) == expected, "duration excludes ringing and repeated snapshots")
        for offset in [3, 8, 20, 68, 73] {
            check(tracker.recent(matching: date.addingTimeInterval(Double(offset)), now: instant(100)) == expected,
                  "match only a nearby note creation date")
        }
        for offset in [2, 74] {
            check(tracker.recent(matching: date.addingTimeInterval(Double(offset)), now: instant(100)) == nil,
                  "reject unrelated notes")
        }
        check(tracker.recent(now: instant(667)) == expected && tracker.recent(now: instant(668)) == nil,
              "suggestion expires ten minutes after hangup")
    }

    let ringing = state(caller, connected: false)
    for snapshot in [[state(caller), state(other)], [state(caller, held: true)], [state(other)], [ringing]] {
        tracker = AirRecordNoteCallTracker()
        observe([ringing], at: 0)
        observe([state(caller)], at: 1)
        tracker.confirmRecording(for: caller)
        observe(snapshot, at: 2)
        observe([state(caller)], at: 3)
        tracker.confirmRecording(for: caller)
        observe([], at: 20)
        check(tracker.recent(now: instant(20)) == nil, "ambiguous call sessions stay excluded until idle")
    }

    tracker = AirRecordNoteCallTracker()
    observe([state(caller)], at: 0)
    tracker.confirmRecording(for: caller)
    observe([], at: 5)
    check(tracker.recent(now: instant(5)) == nil, "never guess when monitoring began after connection")
    observe([ringing], at: 6)
    tracker.confirmRecording(for: caller)
    observe([state(caller)], at: 7)
    tracker.confirmRecording(for: other)
    observe([], at: 10)
    check(tracker.recent(now: instant(10)) == nil, "require confirmation for this connected call")
    observe([ringing], at: 11)
    observe([state(caller)], at: 12)
    tracker.confirmRecording(for: caller)
    observe([], at: 20, clockShift: 3600)
    check(tracker.recent(now: instant(20)) == nil, "reject an inconsistent wall clock")
    observe([ringing], at: 21)
    observe([state(caller)], at: 22)
    tracker.confirmRecording(for: caller)
    observe([], at: 50)
    check(tracker.recent(now: instant(50))?.durationSeconds == 28, "a disappeared call also ends timing")
    observe([state(other, connected: false)], at: 51)
    check(tracker.recent(now: instant(51)) == nil, "redial clears the previous suggestion immediately")
    observe([], at: 52)
    check(tracker.recent(now: instant(52)) == nil, "a missed call cannot restore a previous suggestion")
}
