// Copyright 2026 CallTap contributors.
// SPDX-License-Identifier: Apache-2.0
// Run with bash Tests/Policy/run.sh.

import Foundation

// AirRec의 에러 규칙 저장소
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fatalError("FAILED: \(message)")
    }
}

let firstID = UUID()
let secondID = UUID()
func call(_ id: UUID = firstID, connected: Bool = true, ended: Bool = false,
          held: Bool = false, outgoing: Bool = false) -> AirRecordCallState {
    AirRecordCallState(id: id, isOutgoing: outgoing, hasConnected: connected, hasEnded: ended, isOnHold: held)
}

// 발신·수신 알림과 빠른 수신 응답
do {
    var alerts = AirRecordCallAlertPolicy()
    let ringing = call(connected: false)
    alerts.beginMonitoring(calls: [ringing])
    check(alerts.notifications(calls: [ringing], enabled: true).map(\.id) == [firstID],
          "initial ringing snapshot still alerts")
    alerts.beginMonitoring(calls: [ringing])
    check(alerts.notifications(calls: [ringing], enabled: true).isEmpty,
          "restart preserves the ringing alert request")
    check(alerts.notifications(calls: [call()], enabled: true).isEmpty,
          "answer after a ringing alert cannot duplicate it")
    check(alerts.notifications(calls: [call(ended: true), call(secondID)], enabled: true).map(\.id) == [secondID],
          "new incoming call first observed connected alerts immediately")
    check(alerts.notifications(calls: [call(secondID)], enabled: true).isEmpty,
          "connected callbacks cannot duplicate the fast-answer alert")
    alerts.beginMonitoring(calls: [ringing])
    check(alerts.notifications(calls: [call()], enabled: true).map(\.id) == [firstID],
          "answer between initial ringing snapshot and first evaluation is not lost")
}

do {
    var alerts = AirRecordCallAlertPolicy()
    alerts.beginMonitoring(calls: [call()])
    check(alerts.notifications(calls: [call()], enabled: true).isEmpty,
          "monitor startup must not alert for an existing conversation")
    check(alerts.notifications(calls: [call(secondID, held: true)], enabled: true).isEmpty
          && alerts.notifications(calls: [call(secondID)], enabled: true).isEmpty,
          "resuming a held incoming call is not a new answer")
    check(alerts.notifications(calls: [call()], enabled: false).isEmpty
          && alerts.notifications(calls: [call()], enabled: true).isEmpty,
          "enabling alerts must not replay a connected call")
    check(alerts.notifications(calls: [call(), call(secondID)], enabled: true).isEmpty
          && alerts.notifications(calls: [call(secondID)], enabled: true).isEmpty,
          "a connected call first seen during overlap never alerts when later alone")
    let waiting = call(connected: false)
    check(alerts.notifications(calls: [call(secondID), waiting], enabled: true).map(\.id) == [firstID],
          "incoming call waiting still alerts")
}

do {
    var alerts = AirRecordCallAlertPolicy()
    let dialing = call(connected: false, outgoing: true)
    alerts.beginMonitoring(calls: [call(secondID)])
    check(alerts.notifications(calls: [call(secondID), dialing], enabled: true).isEmpty,
          "outgoing alert requires one active call")
    check(alerts.notifications(calls: [dialing], enabled: true).map(\.id) == [firstID],
          "a single dialing call still alerts")
    check(alerts.notifications(calls: [call(secondID, outgoing: true)], enabled: true).isEmpty,
          "first observed connected outgoing call must not alert")
}

// 통화 녹음 검사
do {
    var policy = AirRecordPolicy()
    check(policy.decision(calls: [], enabled: true, now: 0) == .noCall,
          "no call")
    check(policy.decision(calls: [call(connected: false)], enabled: true, now: 0) == .connecting,
          "ringing must not start")
    check(!policy.reserveStart(for: firstID, calls: [call(connected: false)]),
          "cannot reserve an unconnected call")
    check(policy.decision(calls: [call()], enabled: true, now: 1) == .inspect(firstID),
          "connected callback starts readiness inspection")
    check(policy.decision(calls: [call()], enabled: true, now: 2) == .inspect(firstID),
          "duplicate callback remains bounded readiness inspection")
    check(policy.reserveStart(for: firstID, calls: [call()]),
          "first tap reservation")
    check(!policy.reserveStart(for: firstID, calls: [call()]),
          "no second reservation")
    check(policy.decision(calls: [call()], enabled: true, now: 3) == .handled(firstID),
          "ambiguous or successful tap is never retried")
    policy.resume()
    check(policy.decision(calls: [call()], enabled: true, now: 4) == .handled(firstID),
          "resume cannot grant a second start tap")
}

// 잠금 상태에 따라 녹음 준비 상태를 검사
do {
    let incoming = call()
    let outgoing = call(outgoing: true)
    check(incoming.permitsRecording(deviceLockState: .unlocked)
          && outgoing.permitsRecording(deviceLockState: .unlocked),
          "a connected call can be inspected when the device is unlocked")
    check(incoming.permitsRecording(deviceLockState: .locked)
          && !outgoing.permitsRecording(deviceLockState: .locked),
          "a locked device permits inspection only for an incoming call")
    check(!incoming.permitsRecording(deviceLockState: nil) && !outgoing.permitsRecording(deviceLockState: nil),
          "an unknown device lock state does not permit inspection")
    check(!call(connected: false).permitsRecording(deviceLockState: .locked)
          && !call(held: true).permitsRecording(deviceLockState: .locked)
          && !call(ended: true).permitsRecording(deviceLockState: .locked),
          "locked recording requires a connected, active, unheld incoming call")
}

