// AirRecord, 2026. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import AppIntents
import Foundation

/// Bridges the system's synchronous cancellation callback to this invocation's
/// observer task, including cancellation before that task is installed.
private final class AirRecordIntentTask<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Value, Never>?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func install(_ task: Task<Value, Never>) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pending = task
        lock.unlock()
        pending?.cancel()
    }

    func clear() {
        lock.lock()
        task = nil
        lock.unlock()
    }
}

struct WaitForAirRecordRecordingIntent: LongRunningIntent, CancellableIntent {
    static var title: LocalizedStringResource = "녹음확인"
    static var description: IntentDescription = "현재 통화에서 녹음 시작을 기다립니다. 최대 대기 시간은 기본 60초이며 1~300초로 설정할 수 있습니다. 녹음 시작을 확인하면 즉시 ‘예’를 반환합니다. 확인 전에 통화가 끝나거나 시간이 초과되면 ‘아니요’를 반환합니다. 셀룰러 데이터를 껐다면 결과와 관계없이 다시 켜도록 설정하세요."
    static var supportedModes: IntentModes { [.background] }
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }

    @Parameter(title: "최대 대기 시간(초)", default: 60, controlStyle: .field,
               inclusiveRange: (lowerBound: 1, upperBound: 300))
    var waitSeconds: Int

    @MainActor
    func perform() async -> some IntentResult & ReturnsValue<Bool> {
        let presence = AirRecordShortcutPresence.shared
        let run = presence.beginRecordingCheck()
        let result = await checkRecording()
        let check = presence.finishRecordingCheck(run, result: Task.isCancelled ? .cancelled : result)
        AirRecordMonitor.shared.recordRecordingCheck(check)
        return .result(value: check.isConfirmed)
    }

    @MainActor
    private func checkRecording() async -> AirRecordRecordingWaitPolicy.Result {
        let monitor = AirRecordMonitor.shared
        guard !Task.isCancelled else { return .cancelled }
        guard monitor.isEnabled, monitor.isMonitoringReady else { return .notReady }
        guard let wait = monitor.beginRecordingWait(timeoutSeconds: waitSeconds) else { return .noSingleCall }
        let displayProgress = progress
        displayProgress.totalUnitCount = Int64(wait.timeoutSeconds)
        displayProgress.completedUnitCount = 0
        displayProgress.localizedDescription = "녹음확인"
        displayProgress.localizedAdditionalDescription = "녹음 시작 대기 · 최대 \(wait.timeoutSeconds)초"
        let result: AirRecordRecordingWaitPolicy.Result
        do {
            result = try await runBackgroundWait(cancelled: AirRecordRecordingWaitPolicy.Result.cancelled) {
                await monitor.waitForRecordingFromShortcut(wait) { elapsed in
                    guard displayProgress.completedUnitCount != elapsed else { return }
                    displayProgress.completedUnitCount = elapsed
                    displayProgress.localizedAdditionalDescription = "경과 \(elapsed)초 · 최대 \(wait.timeoutSeconds)초 대기"
                }
            }
        } catch {
            result = error is CancellationError ? .cancelled : .interrupted
        }
        let confirmed = result == .confirmed
        displayProgress.localizedAdditionalDescription = confirmed ? "녹음 시작 확인됨" : "녹음 시작 미확인"
        if confirmed { displayProgress.completedUnitCount = displayProgress.totalUnitCount }
        return result
    }
}

/// Observes completion; never hangs up or changes cellular data itself.
struct WaitForAirRecordIncomingCallEndIntent: LongRunningIntent, CancellableIntent {
    static var title: LocalizedStringResource = "통화종료"
    static var description: IntentDescription = "발신과 수신 모두에서 통화가 끝날 때까지 기다립니다. 직접 전화를 끊지는 않습니다. 진행 중인 통화가 모두 끝나거나 통화가 없으면 ‘예’, 시간 초과 또는 중단 시 ‘아니요’를 반환합니다. 기본 대기 시간은 60분이며 최대 180분까지 설정할 수 있습니다."
    static var supportedModes: IntentModes { [.background] }
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }

    @Parameter(title: "최대 대기 시간(분)", default: 60)
    var waitMinutes: Int

    @MainActor
    func perform() async -> some IntentResult & ReturnsValue<Bool> {
        AirRecordShortcutPresence.shared.recordIncomingEndActionRun()
        return .result(value: await waitForCallEnd(minutes: waitMinutes, actionTitle: "통화종료"))
    }
}

