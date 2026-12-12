// AirRecord, 2026. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import AppIntents
import Foundation

/// Bridges the system's synchronous cancellation callback to this invocation's
/// observer task, including cancellation before that task is installed.
private final class AirRecordIntentTask: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Bool, Never>?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func install(_ task: Task<Bool, Never>) {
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

/// Observes completion; never hangs up or changes cellular data itself.
struct WaitForAirRecordCallEndIntent: LongRunningIntent, CancellableIntent {
    static var title: LocalizedStringResource = "발신종료"
    static var description: IntentDescription = "발신 자동화에서 사용합니다. 진행 중인 모든 활성 통화가 끝날 때까지 기다립니다. 이미 통화가 없으면 즉시 참, 시간 초과·중단이면 거짓을 반환합니다. 기본 60분, 최대 180분이며 대기 중 시스템 진행 표시가 나타납니다. 다음에 셀룰러 데이터 켜기를 연결하세요. 통화를 직접 끊지는 않습니다."
    static var supportedModes: IntentModes { [.background] }
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }

    @Parameter(title: "최대 대기 시간(분)", default: 60)
    var waitMinutes: Int

    @MainActor
    func perform() async -> some IntentResult & ReturnsValue<Bool> {
        AirRecordShortcutPresence.shared.recordEndActionRun()
        return .result(value: await waitForCallEnd(minutes: waitMinutes, actionTitle: "발신종료"))
    }
}

struct WaitForAirRecordIncomingCallEndIntent: LongRunningIntent, CancellableIntent {
    static var title: LocalizedStringResource = "수신종료"
    static var description: IntentDescription = "수신 자동화에서 사용합니다. 진행 중인 모든 통화가 끝나면 참을 반환하고, 시간 초과 또는 중단 시 거짓을 반환합니다. 통화가 없으면 즉시 참을 반환합니다. 기본 대기 시간은 60분이며 최대 180분까지 설정할 수 있습니다."
    static var supportedModes: IntentModes { [.background] }
    static var allowedExecutionTargets: IntentExecutionTargets { [.main] }

    @Parameter(title: "최대 대기 시간(분)", default: 60)
    var waitMinutes: Int

    @MainActor
    func perform() async -> some IntentResult & ReturnsValue<Bool> {
        AirRecordShortcutPresence.shared.recordIncomingEndActionRun()
        return .result(value: await waitForCallEnd(minutes: waitMinutes, actionTitle: "수신종료"))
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
            let confirmed = try await runBackgroundWait {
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
    func runBackgroundWait(_ wait: @escaping @MainActor @Sendable () async -> Bool) async throws -> Bool {
        let cancellation = AirRecordIntentTask()
        defer { cancellation.clear() }
        do {
            let result = try await performBackgroundTask {
                let pending = Task { @MainActor in
                    guard !Task.isCancelled, !cancellation.isCancelled else { return false }
                    return await wait()
                }
                cancellation.install(pending)
                let value = await withTaskCancellationHandler {
                    await pending.value
                } onCancel: {
                    cancellation.cancel()
                }
                cancellation.clear()
                return value && !cancellation.isCancelled && !Task.isCancelled
            } onCancel: { _ in
                cancellation.cancel()
            }
            return result && !cancellation.isCancelled && !Task.isCancelled
        } catch {
            cancellation.cancel()
            throw error
        }
    }
}

struct CheckAirRecordStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "상태 확인"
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

struct AirRecordShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WaitForAirRecordCallEndIntent(),
            phrases: ["\(.applicationName) 발신종료"],
            shortTitle: "발신종료",
            systemImageName: "phone.down"
        )
        AppShortcut(
            intent: WaitForAirRecordIncomingCallEndIntent(),
            phrases: ["\(.applicationName) 수신종료"],
            shortTitle: "수신종료",
            systemImageName: "phone.down"
        )
        AppShortcut(
            intent: CheckAirRecordStatusIntent(),
            phrases: ["\(.applicationName) 상태 확인"],
            shortTitle: "상태 확인",
            systemImageName: "checkmark.shield"
        )
    }
}
#endif