// 발신 시 녹음대기
do {
    var policy = AirRecordPolicy()
    let outgoing = call(outgoing: true)
    check(policy.decision(calls: [call(connected: false, outgoing: true)], enabled: true, now: 0)
          == .connecting, "dialing does not start the hang-up grace period")
    check(policy.decision(calls: [outgoing], enabled: true, now: 10) == .settling,
          "outgoing connection leaves time to hang up")
    check(policy.decision(calls: [outgoing], enabled: true, now: 12.9) == .settling,
          "early poll cannot inspect the call screen")
    check(policy.reserveMenuWindow(for: firstID, calls: [outgoing], now: 12.9) == nil,
          "More cannot be reserved during the grace period")
    check(!policy.reserveStart(for: firstID, calls: [outgoing]),
          "recording cannot be reserved during the grace period")
    check(policy.decision(calls: [call(ended: true, outgoing: true)], enabled: true, now: 12.9)
          == .noCall, "hang-up cancels pending inspection")
    check(policy.decision(calls: [outgoing], enabled: true, now: 15) == .settling,
          "a new session with the same UUID gets its own grace period")
    check(policy.decision(calls: [outgoing], enabled: true, now: 17.9) == .settling,
          "a new connection still waits just before three seconds")
    check(policy.decision(calls: [outgoing], enabled: true, now: 18) == .inspect(firstID),
          "a connected outgoing call can be inspected after the grace period")
}

// 발신 시 녹음대기
do {
    var policy = AirRecordPolicy()
    let outgoing = call(outgoing: true)
    check(policy.decision(calls: [call(connected: false, outgoing: true)], enabled: true,
                          now: 0, outgoingDelaySeconds: 0) == .connecting,
          "zero delay still waits for the outgoing connection")
    check(policy.decision(calls: [outgoing], enabled: true, now: 1, outgoingDelaySeconds: 0)
          == .inspect(firstID), "zero delay allows inspection as soon as the call connects")

    let next = call(secondID, outgoing: true)
    check(policy.decision(calls: [next], enabled: true, now: 2, outgoingDelaySeconds: 7) == .settling,
          "a newly connected call uses the selected delay")
    check(policy.decision(calls: [next], enabled: true, now: 8.9, outgoingDelaySeconds: 0) == .settling,
          "changing the setting does not shorten a call's existing wait")
    check(policy.decision(calls: [next], enabled: true, now: 9, outgoingDelaySeconds: 0)
          == .inspect(secondID), "the selected seven-second delay expires at the expected time")
    check(policy.decision(calls: [call()], enabled: true, now: 10, outgoingDelaySeconds: 10)
          == .inspect(firstID), "outgoing delay does not delay connected incoming calls")
    check(AirRecordPolicy.clampedOutgoingDelaySeconds(-1) == 0, "negative delays clamp to zero")
    check(AirRecordPolicy.clampedOutgoingDelaySeconds(11) == 10, "delay cannot exceed ten seconds")
}

// 너무 많다... 아래는 시간날때 분석
do {
    var policy = AirRecordPolicy()
    check(policy.decision(calls: [call(held: true)], enabled: true, now: 0) == .held,
          "held call")
    check(policy.decision(calls: [call(), call(secondID, connected: false)], enabled: true, now: 0)
          == .multipleCalls, "call waiting blocks start too")
    check(policy.decision(calls: [call(), call(secondID, held: true)], enabled: true, now: 1)
          == .multipleCalls, "held second call still counts")
    check(policy.decision(calls: [call()], enabled: true, now: 2) == .inspect(firstID),
          "single remaining connected call can be inspected")
    check(!policy.reserveStart(for: firstID, calls: [call(), call(secondID)]),
          "revalidate active count immediately before tap")
    check(!policy.reserveStart(for: firstID, calls: [call(held: true)]),
          "revalidate hold immediately before tap")
    check(!policy.reserveStart(for: firstID, calls: [call(ended: true)]),
          "revalidate ended immediately before tap")
    check(!policy.reserveStart(for: secondID, calls: [call()]), "must match UUID")
}

do {
    var policy = AirRecordPolicy()
    check(policy.decision(calls: [call()], enabled: false, now: 0) == .paused, "pause")
    check(!policy.reserveStart(for: firstID, calls: [call()]), "no inspection while paused")
    _ = policy.decision(calls: [call()], enabled: true, now: 1)
    _ = policy.decision(calls: [call()], enabled: false, now: 1.1)
    check(!policy.reserveStart(for: firstID, calls: [call()]), "pause revokes a pending tap")
    _ = policy.decision(calls: [call()], enabled: true, now: 1.2)
    policy.markAlreadyRecording(firstID)
    check(!policy.reserveStart(for: firstID, calls: [call()]), "manual recording is respected")
    policy.resume()
    check(policy.decision(calls: [call()], enabled: true, now: 2) == .handled(firstID),
          "manual recording stays handled after resume")
    check(policy.decision(calls: [call(ended: true)], enabled: true, now: 3) == .noCall,
          "ended call removed")
    check(policy.completedCalls.isEmpty, "ended UUID pruned")
    check(policy.decision(calls: [call()], enabled: true, now: 4) == .inspect(firstID),
          "reused UUID after ended session is new")
    check(policy.reserveStart(for: firstID, calls: [call()]), "new session can reserve")
    _ = policy.decision(calls: [], enabled: false, now: 5)
    check(policy.reservedStarts.isEmpty, "cleanup runs while paused too")
}