private extension LongRunningIntent where Self: CancellableIntent {
    @MainActor
    func waitForCallEnd(minutes: Int, actionTitle: String) async -> Bool {
        let seconds = AirRecordCallEndWaitPolicy.boundedTimeout(TimeInterval(minutes) * 60)
        let displayProgress = progress
        displayProgress.totalUnitCount = Int64(seconds.rounded(.up))
        displayProgress.completedUnitCount = 0
        displayProgress.localizedDescription = "\(actionTitle) 대기"
        displayProgress.localizedAdditionalDescription = "모든 통화가 끝나면 다음 동작을 실행합니다."
        airRecordLog("\(actionTitle) 단축어 대기 시작")
        do {
            let confirmed = try await runBackgroundWait(cancelled: false) {
                await AirRecordCallEndWaiter.wait(timeout: seconds) { elapsed in
                    displayProgress.completedUnitCount = min(
                        displayProgress.totalUnitCount, Int64(max(0, elapsed).rounded(.down)))
                    displayProgress.localizedAdditionalDescription = "경과 \(Int(elapsed))초 · 최대 \(Int(seconds / 60))분 대기"
                }
            }
            displayProgress.localizedDescription = confirmed ? "\(actionTitle) 확인됨" : "\(actionTitle) 대기 중단됨"
            if confirmed { displayProgress.completedUnitCount = displayProgress.totalUnitCount }
            airRecordLog("\(actionTitle) 단축어 결과: \(confirmed)")
            return confirmed
        } catch {
            displayProgress.localizedDescription = "\(actionTitle) 대기 중단됨"
            airRecordLog("\(actionTitle) 단축어 대기 중단")
            return false
        }
    }

    @MainActor
    func runBackgroundWait<Value: Sendable>(
        cancelled: Value, _ wait: @escaping @MainActor @Sendable () async -> Value
    ) async throws -> Value {
        let cancellation = AirRecordIntentTask<Value>()
        defer { cancellation.clear() }
        do {
            let result = try await performBackgroundTask {
                let pending = Task { @MainActor in
                    guard !Task.isCancelled, !cancellation.isCancelled else { return cancelled }
                    return await wait()
                }
                cancellation.install(pending)
                let value = await withTaskCancellationHandler {
                    await pending.value
                } onCancel: {
                    cancellation.cancel()
                }
                cancellation.clear()
                return cancellation.isCancelled || Task.isCancelled ? cancelled : value
            } onCancel: { _ in
                cancellation.cancel()
            }
            return cancellation.isCancelled || Task.isCancelled ? cancelled : result
        } catch {
            cancellation.cancel()
            throw error
        }
    }
}

struct CheckAirRecordStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "상태확인"
    static var description: IntentDescription = "통화 감시가 준비돼 있으면 ‘예’를 반환합니다. 감시가 멈췄으면 ‘아니요’를 반환하고, iOS 알림이 허용되어 있으면 AirRec을 다시 열라는 알림을 즉시 요청합니다."
    static var supportedModes: IntentModes { [.background] }
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }

    @MainActor
    func perform() async -> some IntentResult & ReturnsValue<Bool> {
        let isReady = AirRecordMonitor.shared.isMonitoringReady
        if !isReady { await AirRecordStandbyAlert.shared.remindToOpenAirRec() }
        return .result(value: isReady)
    }
}

/// Shortcuts passes just the selected note's name and creation date, never the note body.
struct MakeAirRecordNoteFolderIntent: AppIntent {
    static var title: LocalizedStringResource = "메모 폴더 이름 만들기"
    static var description: IntentDescription = "선택한 녹음 메모의 이름과 생성일로 폴더 이름을 만듭니다. 결과를 메모 앱의 ‘폴더 생성’ 또는 ‘폴더 이름 변경’에 연결하세요. ‘이 동작의 형식’을 비워 두면 AirRec에 저장한 형식을 사용합니다. 메모 본문이나 녹음 파일은 필요하지 않습니다."
    static var supportedModes: IntentModes { [.background] }
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }

    @Parameter(title: "메모 이름") var noteTitle: String?
    @Parameter(title: "메모 생성일") var createdAt: Date?
    @Parameter(title: "이 동작의 형식") var formatOverride: String?
    @Parameter(title: "통화인") var caller: String?
    @Parameter(title: "통화 시간(초)") var durationSeconds: Int?
    @Parameter(title: "통화 방향(발신 또는 수신)") var direction: String?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let format = try AirRecordNoteFolder.load().forAction(template: formatOverride)
        let needsDuration = durationSeconds == nil && format.template.contains("<통화시간>")
        let needsDirection = direction == nil && format.template.contains("<방향>")
        var match: AirRecordNoteCall?
        if let createdAt, needsDuration || needsDirection {
            match = AirRecordMonitor.shared.recentNoteCall(matching: createdAt)
        }
        let folder = try format.nameForShortcut(noteTitle: noteTitle, createdAt: createdAt, caller: caller,
                                                duration: durationSeconds, direction: direction, matchedCall: match)
        return .result(value: folder)
    }
}

struct AirRecordShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WaitForAirRecordRecordingIntent(),
            phrases: ["\(.applicationName) 녹음확인"],
            shortTitle: "녹음확인",
            systemImageName: "waveform.circle"
        )
        AppShortcut(
            intent: WaitForAirRecordIncomingCallEndIntent(),
            phrases: ["\(.applicationName) 통화종료"],
            shortTitle: "통화종료",
            systemImageName: "phone.down"
        )
        AppShortcut(
            intent: CheckAirRecordStatusIntent(),
            phrases: ["\(.applicationName) 상태확인"],
            shortTitle: "상태확인",
            systemImageName: "checkmark.shield"
        )
        AppShortcut(
            intent: MakeAirRecordNoteFolderIntent(),
            phrases: ["\(.applicationName) 메모 폴더 이름 만들기"],
            shortTitle: "메모 폴더 이름 만들기",
            systemImageName: "folder.badge.plus"
        )
    }
}
#endif
