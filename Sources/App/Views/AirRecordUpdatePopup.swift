// AirRecord, 2026. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import SwiftUI

private enum AirRecordUpdateNotes {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    struct Release: Identifiable {
        let id: String
        let text: String

        init(_ version: String, _ text: String) {
            id = version
            self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // 새 버전을 맨 위에 추가합니다. 설치한 버전의 글이 없거나 비어 있으면 팝업을 띄우지 않습니다.
    static let releases: [Release] = [
        Release("1.5.3", """
        • 통화녹음 완료 후 메모 앱의 내용을 Airrec이 바꿀 수 있도록 테스트 중 입니다.

        AirRec은 개발자 Midori-D의 공식 GitHub 저장소에서만 다운로드해 주세요.
        """),
        Release("1.5.2", """
        • 단축어 앱에서 ‘녹음확인’의 최대 대기 시간을 1~300초로 직접 입력할 수 있습니다. 기본값은 60초입니다.
        • ‘수신종료’의 이름을 ‘통화종료’로 변경했습니다. 기존 동작은 그대로입니다.
        • 홈의 ‘업데이트 내역’에서 이전 버전의 변경 사항도 볼 수 있습니다.

        AirRec은 개발자 Midori-D의 공식 GitHub 저장소에서만 다운로드해 주세요.
        """),
        Release("1.5.1", """
        ㅇㅇㅇ(222.104)님 감사합니다!
        보내주신 피드백을 대거 반영했습니다.

        이번 1.5.1 버전에서는 AirRec(발신) 단축어를 최적화했습니다.

        • ‘녹음확인’의 최대 대기 시간을 60초로 늘렸습니다.
        • 홈에서 최근 녹음확인 결과를 디버깅 할 수 있습니다.
        • 전화를 빠르게 받았을 때 수신 알림이 누락되는 경우를 줄였습니다.
        • 발신 후 셀룰러 데이터가 다시 켜지지 않는 문제를 개선했습니다.
        • ‘발신종료’ 단축어 동작을 삭제했습니다.

        ※ 기존 사용자는 설정에서 AirRec(발신) 단축어를 새로 추가해 주세요.
        """),
        Release("1.5.0", "녹음 시작을 최대 45초 동안 기다리는 ‘녹음확인’ 동작을 추가했습니다."),
        Release("1.4.9", "단축어 동작 이름을 ‘상태확인’으로 변경했습니다."),
        Release("1.4.8", "발신과 수신 모두 감지 알림으로 자동화를 시작하도록 변경했습니다."),
        Release("1.4.7", "전화를 걸 때 발신 감지 알림을 보내는 기능을 추가했습니다."),
        Release("1.4.6", "잠금 상태에서 페어링 파일을 읽는 방식을 개선하고 개발자 디스크 이미지를 파일 앱에 저장하도록 변경했습니다."),
        Release("1.4.5", "통화 화면에서 ‘더 보기’를 먼저 찾도록 변경하고 진단 항목을 정리했습니다."),
        Release("1.4.4", "‘수신종료’ 동작과 착신 통화 화면 설정 안내를 추가했습니다."),
        Release("1.4.3", "통화 버튼을 찾는 과정을 기록하고 진단 전송 시 IP 주소 수집 동의 항목을 추가했습니다."),
        Release("1.4.2", "진단 보내기와 파일 앱에서 실행 기록을 확인하는 기능을 추가했습니다."),
        Release("1.4.1", "화면이 잠긴 상태에서 받은 전화의 녹음 시작을 시험할 수 있도록 변경했습니다."),
        Release("1.4.0", "수신 알림을 활용하는 자동화 설정과 홈의 수신 상태 표시를 정리했습니다."),
        Release("1.3.13", "단축어 자동화에 사용할 전화 수신 알림을 추가했습니다."),
        Release("1.3.12", "설정에 발신·수신 단축어 구성 예시를 추가했습니다."),
        Release("1.3.11", "파일 선택 화면에서 페어링 파일의 사본을 가져오도록 변경했습니다."),
        Release("1.3.10", "앱 종료 알림과 단축어 설정 화면을 개선했습니다."),
        Release("1.3.9", "단축어 권한 안내, 수신 자동화 상태 표시와 실행 기록 초기화 기능을 추가했습니다."),
        Release("1.3.8", "초기 설정과 백그라운드 실행 안내를 다듬었습니다."),
        Release("1.3.7", "설정에서 AirRec(수신) 단축어를 추가할 수 있도록 연결했습니다."),
        Release("1.3.6", "발신 통화 연결 후 녹음을 시작하기까지의 대기 시간을 설정할 수 있게 했습니다."),
        Release("1.3.5", "발신 통화가 연결되면 3초 뒤에 ‘더 보기’를 열도록 변경했습니다."),
        Release("1.3.4", "수신 대기 동작을 추가하고 위치 권한 표시를 정리했습니다."),
        Release("1.3.3", "위치 권한과 정확한 위치 설정을 각각 확인할 수 있도록 변경했습니다."),
        Release("1.3.2", "통화 감시가 준비되지 않으면 상태 확인 시 바로 알림을 요청하도록 변경했습니다."),
        Release("1.3.1", "통화 감시 상태를 확인하는 단축어 동작을 추가했습니다."),
        Release("1.3.0", "앱 종료 알림 테스트와 설정 화면을 개선했습니다."),
        Release("1.2.9", "백그라운드 대기가 중단되면 알림을 받는 옵션을 추가했습니다."),
        Release("1.2.8", "홈의 앱 이름과 버전 배치를 정리하고 발신 대기 시간 설정을 확장했습니다."),
        Release("1.2.7", "초기 설정 안내와 실행 기록을 더 읽기 쉽게 정리했습니다."),
        Release("1.2.6", "앱 이름을 AirRecord에서 AirRec으로 바꾸고 초기 설정을 간소화했습니다."),
        Release("1.2.5", "발신 단축어 동작 이름을 정리하고 홈에 개발 예정 기능을 표시했습니다."),
        Release("1.2.4", "개발자 디스크 이미지 연결 안내를 한국어로 변경했습니다."),
        Release("1.2.3", "통화가 끝날 때까지 기다리는 단축어 동작을 추가했습니다."),
        Release("1.2.2", "발신을 기다리는 단축어 동작과 홈의 자동화 상태 표시를 추가했습니다."),
        Release("1.2.1", "백그라운드 실행을 켤 때 위치 권한을 요청하는 과정을 개선했습니다."),
        Release("1.2.0", "문의 탭과 백그라운드 위치 표시를 줄이는 옵션을 추가했습니다."),
        Release("1.1.9", "앱 소스와 이전 버전의 테스트 자료를 정리했습니다."),
        Release("1.1.8", "Liquid Glass 디자인과 하단 탭을 적용했습니다."),
        Release("1.1.7", "위치 권한을 활용하는 백그라운드 대기 옵션을 추가했습니다."),
        Release("1.1.6", "Helper의 응답이 늦어지면 연결 상태를 다시 확인하도록 변경했습니다."),
        Release("1.1.5", "Helper를 이용한 백그라운드 실행을 시험했습니다."),
        Release("1.1.4", "‘더 보기’ 메뉴가 열린 뒤 ‘통화 녹음’ 버튼을 누르는 시점을 조정했습니다."),
        Release("1.1.3", "앱 이름을 CallTap에서 AirRecord로 변경했습니다.")
    ].filter { !$0.text.isEmpty }

    static let text = releases.first { $0.id == version }?.text ?? ""
}

private struct AirRecordOfficialProjectLink: View {
    var body: some View {
        Link(destination: URL(string: "https://github.com/Midori-D/AirRec")!) {
            Label("AirRec 공식 GitHub 열기", systemImage: "arrow.up.right.square")
                .font(.subheadline.weight(.semibold))
        }
    }
}

struct AirRecordUpdateHistoryView: View {
    let accent: Color

    var body: some View {
        AirRecordPage(accent: accent) {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(AirRecordUpdateNotes.releases) { release in
                    let isCurrent = release.id == AirRecordUpdateNotes.version
                    AirRecordCard {
                        HStack {
                            Text(verbatim: "v\(release.id)")
                                .font(.headline).foregroundStyle(accent)
                                .accessibilityAddTraits(.isHeader)
                            if isCurrent {
                                Text("현재 버전")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(accent.opacity(0.15), in: Capsule())
                            }
                        }
                        Text(verbatim: release.text)
                            .font(.subheadline).lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                        if isCurrent { AirRecordOfficialProjectLink() }
                    }
                }
            }
        }
        .navigationTitle("업데이트 내역")
        .navigationBarTitleDisplayMode(.inline)
    }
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
            AirRecordOfficialProjectLink()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