do {
    var policy = AirRecordPolicy(retryWindow: 2, maximumInspections: 10)
    check(policy.decision(calls: [call()], enabled: true, now: 0) == .inspect(firstID), "window starts")
    check(policy.decision(calls: [call()], enabled: true, now: 3) == .expired(firstID), "deadline bound")
    check(policy.decision(calls: [call()], enabled: true, now: 4) == .handled(firstID),
          "deadline is not reset by another callback")
    policy.resume()
    check(policy.decision(calls: [call()], enabled: true, now: 5) == .handled(firstID),
          "expired call remains handled until new call")
    check(!policy.reserveStart(for: firstID, calls: [call()]), "expired never reserves")
}

do {
    var policy = AirRecordPolicy(retryWindow: 100, maximumInspections: 2)
    _ = policy.decision(calls: [call()], enabled: true, now: 0)
    _ = policy.decision(calls: [call()], enabled: true, now: 0.1)
    check(policy.decision(calls: [call()], enabled: true, now: 0.2) == .expired(firstID),
          "inspection count bound")
}

do {
    check(AirRecordCallUI.recognizes(buttonLabels: ["더 보기", "소리 끔", "스피커", "키패드"]),
          "captured iOS 27 Korean call controls work without a recognized end label")
    check(AirRecordCallUI.recognizes(buttonLabels: ["more options", " MUTE ", "Audio", "Keypad"]),
          "English controls use the same normalized semantic families")
    check(AirRecordCallUI.recognizes(buttonLabels: ["통화 종료", "소리 끔"]),
          "the existing end-call plus control route still works")
    check(!AirRecordCallUI.recognizes(buttonLabels: ["더 보기", "키패드"]),
          "a generic More menu and keypad alone are not a call screen")
    check(!AirRecordCallUI.recognizes(buttonLabels: ["More", "Mute", "음소거", "Keypad"]),
          "multiple mute aliases cannot replace the missing audio family")
    check(!AirRecordCallUI.recognizes(buttonLabels: ["More", "More Options", "Mute", "Speaker", "Keypad"]),
          "an ambiguous More target cannot verify the fallback screen")
    check(!AirRecordCallUI.recognizes(buttonLabels: ["Mute", "Speaker", "Keypad"]),
          "the fallback requires the actual More menu too")
    check(!AirRecordCallUI.recognizes(buttonLabels: ["Hang Up"]),
          "an end-call label alone is insufficient")
    check(!AirRecordCallUI.recognizes(buttonLabels: ["More", "one", "two", "three"]),
          "unknown buttons cannot replace known call controls")
}

do {
    var policy = AirRecordPolicy()
    _ = policy.decision(calls: [call()], enabled: true, now: 0)
    check(policy.reserveMenuWindow(for: firstID, calls: [call()], now: 19.5) == 27.5,
          "a late More request receives eight seconds for menu readiness and confirmation")
    check(policy.reserveMenuWindow(for: firstID, calls: [call()], now: 21) == nil,
          "the same menu cannot repeatedly extend its deadline")
    check(policy.decision(calls: [call()], enabled: true, now: 22) == .inspect(firstID),
          "record inspection survives the old twenty-second boundary")
    check(policy.reserveStart(for: firstID, calls: [call()]), "start can be reserved in menu phase")
    policy.resume()
    check(policy.reserveMenuWindow(for: firstID, calls: [call()], now: 23) == nil,
          "rearm cannot reopen the window of a submitted recording start")
    check(policy.decision(calls: [call()], enabled: true, now: 23) == .handled(firstID),
          "rearm never submits a second recording start")
}

do {
    var policy = AirRecordPolicy()
    _ = policy.decision(calls: [call()], enabled: true, now: 0)
    check(policy.reserveMenuWindow(for: firstID, calls: [call(held: true)], now: 1) == nil,
          "held calls cannot reserve a menu phase")
    check(policy.reserveMenuWindow(for: firstID, calls: [call(), call(secondID)], now: 1) == nil,
          "multiple calls cannot reserve a menu phase")
    check(policy.reserveMenuWindow(for: secondID, calls: [call()], now: 1) == nil,
          "menu phase must match the active call")
    check(policy.reserveMenuWindow(for: firstID, calls: [call()], now: 19.5) != nil,
          "only a valid call enters the menu phase")
    check(policy.decision(calls: [call()], enabled: true, now: 28) == .expired(firstID),
          "menu phase is still bounded")
    check(!policy.reserveStart(for: firstID, calls: [call()]), "expired menu never starts recording")
    check(policy.decision(calls: [], enabled: true, now: 29) == .noCall,
          "ended calls clear their menu reservations")
    check(policy.decision(calls: [call()], enabled: true, now: 30) == .inspect(firstID),
          "a genuinely new session may reuse an ended UUID")
    check(policy.reserveMenuWindow(for: firstID, calls: [call()], now: 30) != nil,
          "the new session can reserve its own menu phase")
}

do {
    var lease = AirRecordKeepAliveLease()
    let current = UUID(), old = UUID()
    lease.begin(current)
    lease.hostDebuggerReported(current)
    lease.helperDebuggerReported(current)
    check(!lease.isValid(now: 10, hostTraced: true), "attach reports without a heartbeat never maintain runtime")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 10)
    check(lease.isValid(now: 16, hostTraced: true), "a fresh, traced two-process session maintains runtime")
    check(!lease.isValid(now: 16.01, hostTraced: true), "stale helper heartbeat revokes runtime")
    check(!lease.isValid(now: 11, hostTraced: false), "persistent JIT state cannot replace live host tracing")
    lease.receivedHeartbeat(old, hostAttached: false, helperTraced: false, now: 11)
    check(lease.isValid(now: 11, hostTraced: true), "an old session cannot revoke a newer lease")
    lease.receivedHeartbeat(current, hostAttached: false, helperTraced: true, now: 12)
    check(!lease.isValid(now: 12, hostTraced: true), "negative peer evidence revokes immediately")
    lease.invalidate()
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 13)
    check(!lease.isValid(now: 13, hostTraced: true), "late heartbeat after Stop cannot restore a lease")
    lease.begin(old)
    lease.hostDebuggerReported(current)
    lease.helperDebuggerReported(current)
    lease.receivedHeartbeat(old, hostAttached: true, helperTraced: true, now: 20)
    check(!lease.isValid(now: 20, hostTraced: true), "old debugger completions cannot complete a new session")
}

