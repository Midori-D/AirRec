// AirRecord, 2026. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import SwiftUI

private enum AirRecordUpdateNotes {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    // 아래 따옴표 사이에 이번 버전의 업데이트 내용을 작성하세요.
    // 각 줄은 닫는 따옴표와 같은 위치에서 시작합니다. 비워 두면 팝업이 뜨지 않습니다.
    static let text = """
    ㅇㅇㅇ(222.104)님 감사합니다!
    보내주신 피드백을 대거 반영했습니다.

    이번 1.5.1 버전에서는 AirRec(발신) 단축어를 최적화했습니다.

    • ‘녹음확인’의 최대 대기 시간을 \(AirRecordRecordingWaitPolicy.timeoutSeconds)초로 늘렸습니다.
    • 홈에서 최근 녹음확인 결과를 디버깅 할 수 있습니다.
    • 전화를 빠르게 받았을 때 수신 알림이 누락되는 경우를 줄였습니다.
    • 발신 후 셀룰러 데이터가 다시 켜지지 않는 문제를 개선했습니다.
    • ‘발신종료’ 단축어 동작을 삭제했습니다.

    ※ 기존 사용자는 설정에서 AirRec(발신) 단축어를 새로 추가해 주세요.
    """.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Keep startup alerts above the notice. Background launches never acknowledge it.
struct AirRecordUpdatePopup: ViewModifier {
    let versionLabel: String
    let canPresent: Bool
    @AppStorage("AirRec.updateNotes.acknowledged.\(AirRecordUpdateNotes.version)")
    private var acknowledged = false

    func body(content: Content) -> some View {
        let isPresented = canPresent && !acknowledged
            && !AirRecordUpdateNotes.version.isEmpty && !AirRecordUpdateNotes.text.isEmpty
        content
            .allowsHitTesting(!isPresented)
            .accessibilityHidden(isPresented)
            .overlay {
                if isPresented {
                    ZStack {
                        Color.black.opacity(0.42).ignoresSafeArea()
                            .accessibilityHidden(true)
                        AirRecordCard {
                            ViewThatFits(in: .vertical) {
                                message.fixedSize(horizontal: false, vertical: true)
                                ScrollView { message }
                                    .scrollBounceBehavior(.basedOnSize)
                            }
                            Button {
                                acknowledged = true
                            } label: {
                                Text("확인").fontWeight(.semibold).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                        .frame(maxWidth: 440)
                        .padding(20)
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(.isModal)
                    }
                }
            }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image("AirRecordMark")
                    .resizable().scaledToFit().frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("AirRec 업데이트")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    AirRecordVersionLabel(version: versionLabel).font(.subheadline)
                }
            }
            Divider()
            Text(verbatim: AirRecordUpdateNotes.text)
                .font(.body).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
