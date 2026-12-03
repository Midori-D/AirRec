// CallTap, 2026. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import Darwin
import Foundation
import IDevice

enum AirRecordAXOutcome {
    case waiting(String)
    case openedMore
    case startSubmitted
    case alreadyRecording
    case recordingConfirmed
}
enum AirRecordAXMilestone: UInt32, Sendable {
    case moreFound = 1000
    case moreAccepted = 1001
    case recordFound = 1002
    case recordAccepted = 1003

    var logMessage: String {
        switch self {
        case .moreFound: return "더 보기 버튼 확인"
        case .moreAccepted: return "더 보기 버튼 입력 수락"
        case .recordFound: return "통화 녹음 버튼 확인"
        case .recordAccepted: return "통화 녹음 버튼 입력 수락"
        }
    }
}

private struct AirRecordAXError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
private final class AirRecordAXCallbacks {
    let permitted: () -> Bool
    let more: () -> Bool
    let start: () -> Bool
    let observe: (AirRecordAXMilestone) -> Void

    init(_ permitted: @escaping () -> Bool, _ more: @escaping () -> Bool,
         _ start: @escaping () -> Bool, observe: @escaping (AirRecordAXMilestone) -> Void) {
        self.permitted = permitted
        self.more = more
        self.start = start
        self.observe = observe
    }
}
enum AirRecordAXClient {
    private static let callback: @convention(c) (UnsafeMutableRawPointer?, UInt32) -> Bool = { context, action in
        guard let context else { return false }
        let callbacks = Unmanaged<AirRecordAXCallbacks>.fromOpaque(context).takeUnretainedValue()
        switch action {
        case 0: return callbacks.permitted()
        case 1: return callbacks.permitted() && callbacks.more()
        case 2: return callbacks.permitted() && callbacks.start()
        default:
            guard let milestone = AirRecordAXMilestone(rawValue: action) else { return false }
            callbacks.observe(milestone)
            return true
        }
    }
    /// Handles remain on the invoking dedicated worker for their entire lifetime.
    static func inspectAndAct(pairingPath: String, mayOpenMore: Bool,
                              shouldContinue: @escaping () -> Bool,
                              reserveMore: @escaping () -> Bool,
                              reserveStart: @escaping () -> Bool,
                              observe: @escaping (AirRecordAXMilestone) -> Void) throws -> AirRecordAXOutcome {
        guard shouldContinue() else { return .waiting("통화 상태 재확인") }
        DDIMounter.primeCryptoProvider()
        let pairingData: Data
        do {
            pairingData = try Data(contentsOf: URL(fileURLWithPath: pairingPath))
        } catch {
            let failure = error as NSError
            airRecordLog("Pairing file read failed: \(failure.domain) \(failure.code)")
            if (error as? CocoaError)?.code == .fileReadNoSuchFile {
                throw AirRecordAXError(message: "페어링 파일 없음 · 설정에서 다시 가져오세요.")
            }
            throw AirRecordAXError(message: "페어링 파일 읽기 불가 · 잠금 해제 후 AirRec을 다시 열어 주세요.")
        }
        var pairing: OpaquePointer?
        defer { if let pairing { rp_pairing_file_free(pairing) } }
        try pairingData.withUnsafeBytes { raw in
            guard !raw.isEmpty, let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                throw AirRecordAXError(message: "페어링 파일이 비어 있습니다. 설정에서 다시 가져오세요.")
            }
            try check("페어링 파일 해석") { rp_pairing_file_from_bytes(base, UInt(raw.count), &pairing) }
        }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(49152).bigEndian
        guard "10.7.0.1".withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw AirRecordAXError(message: "LocalDevVPN 주소를 확인할 수 없습니다.")
        }
        var adapter: OpaquePointer?
        var handshake: OpaquePointer?
        try withUnsafePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { socket in
                try check("기기 개발자 연결") {
                    tunnel_create_rppairing(socket, idevice_socklen_t(MemoryLayout<sockaddr_in>.size),
                                            "AirRecord AX", pairing, nil, nil, &adapter, &handshake)
                }
            }
        }
        defer {
            if let handshake { rsd_handshake_free(handshake) }
            if let adapter { adapter_free(adapter) }
        }
        guard let adapter, let handshake else {
            throw AirRecordAXError(message: "개발자 연결 핸들을 만들지 못했습니다.")
        }
        let callbacks = AirRecordAXCallbacks(shouldContinue, reserveMore, reserveStart, observe: observe)
        var outcome: UInt32 = 0
        try withExtendedLifetime(callbacks) {
            try check("통화 화면 접근성 검사") {
                calltap_ax_inspect(adapter, handshake, mayOpenMore, callback,
                                   Unmanaged.passUnretained(callbacks).toOpaque(), &outcome)
            }
        }
        switch outcome {
        case 0: return .waiting("잠금 해제 및 기본 통화 화면 열기 필요")
        case 1: return .openedMore
        case 2: return .startSubmitted
        case 3: return .alreadyRecording
        case 4: return .recordingConfirmed
        case 10...21, 110...118:
            let afterMore = outcome >= 100
            let reason = afterMore ? outcome - 100 : outcome
            let detail: String
            switch reason {
            case 10: detail = "녹음 버튼 표시 대기"
            case 11: detail = "녹음 버튼 후보가 여러 개 · 입력 보류"
            case 12: detail = "녹음 버튼 전환 대기"
            case 13: detail = "녹음 버튼 활성화 대기"
            case 14: detail = "메뉴 위치 안정화 대기"
            case 15: detail = "녹음 버튼 위치 불일치 · 입력 보류"
            case 16: detail = "녹음 상태 미확인 · 입력 보류"
            case 17: detail = "통화·잠금·준비 시간 재확인"
            case 18: detail = "통화 화면 변경 · 재확인"
            case 19: detail = "기본 통화 화면의 조작 버튼 확인 대기"
            case 20: detail = "더 보기 버튼 표시 대기"
            default: detail = "더 보기 버튼 후보가 여러 개 · 입력 보류"
            }
            return .waiting((afterMore ? "더 보기 · " : "") + detail)
        default: throw AirRecordAXError(message: "알 수 없는 접근성 검사 결과입니다.")
        }
    }

    static func diagnostic(for error: Error) -> String? {
        // This type is created only from fixed local labels or our Rust errors.
        (error as? AirRecordAXError)?.message
    }
    private static func check(_ operation: String,
                              _ call: () -> UnsafeMutablePointer<IdeviceFfiError>?) throws {
        guard let error = call() else { return }
        let code = error.pointee.code
        let raw = error.pointee.message.map { String(cString: $0) } ?? ""
        idevice_error_free(error)
        // Only our fixed protocol labels may reach app status; never remote UI text.
        if let range = raw.range(of: "CallTap AX:") {
            throw AirRecordAXError(message: String(raw[range.lowerBound...].prefix(180)))
        }
        if operation == "페어링 파일 해석" {
            throw AirRecordAXError(message: "페어링 파일 형식 확인 실패 (코드 \(code)) · 설정에서 다시 가져오세요.")
        }
        throw AirRecordAXError(message: "\(operation) 실패 (코드 \(code)). LocalDevVPN·개발자 디스크 확인 필요")
    }
}
#endif