do {
    let current = UUID()
    var lease = AirRecordKeepAliveLease()
    check(lease.issue(now: 10, hostTraced: true) == .missingEvidence,
          "an unconfigured lease reports missing evidence")
    lease.begin(current)
    lease.hostDebuggerReported(current)
    lease.helperDebuggerReported(current)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 10)
    check(lease.issue(now: 17, hostTraced: true) == .staleHeartbeat,
          "a delayed heartbeat is distinguished from a detached host")
    check(lease.issue(now: 17, hostTraced: false) == .hostUntraced,
          "actual host trace loss is not treated as only a delayed heartbeat")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: false, now: 17)
    check(lease.issue(now: 17, hostTraced: true) == .helperUntraced,
          "negative helper trace evidence is diagnosed immediately")
    check(lease.issue(now: .nan, hostTraced: true) == .invalidTime,
          "non-finite diagnostic time fails closed")
}

do {
    let current = UUID()
    var lease = AirRecordKeepAliveLease()
    lease.begin(current)
    lease.hostDebuggerReported(current)
    lease.helperDebuggerReported(current)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 10)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 17, sampledAt: 10)
    check(lease.heartbeat == 10 && lease.issue(now: 17, hostTraced: true) == .staleHeartbeat,
          "a queued old heartbeat cannot become fresh at receive time")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 17, sampledAt: 18)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 17, sampledAt: .infinity)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: .nan, sampledAt: 17)
    check(lease.heartbeat == 10, "future and non-finite samples cannot refresh evidence")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 17, sampledAt: 16)
    check(lease.heartbeatAge(now: 18) == 2,
          "freshness measures sampling age instead of callback age")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 18, sampledAt: 15.5)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 16.9, sampledAt: 16.5)
    check(lease.heartbeat == 16, "backwards sampling or receive clocks cannot replace newer evidence")
    check(lease.issue(now: 16.5, hostTraced: true) == .invalidTime,
          "a backwards current clock is reported separately")
}

do {
    let current = UUID(), old = UUID()
    var lease = AirRecordKeepAliveLease()
    lease.begin(current)
    lease.hostDebuggerReported(current)
    lease.helperDebuggerReported(current)
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 10)
    guard let ping = lease.beginRecheck(current, now: 20) else { fatalError("expected recheck") }
    check(lease.pendingDeadline == 28 && lease.sentAt == 20,
          "a recheck has a fixed eight-second deadline")
    check(lease.beginRecheck(current, now: 21) == nil && lease.pendingDeadline == 28,
          "repeated health ticks cannot extend an outstanding challenge")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 21, sampledAt: 21)
    check(lease.issue(now: 21, hostTraced: true) == .challengePending
          && !lease.isValid(now: 21, hostTraced: true),
          "even a positive ordinary heartbeat cannot satisfy the pending challenge")
    check(!lease.acceptPong(old, pingID: ping, sampledAt: 22, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 22),
          "an old session cannot answer the current challenge")
    check(!lease.acceptPong(current, pingID: ping + 1, sampledAt: 22, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 22),
          "a mismatched challenge identifier is rejected")
    check(!lease.acceptPong(current, pingID: ping, sampledAt: 19.9, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 22),
          "a sample predating the ping cannot prove a fresh peer response")
    check(!lease.acceptPong(current, pingID: ping, sampledAt: 23, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 22),
          "a pong with a future sample is rejected")
    check(!lease.acceptPong(current, pingID: ping, sampledAt: 22, hostAttached: true,
                           helperTraced: true, hostTraced: false, now: 22),
          "a fresh pong cannot replace actual host tracing")
    check(!lease.acceptPong(current, pingID: ping, sampledAt: 22, hostAttached: true,
                           helperTraced: false, hostTraced: true, now: 22),
          "a fresh pong cannot replace actual helper tracing")
    check(!lease.acceptPong(current, pingID: ping, sampledAt: 22, hostAttached: false,
                           helperTraced: true, hostTraced: true, now: 22),
          "a helper without a host debugger connection cannot restore runtime")
    check(lease.pendingID == ping && lease.pendingDeadline == 28,
          "rejected responses neither clear nor extend the challenge")
    check(lease.acceptPong(current, pingID: ping, sampledAt: 22.5, hostAttached: true,
                          helperTraced: true, hostTraced: true, now: 23),
          "a fresh matching pong restores the current two-process session")
    check(lease.isValid(now: 23, hostTraced: true) && lease.pendingID == nil
          && lease.pendingDeadline == nil && lease.sentAt == nil,
          "successful recovery clears the challenge and leaves valid fresh evidence")
    guard let next = lease.beginRecheck(current, now: 30) else { fatalError("expected next recheck") }
    check(next != ping, "each challenge in one session uses a new identifier")
    check(!lease.acceptPong(current, pingID: ping, sampledAt: 30, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 30),
          "a delayed old pong cannot satisfy a newer challenge")
    check(!lease.recheckExpired(now: 37.99) && lease.recheckExpired(now: 38),
          "the recovery deadline expires at its original bound")
    check(!lease.acceptPong(current, pingID: next, sampledAt: 38, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 38),
          "an expired challenge cannot revive the session")
    lease.receivedHeartbeat(current, hostAttached: true, helperTraced: true, now: 39, sampledAt: 39)
    check(!lease.isValid(now: 39, hostTraced: true) && lease.pendingDeadline == 38,
          "ordinary heartbeat after timeout still cannot revive or extend recovery")
    lease.invalidate()
    check(!lease.acceptPong(current, pingID: next, sampledAt: 39, hostAttached: true,
                           helperTraced: true, hostTraced: true, now: 39),
          "late pong after Stop cannot restore a lease")
    check(lease.pendingID == nil && lease.pendingDeadline == nil && !lease.recheckExpired(now: 40),
          "Stop removes all pending recovery state")
}

