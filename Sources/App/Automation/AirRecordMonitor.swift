// Copyright 2026 CallTap contributors. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import CallKit
import Darwin
import Foundation
import UIKit

/// Reads SpringBoard's reported lock state. A failed read leaves the state unknown.
private final class AirRecordLockState: @unchecked Sendable {
    private let token: Int32

    init() {
        var value: Int32 = -1
        let result = notify_register_check("com.apple.springboard.lockstate", &value)
        token = result == 0 ? value : -1
    }

    var current: AirRecordDeviceLockState? {
        guard token >= 0 else { return nil }
        var state = UInt64.max
        guard notify_get_state(token, &state) == 0 else { return nil }
        return AirRecordDeviceLockState(rawValue: state)
    }

    deinit {
        if token >= 0 { _ = notify_cancel(token) }
    }
}

/// The worker's synchronous callbacks access only this locked state. CallKit
/// snapshots are updated on the main actor; UIKit is never read on the worker.
private final class AirRecordAutomationGate: @unchecked Sendable {
    struct Inspection {
        let generation: UInt64
        let callID: UUID
        let mayOpenMore: Bool
    }

    private let lock = NSLock()
    private let lockState = AirRecordLockState()
    private var enabled = false
    private var generation: UInt64 = 0
    private var calls: [AirRecordCallState] = []
    private var policy = AirRecordPolicy()
    private var moreReservations: Set<UUID> = []
    private var deadlines: [UUID: TimeInterval] = [:]

    func update(_ calls: [AirRecordCallState]) {
        lock.lock()
        defer { lock.unlock() }
        self.calls = calls
        let active = Set(calls.filter { !$0.hasEnded }.map(\.id))
        moreReservations.formIntersection(active)
        deadlines = deadlines.filter { active.contains($0.key) }
    }

    func start(preservingWindows: Bool = false) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        enabled = true
        if !preservingWindows {
            policy.resume()
            deadlines.removeAll()
        }
        return generation
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        enabled = false
        generation &+= 1
    }

    func decision(outgoingDelaySeconds: Int) -> (AirRecordPolicy.Decision, Inspection?) {
        lock.lock()
        defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        let decision = policy.decision(calls: calls, enabled: enabled, now: now,
                                       outgoingDelaySeconds: outgoingDelaySeconds)
        guard case .inspect(let id) = decision else { return (decision, nil) }
        if deadlines[id] == nil { deadlines[id] = now + 20 }
        return (decision, Inspection(generation: generation, callID: id,
                                     mayOpenMore: !moreReservations.contains(id)))
    }

    private func permitsLocked(_ inspection: Inspection) -> Bool {
        let active = calls.filter { !$0.hasEnded }
        return enabled && generation == inspection.generation
            && active.count == 1 && active[0].id == inspection.callID
            && deadlines[inspection.callID].map { ProcessInfo.processInfo.systemUptime <= $0 } == true
            && active[0].permitsRecording(deviceLockState: lockState.current)
    }

    func permits(_ inspection: Inspection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return permitsLocked(inspection)
    }

    func reserveMore(_ inspection: Inspection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard permitsLocked(inspection), !moreReservations.contains(inspection.callID) else { return false }
        guard let deadline = policy.reserveMenuWindow(for: inspection.callID, calls: calls,
                                                       now: ProcessInfo.processInfo.systemUptime) else { return false }
        deadlines[inspection.callID] = deadline
        // Reservation remains spent even if the subsequent request is ambiguous.
        moreReservations.insert(inspection.callID)
        return true
    }

    func reserveStart(_ inspection: Inspection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard permitsLocked(inspection) else { return false }
        return policy.reserveStart(for: inspection.callID, calls: calls)
    }

    func isCurrent(_ inspection: Inspection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled && generation == inspection.generation
    }

    func startWasReserved(_ inspection: Inspection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return policy.reservedStarts.contains(inspection.callID)
    }

    func markAlreadyRecording(_ inspection: Inspection) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled, generation == inspection.generation else { return }
        policy.markAlreadyRecording(inspection.callID)
    }
}

