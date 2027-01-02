// AirRec. SPDX-License-Identifier: Apache-2.0
#if AIRRECORD_AUTOMATION
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct AirRecordNoteFolderLink: View {
    let accent: Color
    @AppStorage(AirRecordNoteFolder.storageKey) private var saved: Data?

    var body: some View {
        NavigationLink {
            AirRecordNoteFolderView(accent: accent)
        } label: {
            AirRecordCard {
                HStack(spacing: 12) {
                    Image(systemName: "folder.badge.plus").foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("녹음 메모 정리").font(.headline)
                        Text(verbatim: saved.flatMap { try? JSONDecoder().decode(AirRecordNoteFolder.self, from: $0) }?.template
                             ?? AirRecordNoteFolder.defaultTemplate)
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(accent).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }
}

private struct AirRecordNoteFolderView: View {
    typealias Format = AirRecordNoteFolder
    let accent: Color
    @State private var format = Format.load()
    @State private var selection: TextSelection?
    @FocusState private var editingFormat: Bool
    @State private var failedSave = false
    @Environment(\.openURL) private var openURL
    @State private var copiedName = false
    @State private var showGuide = true
    @State private var shortcutError: String?
    private let exampleTitle = "미도리님과 통화"
    private let exampleDate = Calendar(identifier: .gregorian).date(
        from: DateComponents(year: 2026, month: 11, day: 2, hour: 20, minute: 15, second: 30)
    ) ?? Date()

    var body: some View {
        AirRecordPage(accent: accent) {
            editor
            shortcutGuide
            DisclosureGroup("직접 입력해서 폴더 이름 복사") {
                AirRecordNoteFolderComposer(format: format, accent: accent)
                    .disabled(format.validationError != nil || failedSave)
                    .padding(.top, 8)
            }.font(.subheadline.weight(.semibold))
        }
        .navigationTitle("녹음 메모 정리")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: format) { _, updated in
            guard updated.validationError == nil else { return }
            do { try updated.save(); failedSave = false }
            catch { failedSave = true }
        }
    }

    private var editor: some View {
        AirRecordCard {
            AirRecordHeading("폴더 이름 미리보기", systemImage: "textformat", tint: accent)
            preview
            Divider()
            TextField("폴더 이름 형식", text: $format.template, selection: $selection, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($editingFormat)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], spacing: 8) {
                ForEach(Format.Token.allCases, id: \.rawValue) { token in
                    Button { insert(token.rawValue) } label: {
                        Text(verbatim: token.rawValue)
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                }
            }
            Text("항목을 눌러 커서 위치에 넣으세요. 띄어쓰기, 대괄호, 직접 입력한 글자는 그대로 표시됩니다.")
                .font(.footnote).foregroundStyle(.secondary)
            if !format.template.contains("<시간>") {
                Text("같은 이름이 반복될 때는 단축어에서 ‘기존 폴더’를 선택하세요. AirRec은 메모 앱의 폴더 목록을 읽지 않습니다.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if format.template.contains("<방향>") || format.template.contains("<통화시간>") {
                Text("방향과 통화 시간은 녹음을 확인한 최근 통화에 한해 종료 후 10분간 제안합니다. 이전 메모는 단축어의 해당 값을 직접 지정하세요.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            styles
            Divider()
            HStack {
                Menu {
                    Button("날짜 · 시각 · 이름") { replaceTemplate(Format.defaultTemplate) }
                    Button("통화인별") { replaceTemplate("<통화인>") }
                    Button("월별") { replaceTemplate("통화 녹음 <연월>") }
                    Button("월별 · 통화인별") { replaceTemplate("<연월> · <통화인>") }
                    Button("이름 · 날짜") { replaceTemplate("<통화인> · <날짜>") }
                    Button("통화 시간 포함") { replaceTemplate("<날짜> <시간> <통화시간> <통화인>") }
                    Button("발신·수신 구분") { replaceTemplate("[<방향>] <통화인> · <날짜> <시간>") }
                } label: {
                    Label("추천 형식", systemImage: "list.bullet")
                }
                Spacer()
                Button("기본값 복원") {
                    selection = nil
                    format = Format()
                }
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let issue = format.validationError {
            Text(issue.localizedDescription).foregroundStyle(.red)
            Text("기존에 저장한 형식을 유지합니다.").font(.footnote).foregroundStyle(.secondary)
        } else if let example = try? format.render(date: exampleDate, noteTitle: exampleTitle, duration: 300, direction: "발신") {
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: exampleTitle).font(.caption).foregroundStyle(.secondary)
                Label {
                    Text(verbatim: example)
                } icon: {
                    Image(systemName: "folder.fill").foregroundStyle(accent)
                }
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if failedSave {
                    Text("형식을 저장하지 못했습니다.").font(.footnote).foregroundStyle(.red)
                } else {
                    Text("예시 데이터 · 폴더 이름 형식은 자동으로 저장됩니다.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var styles: some View {
        if format.template.contains("<날짜>") {
            Picker("날짜 표시", selection: $format.dateStyle) {
                ForEach(Format.DateStyle.allCases, id: \.self) { style in
                    Text(Format.formattedDate(exampleDate, pattern: style.rawValue)).tag(style)
                }
            }.pickerStyle(.menu)
        }
        if format.template.contains("<시간>") {
            Picker("시간 표시", selection: $format.timeStyle) {
                ForEach(Format.TimeStyle.allCases, id: \.self) { style in
                    Text(Format.formattedDate(exampleDate, pattern: style.rawValue)).tag(style)
                }
            }.pickerStyle(.menu)
        }
    }

    private func replaceTemplate(_ template: String) {
        selection = nil
        format.template = template
    }

    private func insert(_ token: String) {
        var text = format.template
        let end = text.endIndex
        var range = end..<end
        if let selection, case .selection(let selected) = selection.indices,
           selected.upperBound <= end,
           selected.lowerBound == end || text.indices.contains(selected.lowerBound),
           selected.upperBound == end || text.indices.contains(selected.upperBound) {
            range = selected
        }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        text.replaceSubrange(range, with: token)
        format.template = text
        let cursor = text.index(text.startIndex, offsetBy: min(text.count, offset + token.count))
        selection = TextSelection(insertionPoint: cursor)
        editingFormat = true
    }

    private var shortcutGuide: some View {
        AirRecordCard {
            AirRecordHeading("메모 정리 단축어", systemImage: "square.stack.3d.up", tint: accent)
            Text("AirRec이 폴더 이름을 만들고, 단축어가 선택한 녹음 메모를 옮깁니다. 제목과 본문은 편집하지 않습니다.")
                .font(.subheadline).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text(verbatim: Format.shortcutName).font(.headline)
                Spacer()
                Button {
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: Format.shortcutName]],
                                                 options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
                    copiedName = true
                } label: {
                    Label(copiedName ? "복사됨" : "이름 복사", systemImage: copiedName ? "checkmark" : "doc.on.doc")
                        .font(.footnote.weight(.semibold))
                }
            }
            Button {
                openShortcut(.run)
            } label: {
                Label("메모 정리 실행", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .disabled(format.validationError != nil || failedSave)
            .buttonStyle(.borderedProminent).controlSize(.large)
            Text("처음 한 번은 아래 순서로 단축어를 만들어 위 이름으로 저장하세요. 실행 버튼은 저장한 단축어를 엽니다.")
                .font(.footnote).foregroundStyle(.secondary)
            if let shortcutError {
                Text(shortcutError).font(.footnote).foregroundStyle(.red)
            }
            DisclosureGroup("단축어 연결 방법", isExpanded: $showGuide) {
                VStack(alignment: .leading, spacing: 14) {
                    AirRecordInfoRow("1. 메모 찾기 → 목록에서 선택",
                        value: "메모 앱의 ‘메모 찾기’에서 폴더를 ‘통화 녹음’으로 지정하세요. ‘목록에서 선택’의 복수 선택을 끄고 메모 한 개를 고릅니다. 이후 이 결과를 ‘원본 메모’ 변수에 저장하세요.")
                    AirRecordInfoRow("2. 메뉴에서 선택",
                        value: "‘새 폴더’와 ‘기존 폴더’ 두 항목을 만드세요. 같은 사람이나 같은 달의 폴더가 이미 있으면 ‘기존 폴더’를 선택합니다.")
                    Divider()
                    Label("새 폴더", systemImage: "folder.badge.plus").foregroundStyle(accent)
                    AirRecordInfoRow("3. AirRec → 메모 폴더 이름 만들기",
                        value: "‘메모 이름’에는 원본 메모의 ‘이름’, ‘메모 생성일’에는 같은 메모의 ‘생성일’을 연결하세요. ‘이 동작의 형식’을 비워 두면 위 형식을 사용합니다. 결과를 ‘새 이름’ 변수에 저장하세요.")
                    AirRecordInfoRow("4. 메모 → 폴더 생성",
                        value: "원본 메모와 같은 개인 계정에 임시 이름으로 폴더를 만드세요. 파일 앱 대신 노란색 메모 아이콘을 선택하세요.")
                    AirRecordInfoRow("5. 메모 → 폴더 이름 변경",
                        value: "대상은 방금 ‘폴더 생성’이 반환한 폴더, 새 이름은 3단계의 ‘새 이름’입니다. ‘통화 녹음’ 폴더는 선택하지 마세요.")
                    AirRecordInfoRow("6. 메모 → 폴더로 메모 이동",
                        value: "메모는 1단계의 ‘원본 메모’, 목적지는 5단계에서 이름을 바꾼 폴더를 지정하세요. 목적지에는 이름 텍스트가 아닌 폴더 변수를 넣으세요.")
                    Text("폴더 생성 시 이름을 지정할 수 있다면 ‘새 이름’을 바로 넣고 5단계를 건너뛰세요. 이때 이동할 목적지는 4단계의 결과입니다.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Divider()
                    Label("기존 폴더", systemImage: "folder").foregroundStyle(accent)
                    AirRecordInfoRow("폴더로 메모 이동",
                        value: "메뉴의 ‘기존 폴더’ 아래에는 이 동작 하나만 추가하세요. ‘원본 메모’를 지정하고 목적지는 ‘매번 묻기’ 또는 원하는 폴더로 설정하세요.")
                    Text("메모를 이동하면 ‘통화 녹음’ 목록에서 빠질 수 있습니다. 처음에는 테스트용 폴더와 일반 메모로 확인하세요.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.top, 12)
            }.font(.subheadline.weight(.semibold))
            Divider()
            HStack {
                Button { openShortcut(.create) } label: {
                    Label("새로 만들기", systemImage: "plus.circle")
                }
                Spacer()
                Button { openShortcut(.edit) } label: {
                    Label("단축어 편집", systemImage: "square.and.pencil")
                }
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    private func openShortcut(_ page: Format.ShortcutPage) {
        editingFormat = false
        shortcutError = nil
        openURL(Format.shortcutURL(page)) { accepted in
            if !accepted { shortcutError = "단축어 앱을 열지 못했습니다. 직접 앱을 열어 설정을 확인하세요." }
        }
    }
}

/// All per-call inputs are transient. Copying is a deliberate, local-only action.
private struct AirRecordNoteFolderComposer: View {
    let format: AirRecordNoteFolder
    let accent: Color
    @ObservedObject private var monitor = AirRecordMonitor.shared
    @State private var name = ""
    @State private var date = Date()
    @State private var duration = ""
    @State private var direction = ""
    @State private var feedback: String?

    private var result: String? {
        let caller = AirRecordNoteFolder.caller(from: name) ?? name
        return try? format.render(date: date, caller: caller, duration: Int(duration), direction: direction)
    }

    var body: some View {
        AirRecordCard {
            AirRecordHeading("폴더 이름 직접 만들기", systemImage: "square.and.pencil", tint: accent)
            if let call = monitor.recentNoteCall {
                Button {
                    date = call.startedAt
                    duration = String(call.durationSeconds)
                    direction = call.isOutgoing ? "발신" : "수신"
                } label: {
                    let time = AirRecordNoteFolder.formattedDate(call.startedAt, pattern: "HH:mm:ss")
                    let length = AirRecordNoteFolder.durationText(call.durationSeconds)
                    Label("최근 \(call.isOutgoing ? "발신" : "수신") 적용 · \(time) · \(length)", systemImage: "clock")
                }
                .buttonStyle(.bordered)
            }
            if format.template.contains("<통화인>") {
                TextField("통화인 또는 기존 메모 이름", text: $name)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
            }
            dateControls
            if format.template.contains("<통화시간>") {
                TextField("통화 시간(초)", text: $duration)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                if let seconds = Int(duration), seconds > 0 {
                    Text(AirRecordNoteFolder.durationText(seconds)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if format.template.contains("<방향>") {
                Picker("통화 방향", selection: $direction) {
                    Text("방향 선택").tag("")
                    Text("발신").tag("발신")
                    Text("수신").tag("수신")
                }.pickerStyle(.segmented)
            }
            Divider()
            if let result {
                Text(verbatim: result).font(.headline).textSelection(.enabled)
                Button { copy(result) } label: {
                    Label("폴더 이름 복사", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            } else {
                Text("위 항목을 입력하면 복사할 폴더 이름이 표시됩니다.").font(.subheadline).foregroundStyle(.secondary)
            }
            if let feedback { Text(feedback).font(.footnote).foregroundStyle(accent) }
            Text("메모 앱에서 직접 폴더를 만들 때 이름을 붙여 넣으세요. 통화인 입력란은 저장되지 않습니다.")
                .font(.footnote).foregroundStyle(.secondary)
            DisclosureGroup("통화 시간과 방향은 어떻게 채우나요?") {
                Text("녹음 시작을 확인한 단일 통화는 종료 후 10분 동안 연결 시각·통화 시간·방향을 기기 메모리에만 보관합니다. 통화 시간은 연결부터 종료까지로, 녹음 길이와 다를 수 있습니다. 단축어에서는 메모 생성일이 통화 시점과 맞을 때만 활용합니다. 이전 메모는 값을 직접 입력하세요.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
            .font(.subheadline)
        }
        .onChange(of: result) { _, _ in feedback = nil }
    }

    @ViewBuilder
    private var dateControls: some View {
        let showDate = format.template.contains("<날짜>") || format.template.contains("<연월>")
        let showTime = format.template.contains("<시간>")
        if showDate || showTime {
            DatePicker("통화 시점", selection: $date, displayedComponents:
                        showDate && showTime ? [.date, .hourAndMinute] : (showDate ? [.date] : [.hourAndMinute]))
            if showTime && format.timeStyle == .seconds {
                let seconds = Binding<Int>(
                    get: { Calendar.current.component(.second, from: date) },
                    set: { value in
                        let difference = value - Calendar.current.component(.second, from: date)
                        date = date.addingTimeInterval(TimeInterval(difference))
                    }
                )
                Stepper("초 단위 조정 · \(seconds.wrappedValue)초", value: seconds, in: 0...59)
                    .font(.subheadline)
            }
        }
    }

    private func copy(_ value: String) {
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: value]],
                                     options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
        feedback = "폴더 이름을 복사했습니다. 3분 안에 붙여 넣으세요."
    }
}
#endif