do {
    let nonce = String(repeating: "a", count: 64)
    let hello = AirRecordKeepAliveMessage(type: "hello", session: firstID.uuidString, nonce: nonce, helperPID: 42)
    let data = try AirRecordKeepAliveWire.encode(hello)
    var buffer = Data()
    let incomplete = try AirRecordKeepAliveWire.append(Data(data.prefix(7)), to: &buffer)
    check(incomplete.isEmpty,
          "a split IPC frame waits for the remaining bytes")
    let messages = try AirRecordKeepAliveWire.append(Data(data.dropFirst(7)) + data, to: &buffer)
    check(messages.count == 2 && messages.allSatisfy { $0.helperPID == 42 } && buffer.isEmpty,
          "fragmented and coalesced IPC frames preserve message boundaries")
    check(AirRecordKeepAliveWire.matchesNonce(nonce, nonce), "matching session nonce is accepted")
    check(!AirRecordKeepAliveWire.matchesNonce(nonce, String(repeating: "b", count: 64)), "wrong nonce is rejected")
    do {
        _ = try AirRecordKeepAliveWire.append(Data(repeating: 65, count: AirRecordKeepAliveWire.maximumFrameBytes + 2), to: &buffer)
        check(false, "oversized IPC data must be rejected")
    } catch { }
    do {
        var invalid = Data()
        _ = try AirRecordKeepAliveWire.append(Data("\n".utf8), to: &invalid)
        check(false, "empty IPC frame must be rejected")
    } catch { }
}

do {
    var location = AirRecordLocationSessionPolicy()
    check(location.session == nil && !location.isReady,
          "location standby begins without an execution session")
    let current = location.begin()
    check(location.matches(current) && !location.isReady && location.lastSampledAt == nil,
          "starting or waiting for permission does not claim location readiness")
    check(!location.receivedSample(for: current, now: 1_000, sampledAt: 939.9)
          && !location.isReady,
          "a delayed cached fix cannot establish readiness at callback time")
    check(location.receivedSample(for: current, now: 1_000, sampledAt: 940)
          && location.isReady,
          "a first sample within sixty seconds establishes this manager's readiness")
    check(location.matches(current) && location.isReady,
          "an already running location session can be reused without beginning a new generation")
}

do {
    var location = AirRecordLocationSessionPolicy()
    let current = location.begin()
    for sample in [TimeInterval.nan, .infinity, -.infinity, -1, 1_001] {
        check(!location.receivedSample(for: current, now: 1_000, sampledAt: sample),
              "invalid or future location sampling times cannot establish readiness")
    }
    for received in [TimeInterval.nan, .infinity, -.infinity, -1] {
        check(!location.receivedSample(for: current, now: received, sampledAt: 999),
              "invalid callback times cannot establish readiness")
    }
    check(!location.isReady && location.lastSampledAt == nil,
          "rejected initial callbacks leave the session unready")
    check(location.receivedSample(for: current, now: 1_000, sampledAt: 999),
          "valid data can arrive after permission and invalid cached callbacks")
    check(!location.receivedSample(for: current, now: 1_001, sampledAt: 998),
          "out-of-order location data cannot replace a newer accepted sample")
    check(!location.receivedSample(for: current, now: 999.5, sampledAt: 999.5),
          "a backwards callback clock does not replace current session evidence")
    check(location.lastSampledAt == 999 && location.isReady,
          "rejected later samples preserve valid execution evidence")
}

do {
    var location = AirRecordLocationSessionPolicy()
    let old = location.begin()
    check(location.receivedSample(for: old, now: 1_000, sampledAt: 1_000),
          "the initial manager establishes readiness")
    let current = location.begin()
    check(current != old && !location.isReady,
          "a replacement manager requires a new generation and a new fresh sample")
    check(!location.receivedSample(for: old, now: 1_001, sampledAt: 1_001)
          && !location.isReady,
          "a queued callback from the previous manager cannot ready the replacement")
    check(!location.pause(for: old) && location.matches(current),
          "an old manager's pause callback cannot stop the replacement")
    check(location.receivedSample(for: current, now: 1_002, sampledAt: 1_002),
          "the replacement manager can independently establish readiness")
    check(location.pause(for: current) && !location.isReady && location.session == nil,
          "a current pause revokes execution and invalidates its generation")
    check(!location.receivedSample(for: current, now: 1_003, sampledAt: 1_003),
          "a callback arriving after pause cannot silently resume execution")
}

do {
    var location = AirRecordLocationSessionPolicy()
    let stopped = location.begin()
    location.stop()
    check(!location.matches(stopped) && !location.isReady,
          "Stop revokes a pending permission or sampling session")
    check(!location.receivedSample(for: stopped, now: 1_000, sampledAt: 1_000),
          "late authorization-following data cannot restart a stopped session")
    let current = location.begin()
    check(current != stopped && !location.isReady,
          "an explicit later start waits for its own sample")
    check(location.receivedSample(for: current, now: 1_001, sampledAt: 1_001),
          "the explicit new start can become ready")
    location.stop()
    check(location.session == nil && !location.isReady && location.lastSampledAt == nil,
          "Stop clears the current execution evidence")
}