@MainActor
final class AirRecordMonitor: NSObject, ObservableObject, CXCallObserverDelegate {
    static let shared = AirRecordMonitor()
    @Published private(set) var isEnabled: Bool
    @Published private(set) var outgoingDelaySeconds: Int
    @Published private(set) var isRunning = false
    @Published private(set) var isPreparing = false
    @Published private(set) var activationError: String? = nil
    @Published private(set) var status = "AirRec 비활성화됨"
    @Published private(set) var recentEvents: [String] = []
    @Published private(set) var recentNoteCall: AirRecordNoteCall?

    var isMonitoringReady: Bool {
        isRunning && (!standby.isEnabled || standby.isRunning)
    }

    var diagnosticSummary: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return (["AirRec \(version) · 빌드 \(build)",
                 "기종: \(DeviceInfo.modelIdentifier)",
                 "iOS: \(UIDevice.current.systemVersion)",
                 "페어링 파일: \(PairingFileStore.exists ? "있음" : "없음")",
                 "AirRec 활성화 설정: \(isEnabled ? "켜짐" : "꺼짐")",
                 "감시 상태: \(isRunning ? "실행 중" : "대기/중지")",
                 "활성화 오류: \(activationError ?? "없음")",
                 "백그라운드 AirRec 설정: \(standby.isEnabled ? "켜짐" : "꺼짐")",
                 "백그라운드 상태: \(standby.status)",
                 standby.authorizationText,
                 "위치 표시: \(standby.indicatorStatusText)",
                 "백그라운드 앱 새로 고침: \(standby.backgroundRefreshStatusText)",
                 "저전력 모드: \(standby.lowPowerModeEnabled ? "켜짐" : "꺼짐")",
                 "마지막 실행 점검: \(lastStandbyCheck.map { $0.formatted(date: .omitted, time: .standard) } ?? "없음")"]
                + shortcutDiagnostics + recentEvents).joined(separator: "\n")
    }

    private var shortcutDiagnostics: [String] {
        func timestamp(_ date: Date?) -> String {
            date?.formatted(date: .abbreviated, time: .standard) ?? "기록 없음"
        }
        let check = AirRecordShortcutPresence.shared.lastRecordingCheck
        return [
            "앱 번들 식별자: \(Bundle.main.bundleIdentifier ?? "확인 불가")",
            "최근 발신 알림 전송 요청: \(timestamp(standbyAlert.lastOutgoingNotificationAt))",
            "최근 수신 알림 전송 요청: \(timestamp(standbyAlert.lastIncomingNotificationAt))",
            "최근 녹음확인 실행: \(timestamp(check?.startedAt))",
            "녹음확인 결과: \(check?.resultText ?? "기록 없음")",
            "녹음확인 소요 시간: \(check?.durationText ?? "—")"
        ]
    }

    private let observer = CXCallObserver()
    private let gate = AirRecordAutomationGate()
    private let standby = AirRecordLocationKeepAlive.shared
    private let standbyAlert = AirRecordStandbyAlert.shared
    private var timer: Timer?
    private var standbyTimer: Timer?
    private var lastStandbyCheck: Date?
    private var workerIsRunning = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var preparationID = UUID()
    private var nativeGeneration: UInt64?
    private var recordingResults: [UUID: AirRecordRecordingWaitPolicy.NativeResult] = [:]
    private var noteCallTracker = AirRecordNoteCallTracker()
    private var noteCallExpiry: Task<Void, Never>?
    private var callAlertPolicy = AirRecordCallAlertPolicy()
    private var loggedAXMilestones: [UUID: Set<AirRecordAXMilestone>] = [:]
    private let defaults: UserDefaults
    private static let recentEventsKey = "AirRecord.activity.recentEvents"
    private static let recentEventsLimit = 10
    private static let enabledKey = "CallTap.RawAX.autoStartEnabled"
    private static let outgoingDelayKey = "AirRecord.outgoingDelaySeconds"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        let savedDelay = defaults.object(forKey: Self.outgoingDelayKey) as? Int
        outgoingDelaySeconds = AirRecordPolicy.clampedOutgoingDelaySeconds(
            savedDelay ?? AirRecordPolicy.defaultOutgoingDelaySeconds
        )
        super.init()
        if let savedEvents = defaults.stringArray(forKey: Self.recentEventsKey) {
            recentEvents = Array(savedEvents.suffix(Self.recentEventsLimit))
        } else {
            recentEvents = AppLog.legacyRecentMonitorEvents(limit: Self.recentEventsLimit)
            defaults.set(recentEvents, forKey: Self.recentEventsKey)
        }
        standby.onStopped = { [weak self] message in
            guard let self, self.isRunning || self.isPreparing else { return }
            if self.isPreparing {
                // startIfEnabled returns this failure to its original caller.
                // Keep the token so that caller can check its own cancellation
                // before disabling; delegate callbacks run in a separate task.
                self.setStatus(message)
                return
            }
            self.pause(message: message + " · 활성화 설정 유지")
        }
        standby.onEvent = { [weak self] message in self?.recordEvent(message) }
        if isEnabled { status = "AirRec 연결 확인 후 재개" }
    }

    func setOutgoingDelaySeconds(_ seconds: Int) {
        let delay = AirRecordPolicy.clampedOutgoingDelaySeconds(seconds)
        guard outgoingDelaySeconds != delay else { return }
        outgoingDelaySeconds = delay
        defaults.set(delay, forKey: Self.outgoingDelayKey)
    }

    func start() async {
        activationError = nil
        if isPreparing {
            pause(message: "AirRec 연결 재시도")
        }
        isEnabled = true
        defaults.set(true, forKey: Self.enabledKey)
        await prepare()
    }

    func resumeIfEnabled() async {
        standby.refreshEnvironment()
        guard UIApplication.shared.applicationState == .active else { return }
        preparePairingFileAccess()
        standbyAlert.disarm()
        guard isEnabled else { return }
        noteStandbyProgress()
        await prepare()
    }

    func appDidEnterBackground() {
        guard isRunning, standby.isEnabled, standby.isRunning else { return }
        standbyAlert.arm()
    }

    func setLocationStandbyEnabled(_ enabled: Bool) async {
        if !enabled { standbyAlert.disarm() }
        // Revoke any in-flight input before changing execution support. The
        // call policy retains all recording reservations across this restart.
        pause(message: activationError ?? "백그라운드 AirRec 설정 변경")
        standby.setEnabled(enabled)
        guard !Task.isCancelled else { return }
        let request = preparationID
        // Ask on this explicit toggle before checking the main switch, pairing,
        // or VPN. Permission-only preparation never turns the main switch on.
        let plan = standby.requestBackgroundAuthorizationIfNeeded(monitoringEnabled: isEnabled)
        if plan.requiresPermissionDecision && isEnabled {
            setStatus(standby.status)
            let ready = await standby.waitForBackgroundAuthorizationDecision {
                self.preparationID == request && self.isEnabled && self.standby.isEnabled
            }
            // Off/Stop, another activation, or cancellation supersedes this
            // caller; its late permission result must not start a new engine.
            guard preparationID == request, isEnabled, standby.isEnabled, !Task.isCancelled else { return }
            if ready { await prepare() }
            else { failActivation(request: request, message: standby.status) }
        } else if plan.shouldPrepareMonitoring {
            await prepare()
        } else if isEnabled && enabled {
            failActivation(request: request, message: standby.status)
        }
    }

    /// Capture the call before Shortcuts hands the work to a background task.
    func beginRecordingWait(timeoutSeconds: Int) -> AirRecordRecordingWaitPolicy? {
        guard isEnabled, isMonitoringReady, let nativeGeneration,
              let wait = AirRecordRecordingWaitPolicy(calls: currentCalls(), generation: nativeGeneration,
                                                      timeoutSeconds: timeoutSeconds) else {
            return nil
        }
        recordEvent("녹음확인 · 최대 \(wait.timeoutSeconds)초 대기")
        return wait
    }

    func recordRecordingCheck(_ check: AirRecordRecordingCheck) {
        let duration = check.durationText.map { " · \($0)" } ?? ""
        recordEvent("녹음확인 · \(check.resultText)" + duration)
    }

    /// Each invocation is an independent observer. Completion and cancellation
    /// never restart the monitor or interrupt the next call.
    func waitForRecordingFromShortcut(_ wait: AirRecordRecordingWaitPolicy,
                                      onProgress: (Int64) -> Void) async -> AirRecordRecordingWaitPolicy.Result {
        while true {
            let now = ContinuousClock.now
            let result = wait.result(
                now: now, calls: currentCalls(),
                currentGeneration: isMonitoringReady ? nativeGeneration : nil,
                nativeResult: recordingResults[wait.callID],
                nativeWorkInFlight: workerIsRunning, cancelled: Task.isCancelled)
            if let result { return result }

            onProgress(wait.startedAt.duration(to: now).components.seconds)
            let nextCheck = min(now.advanced(by: .milliseconds(200)), wait.deadline)
            do {
                try await Task.sleep(until: nextCheck, clock: .continuous)
            } catch {
                return .cancelled
            }
        }
    }

    private func prepare(retryTunnelFor: TimeInterval = 8) async {
        guard isEnabled, !isRunning, !isPreparing else { return }
        activationError = nil
        isPreparing = true
        let request = UUID()
        preparationID = request
        defer {
            // A canceled foreground task must release preparation and location
            // support, without allowing an old task to stop a newer request.
            if preparationID == request && isPreparing && Task.isCancelled {
                pause(message: "AirRec 연결 준비 취소 · 활성화 설정 유지")
            }
        }
        setStatus("페어링 파일과 LocalDevVPN 연결 확인")
        guard PairingFileStore.exists else {
            failActivation(request: request, message: "설정 탭에서 AirRec 초기 설정을 완료해 주세요.")
            return
        }
        preparePairingFileAccess()

        let deadline = ProcessInfo.processInfo.systemUptime + max(0, retryTunnelFor)
        var probe: LocalDevVPN.TunnelProbe
        repeat {
            guard preparationID == request, isPreparing, isEnabled, !Task.isCancelled else { return }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            let timeout = retryTunnelFor > 0 ? min(1.5, max(0.1, remaining)) : 1.5
            probe = await LocalDevVPN.probeTunnel(timeout: timeout)
            guard preparationID == request, isPreparing else { return }
            if probe == .reachable || probe == .localNetworkDenied { break }
            if retryTunnelFor <= 0 || ProcessInfo.processInfo.systemUptime >= deadline { break }
            do { try await Task.sleep(nanoseconds: 250_000_000) }
            catch { break }
        } while true
        guard preparationID == request, isPreparing else { return }
        guard isEnabled, !Task.isCancelled else { isPreparing = false; return }
        switch probe {
        case .reachable: break
        case .localNetworkDenied:
            failActivation(request: request, message: "설정에서 AirRec의 로컬 네트워크 접근을 허용하세요.")
            return
        case .unreachable:
            guard standbyAlert.callAlertsEnabled else {
                failActivation(request: request, message: "LocalDevVPN을 연결한 뒤 다시 시작하세요.")
                return
            }
            // The call observer can run while the notification automation prepares the tunnel.
            recordEvent("LocalDevVPN 연결 대기 · 통화 감시 유지")
        }

        if standby.isEnabled {
            setStatus("백그라운드 AirRec 준비 중")
            let ready = await standby.startIfEnabled()
            guard preparationID == request, isPreparing, isEnabled, !Task.isCancelled else { return }
            guard ready, standby.isRunning else {
                failActivation(request: request, message: standby.status)
                return
            }
        }

        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AirRec AX") { [weak self] in
            // UIKit invokes expiration on the main actor. End its assertion
            // synchronously, and never let an old expiration pause a new run.
            guard let self, self.preparationID == request else { return }
            self.endBackgroundLease()
            if self.standby.isEnabled && self.standby.isRunning {
                self.recordEvent("백그라운드 AirRec 대기 유지")
                return
            }
            self.pause(message: "iOS가 감시 일시 중단 · 앱을 열면 재개")
            if UIApplication.shared.applicationState == .active {
                Task { await self.resumeIfEnabled() }
            }
        }
        guard backgroundTask != .invalid || (standby.isEnabled && standby.isRunning) else {
            failActivation(request: request, message: "백그라운드 실행 불가 · 잠시 후 다시 활성화해 주세요.")
            return
        }

        observer.setDelegate(self, queue: .main)
        updateCalls(startingMonitor: true)
        nativeGeneration = gate.start()
        isPreparing = false
        isRunning = true
        activationError = nil
        startStandbyChecks()
        if UIApplication.shared.applicationState == .background { appDidEnterBackground() }
        setStatus(waitingStatus)
        evaluate()
    }

    private func preparePairingFileAccess() {
        guard PairingFileStore.exists else { return }
        do {
            try PairingFileStore.prepareForBackgroundAccess()
        } catch {
            let failure = error as NSError
            airRecordLog("Pairing file protection update failed: \(failure.domain) \(failure.code)")
            recordEvent("페어링 파일 보호 설정 갱신 실패 · 잠금 해제 후 AirRec을 다시 열어 주세요.")
        }
    }

    func stop() {
        standbyAlert.disarm()
        activationError = nil
        isEnabled = false
        defaults.set(false, forKey: Self.enabledKey)
        pause(message: "AirRec 비활성화됨")
    }

    private func failActivation(request: UUID, message: String) {
        guard AirRecordActivationFailurePolicy.shouldDisable(
            request: request, currentRequest: preparationID,
            isEnabled: isEnabled, cancelled: Task.isCancelled) else { return }
        isEnabled = false
        defaults.set(false, forKey: Self.enabledKey)
        activationError = message
        pause(message: message)
    }

    private func pause(message: String) {
        preparationID = UUID()
        resetNoteCall()
        gate.stop() // Invalidates worker callbacks before touching UI/task state.
        nativeGeneration = nil
        isRunning = false
        isPreparing = false
        timer?.invalidate()
        timer = nil
        standbyTimer?.invalidate()
        standbyTimer = nil
        observer.setDelegate(nil, queue: nil)
        endBackgroundLease()
        standby.stop()
        setStatus(message)
        // Never join a blocking network worker on the main actor. Its callbacks
        // now refuse input, and the client's bounded operation closes normally.
    }

    private func endBackgroundLease() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private var waitingStatus: String {
        (standby.isEnabled && standby.isRunning) ? "통화 대기 · 백그라운드 AirRec 사용 중"
            : "통화 대기 · iOS 기본 허용 시간 적용"
    }

    private func startStandbyChecks() {
        standbyTimer?.invalidate()
        standbyTimer = nil
        guard standby.isEnabled, standby.isRunning else { return }
        lastStandbyCheck = Date()
        // Check progress and refresh the optional alert while iOS runs AirRec.
        let check = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.noteStandbyProgress() }
        }
        standbyTimer = check
        RunLoop.main.add(check, forMode: .common)
    }

    private func noteStandbyProgress() {
        guard isRunning, standby.isEnabled else { return }
        let now = Date()
        if let lastStandbyCheck, now.timeIntervalSince(lastStandbyCheck) > 75 {
            recordEvent("감시 점검 공백 \(Int(now.timeIntervalSince(lastStandbyCheck)))초 · 당시 상태 미확인")
        }
        lastStandbyCheck = now
        if !standby.isRunning {
            pause(message: "백그라운드 AirRec 중단 · 활성화 설정 유지")
        } else if UIApplication.shared.applicationState == .background {
            standbyAlert.refresh()
        }
    }

    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        Task { @MainActor [weak self] in self?.evaluate() }
    }

    private func currentCalls() -> [AirRecordCallState] {
        observer.calls.map {
            AirRecordCallState(id: $0.uuid, isOutgoing: $0.isOutgoing, hasConnected: $0.hasConnected,
                             hasEnded: $0.hasEnded, isOnHold: $0.isOnHold)
        }
    }

    func recentNoteCall(matching noteDate: Date) -> AirRecordNoteCall? {
        guard isMonitoringReady else { return nil }
        // A shortcut can run just before the final CallKit callback reaches the main actor.
        updateNoteCall(currentCalls())
        return noteCallTracker.recent(matching: noteDate)
    }

    private func resetNoteCall() {
        noteCallExpiry?.cancel()
        noteCallExpiry = nil
        noteCallTracker = AirRecordNoteCallTracker()
        if recentNoteCall != nil { recentNoteCall = nil }
    }

    private func updateNoteCall(_ calls: [AirRecordCallState]) {
        noteCallTracker.observe(calls)
        let suggestion = noteCallTracker.recent()
        guard suggestion != recentNoteCall else { return }
        noteCallExpiry?.cancel()
        noteCallExpiry = nil
        recentNoteCall = suggestion
        guard suggestion != nil else { return }
        noteCallExpiry = Task { [weak self] in
            do { try await Task.sleep(for: AirRecordNoteCallTracker.lifetime) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.resetNoteCall()
        }
    }

    private func updateCalls(startingMonitor: Bool = false) {
        let calls = currentCalls()
        gate.update(calls)
        if startingMonitor { resetNoteCall() }
        updateNoteCall(calls)
        let active = Set(calls.filter { !$0.hasEnded }.map(\.id))
        recordingResults = recordingResults.filter { active.contains($0.key) }
        loggedAXMilestones = loggedAXMilestones.filter { active.contains($0.key) }
        if startingMonitor {
            callAlertPolicy.beginMonitoring(calls: calls)
            return
        }

        guard isRunning, let generation = nativeGeneration else { return }
        let requests = callAlertPolicy.notifications(calls: calls, enabled: standbyAlert.callAlertsEnabled)
        for call in requests {
            Task { [weak self] in
                guard let self, self.isRunning else { return }
                let submitted = await self.standbyAlert.notifyCall(call.id, isOutgoing: call.isOutgoing) {
                    self.isRunning && self.nativeGeneration == generation &&
                        self.currentCalls().contains { $0.id == call.id && !$0.hasEnded && !$0.isOnHold }
                }
                guard let submitted else { return }
                let direction = call.isOutgoing ? "발신" : "수신"
                let suffix = call.hasConnected ? " · 연결 후 첫 감지" : ""
                self.recordEvent(submitted ? "\(direction) 알림 전송 요청" + suffix : "\(direction) 알림 전송 실패 · 알림 권한 확인")
            }
        }
    }

    private func evaluate() {
        guard isRunning else { return }
        if standby.isEnabled && !standby.isRunning {
            pause(message: standby.status + " · 활성화 설정 유지")
            return
        }
        updateCalls()
        guard !workerIsRunning else { return }
        let (decision, inspection) = gate.decision(outgoingDelaySeconds: outgoingDelaySeconds)
        switch decision {
        case .settling, .inspect: setInspectionPolling(true)
        default: setInspectionPolling(false)
        }
        switch decision {
        case .inspect:
            guard let inspection else { return }
            guard gate.permits(inspection) else {
                setStatus("잠금 해제 및 기본 통화 화면 열기 필요")
                return
            }
            inspect(inspection)
        case .expired(let callID):
            if let nativeGeneration {
                recordingResults[callID] = .init(outcome: .expired, generation: nativeGeneration)
            }
            setStatus("녹음 준비 시간 초과 · 이번 통화 재시도 없음")
        case .multipleCalls:
            setStatus("활성 통화가 여러 건 · 자동 녹음 건너뜀")
        case .held:
            setStatus("보류 중인 통화 · 자동 녹음 대기")
        case .connecting:
            setStatus("통화 연결 대기")
        case .settling:
            setStatus("발신 연결됨 · 녹음 준비")
        case .noCall:
            setStatus(waitingStatus)
        default: break
        }
    }

    private func setInspectionPolling(_ enabled: Bool) {
        guard enabled else {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func inspect(_ inspection: AirRecordAutomationGate.Inspection) {
        workerIsRunning = true
        let gate = self.gate
        let pairingPath = PairingFileStore.storedURL.path
        // At most one worker exists, including across stop/start. A dedicated
        // thread avoids the small Swift concurrency worker stack used by FFI.
        let thread = Thread { [weak self] in
            let result: Result<AirRecordAXOutcome, Error>
            var milestones: [AirRecordAXMilestone] = []
            do {
                result = .success(try AirRecordAXClient.inspectAndAct(
                    pairingPath: pairingPath, mayOpenMore: inspection.mayOpenMore,
                    shouldContinue: { gate.permits(inspection) },
                    reserveMore: { gate.reserveMore(inspection) },
                    reserveStart: { gate.reserveStart(inspection) },
                    observe: { milestone in
                        if !milestones.contains(milestone) { milestones.append(milestone) }
                    }))
            } catch {
                result = .failure(error)
            }
            Task { @MainActor [milestones] in
                self?.didInspect(result, inspection: inspection, milestones: milestones)
            }
        }
        thread.name = "airrecord.ax.inspect"
        thread.stackSize = 4 * 1024 * 1024
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func didInspect(_ result: Result<AirRecordAXOutcome, Error>,
                            inspection: AirRecordAutomationGate.Inspection,
                            milestones: [AirRecordAXMilestone]) {
        workerIsRunning = false
        guard gate.isCurrent(inspection), isRunning else {
            if isRunning { evaluate() }
            return
        }
        for milestone in milestones {
            if loggedAXMilestones[inspection.callID, default: []].insert(milestone).inserted {
                recordEvent(milestone.logMessage)
            }
        }
        switch result {
        case .success(.waiting(let detail)):
            setStatus(detail)
        case .success(.openedMore):
            setStatus("더 보기 열림 · 녹음 버튼 확인")
        case .success(.startSubmitted):
            recordingResults[inspection.callID] = .init(outcome: .submittedUnconfirmed, generation: inspection.generation)
            setStatus("녹음 요청 전달 · 시작 미확인 · 재시도 없음")
        case .success(.alreadyRecording):
            recordingResults[inspection.callID] = .init(outcome: .alreadyRecording, generation: inspection.generation)
            gate.markAlreadyRecording(inspection)
            setStatus("이미 녹음 중 · 자동 시작 건너뜀")
        case .success(.recordingConfirmed):
            recordingResults[inspection.callID] = .init(outcome: .confirmed, generation: inspection.generation)
            noteCallTracker.confirmRecording(for: inspection.callID)
            gate.markAlreadyRecording(inspection)
            AirRecordDiagnosticHistory.recordConfirmation(defaults: defaults)
            setStatus(AirRecordDiagnosticHistory.recordingConfirmation)
        case .failure(let error):
            // Never emit native exception text: it can contain private UI text.
            if gate.startWasReserved(inspection) {
                recordingResults[inspection.callID] = .init(outcome: .failedAfterReservation, generation: inspection.generation)
                setStatus("녹음 요청 결과 미확인 · 재시도 없음")
            } else {
                setStatus("통화 화면 확인 실패 · 재시도 예정")
            }
            if let detail = AirRecordAXClient.diagnostic(for: error) {
                recordEvent("접근성 검사: \(detail)")
            }
        }
    }

    private func setStatus(_ value: String) {
        guard status != value else { return }
        status = value
        recordEvent(value)
    }

    private func recordEvent(_ value: String) {
        let time = Date().formatted(date: .omitted, time: .standard)
        recentEvents.append("[\(time)] \(value)")
        if recentEvents.count > Self.recentEventsLimit {
            recentEvents.removeFirst(recentEvents.count - Self.recentEventsLimit)
        }
        defaults.set(recentEvents, forKey: Self.recentEventsKey)
        airRecordLog("AirRec: \(value)")
    }
}
#endif
