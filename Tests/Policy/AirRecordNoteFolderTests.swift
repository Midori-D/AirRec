// AirRec. SPDX-License-Identifier: Apache-2.0
import Foundation

func testAirRecordNoteFolder() {
    typealias Folder = AirRecordNoteFolder
    let seoul = TimeZone(secondsFromGMT: 9 * 3600)!
    let date = Date(timeIntervalSince1970: 1_793_618_130)
    let source = "미도리님과의 통화"
    var format = Folder()
    check((try? format.render(date: date, noteTitle: source, zone: seoul)) == "2026-11-02 20:15:30 미도리",
          "use note date and remove the known suffix")
    format.template = "<날짜><통화인>"
    check((try? format.render(date: date, noteTitle: source, zone: seoul)) == "2026-11-02미도리", "adjacent fields")
    format.template = "<날짜> <시간> <통화시간> <통화인>"
    check((try? format.render(date: date, noteTitle: source, duration: 300, zone: seoul)) ==
          "2026-11-02 20:15:30 5분 미도리", "duration is independent of the recording wait")
    format.template = "[<방향>] <통화인> · <통화시간>"
    let recent = AirRecordNoteCall(startedAt: date, durationSeconds: 3661, isOutgoing: false)
    let automatic = try? format.nameForShortcut(noteTitle: source, createdAt: date, caller: nil,
                                                 duration: nil, direction: nil, matchedCall: recent)
    check(automatic == "[수신] 미도리 · 1시간 1분 1초", "use matched call only for missing parameters")
    let explicit = try? format.nameForShortcut(noteTitle: source, createdAt: date, caller: "이름 <날짜>",
                                                duration: 36, direction: "발신", matchedCall: recent)
    check(explicit == "[발신] 이름 <날짜> · 36초", "explicit name wins and is never interpreted as a token")
    check((try? format.render(date: date, noteTitle: source)) == nil, "do not fabricate missing metadata")
    check(Folder.caller(from: "  김 미도리님과의 통화  ") == "김 미도리", "preserve spaces within a name")
    check(Folder.caller(from: "미도리님과의 통화\n본문") == nil, "reject the body of a note")
    check(Folder.caller(from: "프로젝트 회의") == nil, "never guess a person from an unrelated note")
    check(Folder.caller(from: "님과의 통화") == nil, "no empty names")
    format.template = "<날짜> · <시간>"
    format.dateStyle = .dots
    format.timeStyle = .minutes
    check((try? format.render(date: date, zone: seoul)) == "2026.11.02 · 20:15", "date and time style")
    check((try? format.render(date: nil)) == nil, "no invented date for an older note")

    check((try? Folder(template: "<통화인>").render(date: nil, caller: "통화 녹음")) == nil,
          "never suggest the source folder")
    check((try? Folder(template: "<통화인>").render(date: nil, caller: "A\tB")) == nil, "reject control characters")
    check((try? Folder(template: "<통화인>").render(date: nil, caller: String(repeating: "가", count: 121))) == nil,
          "an overly long caller cannot silently collapse into a truncated duplicate folder")
    check(Folder.shortcutURL(.create).absoluteString == "shortcuts://create-shortcut", "open blank editor")
    for page in [Folder.ShortcutPage.run, .edit] {
        let url = URLComponents(url: Folder.shortcutURL(page), resolvingAgainstBaseURL: false)!
        check(url.scheme == "shortcuts" && url.host == page.rawValue &&
              url.queryItems == [URLQueryItem(name: "name", value: "AirRec(메모 정리)")],
              "correct shortcut, with no names or call data in links")
    }

    let suite = "AirRec.Test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let valid = format
    do { try format.save(to: defaults) } catch { fatalError("Failed to save note format") }
    check(Folder.load(from: defaults) == valid, "format roundtrip")
    let folder = try? valid.forAction(template: "통화 녹음 <연월>")
    check((try? folder?.render(date: date, zone: seoul)) == "통화 녹음 2026-11", "folder names group by year and month")
    check((try? valid.forAction(template: "<통화인>").render(date: nil, noteTitle: source)) == "미도리",
          "a caller folder does not require a date")
    check((try? valid.forAction(template: " ")) == valid && (try? valid.forAction(template: nil)) == valid,
          "blank overrides use the saved folder format")
    check((try? valid.forAction(template: "<없는항목>")) == nil, "invalid overrides must not generate folder names")
    check(Folder.load(from: defaults) == valid, "an override never replaces the saved folder format")
    for invalid in ["", "고정 제목", "<통화인", "<없는항목>", "<날짜>>", "<시간>\n<날짜>", String(repeating: "<날짜>", count: 31)] {
        format.template = invalid
        check(format.validationError != nil, "reject incomplete or invalid format")
        try? format.save(to: defaults)
        check(Folder.load(from: defaults) == valid, "invalid edit preserves the saved format")
    }
    defaults.set(Data([255]), forKey: Folder.storageKey)
    check(Folder.load(from: defaults) == Folder(), "unreadable format falls back to defaults")
}