do {
    var indicator = AirRecordLocationIndicatorPolicy()
    check(indicator.showsBackgroundLocationIndicator,
          "the default preference never suppresses the location indicator")
    for authorization in AirRecordLocationIndicatorPolicy.Authorization.allCases {
        indicator.updateAuthorization(authorization)
        check(indicator.showsBackgroundLocationIndicator,
              "Always authorization alone cannot opt the user into minimization")
    }
    indicator.setMinimizationEnabled(true)
    for authorization in AirRecordLocationIndicatorPolicy.Authorization.allCases where authorization != .always {
        indicator.updateAuthorization(authorization)
        check(indicator.showsBackgroundLocationIndicator,
              "a saved minimization preference cannot hide without actual Always authorization")
    }
    indicator.updateAuthorization(.always)
    check(!indicator.showsBackgroundLocationIndicator,
          "explicit preference plus actual Always permission requests minimization")
    indicator.updateAuthorization(.whenInUse)
    check(indicator.showsBackgroundLocationIndicator && indicator.minimizationEnabled,
          "revoking Always immediately restores the indicator without clearing the preference")
    indicator.updateAuthorization(.always)
    check(!indicator.showsBackgroundLocationIndicator,
          "a later actual Always grant can apply the retained preference")
    indicator.setMinimizationEnabled(false)
    check(indicator.showsBackgroundLocationIndicator,
          "opting out immediately restores the indicator even while Always is granted")
    indicator.setMinimizationEnabled(true)
    for authorization in [AirRecordLocationIndicatorPolicy.Authorization.denied, .restricted, .unknown, .notDetermined] {
        indicator.updateAuthorization(authorization)
        check(indicator.showsBackgroundLocationIndicator,
              "denied, restricted, unknown, and undecided transitions fail back to a visible indicator request")
    }
}

do {
    typealias Permission = AirRecordBackgroundPermissionPolicy
    func preflight(_ trigger: Permission.Trigger = .enabledByUser,
                   monitoring: Bool = false,
                   authorization: Permission.Authorization = .notDetermined,
                   pending: Bool = false, foreground: Bool = true,
                   liveContainer: Bool = false, purpose: Bool = true) -> Permission.Plan {
        Permission.plan(trigger: trigger, monitoringEnabled: monitoring,
                        authorization: authorization, requestPending: pending,
                        isForeground: foreground, isLiveContainer: liveContainer,
                        hasUsageDescription: purpose)
    }
    let independent = preflight()
    check(independent.action == .requestWhenInUse && !independent.shouldPrepareMonitoring,
          "explicit background-on requests basic permission while the main feature remains OFF; connection prerequisites are not inputs")
    let enabled = preflight(monitoring: true)
    check(enabled.action == .requestWhenInUse && !enabled.shouldPrepareMonitoring && enabled.requiresPermissionDecision,
          "main ON still requests basic permission first and waits rather than preparing through an inactive permission sheet")
    check(preflight(pending: true).action == .waitForDecision,
          "repeating background-on while a request is pending cannot issue a second prompt")
    check(preflight(monitoring: true, pending: true).requiresPermissionDecision,
          "a still-enabled explicit activation waits for an existing permission decision")
    for trigger in [Permission.Trigger.disabledByUser, .passive] {
        check(preflight(trigger, monitoring: true).action == .none,
              "background-off and passive preflight never add a permission request")
    }
    check(preflight(.disabledByUser, monitoring: true).shouldPrepareMonitoring,
          "background-off retains the enabled main feature's finite-runtime fallback")
    check(!preflight(.disabledByUser).shouldPrepareMonitoring,
          "background-off never turns a saved OFF main feature on")
    let permitted = preflight(monitoring: true, authorization: .authorized)
    check(permitted.action == .none && permitted.shouldPrepareMonitoring,
          "already-granted permission follows normal main-enabled preparation without a new prompt")
    check(!preflight(authorization: .authorized).shouldPrepareMonitoring,
          "permission already granted still cannot turn a saved OFF main feature on")
    for authorization in [Permission.Authorization.denied, .restricted, .unknown] {
        let blocked = preflight(monitoring: true, authorization: authorization)
        check(blocked.action == .showSettings && !blocked.shouldPrepareMonitoring && !blocked.requiresPermissionDecision,
              "denied, restricted, and unknown authorization offer Settings without fake prompts or execution")
    }
    check(preflight(foreground: false).action == .requireForeground,
          "a new permission request requires an active foreground user action")
    check(preflight(liveContainer: true).action == .unsupportedEnvironment,
          "LiveContainer cannot issue the independent-app permission request")
    check(preflight(purpose: false).action == .missingUsageDescription,
          "a package missing its privacy explanation cannot request permission")
}

