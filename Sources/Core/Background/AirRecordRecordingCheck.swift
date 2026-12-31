// AirRecord, 2026. SPDX-License-Identifier: Apache-2.0
import Foundation

/// A local receipt for the shortcut, independent of the call and the server report.
struct AirRecordRecordingCheck: Codable, Equatable {
    typealias Outcome = AirRecordRecordingWaitPolicy.Result

    let startedAt: Date
    private(set) var result: Outcome?
    private(set) var durationSeconds: TimeInterval?

    init(startedAt: Date) {
        self.startedAt = startedAt
    }

    mutating func finish(_ outcome: Outcome, elapsed: Duration) {
        let parts = elapsed.components
        durationSeconds = max(0, Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
        result = outcome
    }

    // An in-flight intent cannot survive termination of its host process.
    static func restored(from data: Data) -> Self? {
        guard var check = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        if check.result == nil { check.result = .interrupted }
        return check
    }

    var isConfirmed: Bool { result == .confirmed }

    var durationText: String? {
        guard let durationSeconds else { return nil }
        return durationSeconds < 0.1 ? "0.1초 미만" : String(format: "%.1f초", durationSeconds)
    }

    var resultText: String {
        switch result {
        case nil: return "확인 중"
        case .confirmed: return "녹음 시작 확인됨"
        case .unconfirmed: return "녹음 시작 미확인"
        case .timedOut: return "시간 초과"
        case .callEnded: return "녹음 확인 전 통화 종료"
        case .callChanged: return "통화 변경"
        case .multipleCalls: return "여러 통화 감지"
        case .noSingleCall: return "진행 중인 통화가 없거나 여러 건입니다."
        case .notReady: return "통화 감시 준비 안 됨"
        case .stopped: return "통화 감시 중지"
        case .superseded: return "통화 감시 재시작"
        case .cancelled: return "대기 취소"
        case .interrupted: return "대기 중단"
        }
    }
}
