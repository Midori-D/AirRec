// Copyright 2026 AirRecord contributors. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION // AIRRECORD_AUTOMATION 조건이 있을 경우 아래 코드를 빌드에 포함함
import SwiftUI
import Foundation

@MainActor
struct AirRecordShortcutStatusView: View {
    enum Kind {
        case outgoing(Date?)
        case incoming(Date?)
        case recording(AirRecordRecordingCheck?)
        case incomingEnd(Date?)
    }

    let accent: Color
    let kind: Kind

    private var title: String {
        switch kind {
        case .outgoing: return "AirRec 발신 자동화"
        case .incoming: return "AirRec 수신 자동화"
        case .recording: return "AirRec 녹음확인"
        case .incomingEnd: return "AirRec 통화종료 자동화 (선택)"
        }
    }

    private var systemImage: String {
        switch kind {
        case .outgoing: return "phone.arrow.up.right"
        case .incomingEnd: return "phone.down.fill"
        case .incoming: return "phone.arrow.down.left"
        case .recording: return "waveform"
        }
    }

    var body: some View {
        AirRecordCard {
            switch kind {
            case .outgoing(let date):
                eventStatus("발신 알림 전송 요청", at: date, empty: "아직 발신 알림을 요청한 기록이 없습니다.")
            case .incoming(let date):
                eventStatus("수신 알림 전송 요청", at: date, empty: "아직 수신 알림을 요청한 기록이 없습니다.")
            case .recording(let check):
                recordingStatus(check)
            case .incomingEnd(let date):
                eventStatus("단축어 실행", at: date, empty: "통화가 끝날 때까지 기다리는 경우에만 사용하세요.")
            }
        }
    }

    @ViewBuilder
    private func eventStatus(_ event: String, at date: Date?, empty: String) -> some View {
        AirRecordStatusRow(title: title, systemImage: systemImage,
                           isConfirmed: date != nil, accent: accent,
                           accessibilityValue: date == nil ? "\(event) 기록 없음" : "\(event) 기록 확인됨")
        if let date {
            Text("최근 \(event) · \(date.formatted(date: .abbreviated, time: .standard))")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text(empty).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func recordingStatus(_ check: AirRecordRecordingCheck?) -> some View {
        let result = check?.resultText ?? "아직 녹음확인 실행 기록이 없습니다."
        let elapsed = check?.durationText.map { " · 소요 시간 \($0)" } ?? ""
        AirRecordStatusRow(title: title, systemImage: systemImage,
                           isConfirmed: check?.isConfirmed == true, accent: accent,
                           accessibilityValue: result + elapsed)
        VStack(alignment: .leading, spacing: 4) {
            Text(result + elapsed).accessibilityHidden(true)
            if let check {
                let started = check.startedAt.formatted(date: .abbreviated, time: .standard)
                Text("최근 확인 시작 · \(started)")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}
#endif