do {
    typealias Wait = AirRecordRecordingWaitPolicy
    let start = ContinuousClock.now
    let dialing = call(connected: false, outgoing: true)
    let active = call(outgoing: true)
    let ended = call(ended: true, outgoing: true)
    check(Wait(calls: [], generation: 7) == nil, "no call must not wait for a future call")
    check(Wait(calls: [ended], generation: 7) == nil, "ended call must not start a wait")
    check(Wait(calls: [active, call(secondID)], generation: 7) == nil, "avoid ambiguous calls")
    let wait = Wait(calls: [call(secondID, ended: true), dialing], generation: 7, startedAt: start)!
    check(wait.callID == firstID, "bind to the only live call")
    check(wait.timeoutSeconds == 60 && wait.deadline == start.advanced(by: .seconds(60)),
          "the recording wait defaults to 60 seconds")

    func observe(_ outcome: Wait.NativeOutcome? = nil, after elapsed: Duration = .zero,
                 calls: [AirRecordCallState] = [call(outgoing: true)], generation: UInt64? = 7,
                 resultGeneration: UInt64 = 7, busy: Bool = false, cancelled: Bool = false,
                 policy: Wait = wait) -> Wait.Result? {
        policy.result(now: start.advanced(by: elapsed), calls: calls, currentGeneration: generation,
                      nativeResult: outcome.map { Wait.NativeResult(outcome: $0, generation: resultGeneration) },
                      nativeWorkInFlight: busy, cancelled: cancelled)
    }
    check(observe(calls: [dialing]) == nil, "dialing is not confirmation")
    check(observe() == nil, "connected alone is not confirmation")
    check(observe(.confirmed, calls: [dialing]) == nil, "require a connected call")
    check(observe(.confirmed, calls: [call(held: true, outgoing: true)]) == nil, "held call")
    check(observe(.confirmed, busy: true) == nil, "wait for the worker to finish")
    check(observe(.confirmed) == .confirmed, "already observed a confirmed start")
    check(observe(.alreadyRecording) == .confirmed, "existing recording")
    for outcome in [Wait.NativeOutcome.submittedUnconfirmed, .failedAfterReservation, .expired] {
        check(observe(outcome) == .unconfirmed, "an unverified tap must not count")
    }
    check(observe(.confirmed, calls: [ended]) == .callEnded, "end before confirmation")
    check(observe(calls: []) == .callEnded, "call disappeared")
    check(observe(.confirmed, calls: [call(secondID)]) == .callChanged, "immediate redial")
    check(observe(calls: [active, call(secondID)]) == .multipleCalls, "second call arrived")
    check(observe(.confirmed, generation: nil) == .stopped, "monitor stopped")
    check(observe(.confirmed, generation: 8) == .superseded, "monitor restarted")
    check(observe(.confirmed, resultGeneration: 6) == .superseded, "stale result")
    check(observe(.confirmed, cancelled: true) == .cancelled, "cancellation wins")
    check(observe(after: .seconds(45), calls: [dialing]) == nil, "keep waiting at the former limit")
    check(observe(after: .seconds(50), calls: [ended]) == .callEnded, "hangup ends the extended wait")
    check(observe(.confirmed, after: .milliseconds(59_999)) == .confirmed, "just before deadline")
    check(observe(after: .seconds(60)) == .timedOut, "return false at deadline")
    check(observe(.confirmed, after: .seconds(61)) == .timedOut, "late result after suspension")

    for (requested, expected) in [(Int.min, 1), (0, 1), (1, 1), (120, 120),
                                  (300, 300), (301, 300), (Int.max, 300)] {
        let custom = Wait(calls: [dialing], generation: 7, timeoutSeconds: requested, startedAt: start)!
        let limit = Duration.seconds(expected)
        check(custom.timeoutSeconds == expected && custom.deadline == start.advanced(by: limit),
              "a \(requested)-second request uses a \(expected)-second deadline")
        check(observe(after: limit - .milliseconds(1), policy: custom) == nil,
              "a pending recording can wait until just before the \(expected)-second deadline")
        check(observe(.confirmed, after: limit, policy: custom) == .timedOut,
              "confirmation exactly at the \(expected)-second deadline is too late")
    }
    let extended = Wait(calls: [dialing], generation: 7, timeoutSeconds: 120, startedAt: start)!
    check(observe(.confirmed, after: .seconds(65), policy: extended) == .confirmed,
          "confirmation after the default limit finishes a longer wait immediately")
    check(observe(after: .seconds(65), calls: [ended], policy: extended) == .callEnded,
          "hangup ends a custom wait immediately")
    check(observe(after: .seconds(65), cancelled: true, policy: extended) == .cancelled,
          "cancellation ends a custom wait immediately")
    let next = Wait(calls: [call(secondID)], generation: 7, startedAt: wait.deadline)!
    check(next.callID == secondID && next.deadline == start.advanced(by: .seconds(120)),
          "the next call gets a fresh wait without restarting monitoring")
}

do {
    typealias Check = AirRecordRecordingCheck
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var run = Check(startedAt: start)
    check(run.result == nil && !run.isConfirmed && run.durationText == nil,
          "starting an intent does not mean recording was confirmed")
    let pendingData = try! JSONEncoder().encode(run)
    let interrupted = Check.restored(from: pendingData)
    check(interrupted?.result == .interrupted && interrupted?.startedAt == start
          && interrupted?.durationText == nil, "no phantom wait or duration after restart")
    run.finish(.confirmed, elapsed: .milliseconds(1350))
    check(run.isConfirmed && abs((run.durationSeconds ?? 0) - 1.35) < 0.0001,
          "confirmation records elapsed seconds including fractions")
    let completedData = try! JSONEncoder().encode(run)
    check(Check.restored(from: completedData) == run, "preserve result and timing across relaunch")
    check(Check.restored(from: Data([0])) == nil, "ignore invalid stored data")
    for outcome in [Check.Outcome.unconfirmed, .stopped, .superseded, .timedOut, .cancelled,
                    .callEnded, .callChanged, .multipleCalls, .notReady, .noSingleCall, .interrupted] {
        var failed = Check(startedAt: start)
        failed.finish(outcome, elapsed: .milliseconds(15))
        check(!failed.isConfirmed && failed.result == outcome && failed.durationText == "0.1초 미만",
              "short failures must not show success or a misleading zero duration")
    }
}

do {
    typealias Failure = AirRecordActivationFailurePolicy
    let previous = UUID(), current = UUID(), retry = UUID()
    check(Failure.shouldDisable(request: current, currentRequest: current,
                                isEnabled: true, cancelled: false),
          "a confirmed current preparation failure disables its saved activation")
    check(!Failure.shouldDisable(request: previous, currentRequest: current,
                                 isEnabled: true, cancelled: false),
          "an old preparation failure cannot disable a newer enabled activation")
    check(!Failure.shouldDisable(request: current, currentRequest: current,
                                 isEnabled: true, cancelled: true),
          "cancelling the current preparation retains the saved preference instead of treating it as failure")
    check(!Failure.shouldDisable(request: current, currentRequest: current,
                                 isEnabled: false, cancelled: false),
          "a late result after explicit OFF cannot overwrite the stopped state with an activation error")
    check(!Failure.shouldDisable(request: current, currentRequest: retry,
                                 isEnabled: true, cancelled: false),
          "an automatic failure from before explicit retry cannot disable the new run")
    check(Failure.shouldDisable(request: retry, currentRequest: retry,
                                isEnabled: true, cancelled: false),
          "a new retry owns its own confirmed failure transition")
    check(!Failure.shouldDisable(request: retry, currentRequest: UUID(),
                                 isEnabled: false, cancelled: true),
          "cleanup and cancellation after automatic OFF cannot reapply a finished failure")
}

do {
    typealias Wait = AirRecordCallEndWaitPolicy
    let active = Wait.Call(hasEnded: false)
    let ended = Wait.Call(hasEnded: true)

    check(Wait.defaultTimeout == 3600 && Wait.maximumTimeout == 10800,
          "call-end waits have a one-hour default and three-hour maximum")
    check(Wait.boundedTimeout(0) == 1 && Wait.boundedTimeout(-10) == 1
          && Wait.boundedTimeout(20000) == 10800 && Wait.boundedTimeout(180) == 180,
          "call-end wait timeouts remain positive, finite, and bounded")
    check(Wait.boundedTimeout(.nan) == 3600 && Wait.boundedTimeout(.infinity) == 3600,
          "invalid call-end timeout input falls back to a finite default")

    var betweenSteps = Wait(startedAt: 100, timeout: 3600)
    check(betweenSteps.decision(now: 100, calls: []) == .finished(.noActiveCalls),
          "a call already ended between Shortcuts steps returns true immediately")
    check(betweenSteps.decision(now: 101, calls: [active], cancelled: true) == .finished(.noActiveCalls),
          "a finished call-end policy does not change after a late call or cancellation")
    var endedOnly = Wait(startedAt: 100, timeout: 3600)
    check(endedOnly.decision(now: 100, calls: [ended, ended]) == .finished(.noActiveCalls),
          "stale ended CallKit entries do not keep a call-end wait alive")

    var session = Wait(startedAt: 100, timeout: 3600)
    check(session.decision(now: 100, calls: [active]) == .waiting,
          "an active call blocks completion regardless of connection, direction, or hold state")
    check(session.decision(now: 101, calls: [active, active]) == .waiting,
          "call waiting or multiple active calls keep the call-end request pending")
    check(session.decision(now: 102, calls: [ended, active]) == .waiting,
          "ending one call cannot restore data while a second call remains")
    check(session.decision(now: 103, calls: [active]) == .waiting,
          "a replacement active call blocks completion without relying on stale identifiers")
    check(session.decision(now: 104, calls: [ended]) == .finished(.noActiveCalls),
          "the wait completes only after every observed active call is gone or ended")

    var before = Wait(startedAt: 100, timeout: 180)
    check(before.decision(now: 279.999, calls: []) == .finished(.noActiveCalls),
          "a zero-call observation before the call-end deadline may succeed")
    var boundary = Wait(startedAt: 100, timeout: 180)
    check(boundary.decision(now: 280, calls: []) == .finished(.timedOut),
          "zero calls exactly at the call-end deadline cannot turn a timeout into success")
    check(boundary.decision(now: 281, calls: []) == .finished(.timedOut),
          "a late delegate event leaves a timed-out call-end request terminal")
    var suspended = Wait(startedAt: 100, timeout: 180)
    check(suspended.decision(now: 300, calls: [active]) == .finished(.timedOut),
          "suspension and delayed timers cannot extend the original call-end deadline")

    var cancelled = Wait(startedAt: 100, timeout: 3600)
    check(cancelled.decision(now: 101, calls: [], cancelled: true) == .finished(.cancelled),
          "call-end cancellation takes precedence over an empty simultaneous snapshot")
    var independent = Wait(startedAt: 101, timeout: 3600)
    check(independent.decision(now: 102, calls: []) == .finished(.noActiveCalls),
          "cancelling one call-end wait does not alter another request")
    check(cancelled.decision(now: 103, calls: []) == .finished(.cancelled),
          "a late callback cannot revive the cancelled call-end wait")

    var clock = Wait(startedAt: 100, timeout: 3600)
    _ = clock.decision(now: 105, calls: [active])
    check(clock.decision(now: 104, calls: []) == .finished(.invalidClock),
          "backwards monotonic time cannot produce a false call-end success")
    var invalid = Wait(startedAt: .nan, timeout: 3600)
    check(invalid.decision(now: 100, calls: []) == .finished(.invalidClock),
          "an invalid initial clock cannot complete a call-end wait")
    var negative = Wait(startedAt: -1, timeout: 3600)
    check(negative.decision(now: 100, calls: []) == .finished(.invalidClock),
          "an invalid negative starting clock cannot complete a call-end wait")
    for result in [Wait.Result.cancelled, .timedOut, .invalidClock] {
        check(!result.allCallsEnded, "only verified absence of active calls maps to true")
    }
    check(Wait.Result.noActiveCalls.allCallsEnded, "no active calls maps to true")
}

testAirRecordNoteCallTracker()
testAirRecordNoteFolder()
print("AirRecordPolicy: call safety, lease recovery, bounded IPC, permissions, waits, call-end waits, activation failures and note folders passed")
