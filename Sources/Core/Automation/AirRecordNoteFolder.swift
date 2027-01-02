// AirRec. SPDX-License-Identifier: Apache-2.0
import Foundation

/// Only the format is saved. Names and note contents are per-use inputs.
struct AirRecordNoteFolder: Codable, Equatable, Sendable {
    enum Token: String, CaseIterable, Sendable {
        case date = "<날짜>", time = "<시간>", caller = "<통화인>"
        case duration = "<통화시간>", direction = "<방향>", yearMonth = "<연월>"
    }

    enum DateStyle: String, Codable, CaseIterable, Sendable {
        case standard = "yyyy-MM-dd", dots = "yyyy.MM.dd", compact = "yyyyMMdd", korean = "yyyy년 M월 d일"
    }

    enum TimeStyle: String, Codable, CaseIterable, Sendable {
        case seconds = "HH:mm:ss", minutes = "HH:mm", korean = "a h시 mm분"
    }

    enum FolderError: LocalizedError, Equatable {
        case invalidTemplate, invalidName, unknownToken, noToken, missingDate, missingCaller, missingDuration, missingDirection

        var errorDescription: String? {
            switch self {
            case .invalidTemplate: return "폴더 이름 형식은 한 줄로 1~120자까지 입력해 주세요."
            case .invalidName: return "폴더 이름을 확인해 주세요. 줄바꿈 없이 120자 이내로 입력하고 ‘통화 녹음’과 다른 이름을 사용하세요."
            case .unknownToken: return "꺾쇠 안에는 날짜, 시간, 통화인, 통화시간, 방향, 연월 중 하나를 넣어 주세요."
            case .noToken: return "날짜나 통화인 등 항목을 하나 이상 넣어 주세요."
            case .missingDate: return "메모 생성일 또는 통화 날짜를 지정해 주세요."
            case .missingCaller: return "‘미도리님과 통화’ 또는 ‘통화 녹음’ 형식의 메모 이름을 넣거나 통화인을 직접 입력해 주세요."
            case .missingDuration: return "통화 시간을 초 단위로 입력하거나 형식에서 <통화시간>을 빼 주세요."
            case .missingDirection: return "발신·수신을 선택하거나 형식에서 <방향>을 빼 주세요."
            }
        }
    }

    static let storageKey = "AirRec.noteFolder.format.v1"
    static let defaultTemplate = "<날짜> <시간> <통화인>"
    static let shortcutName = "AirRec(메모 정리)"

    enum ShortcutPage: String { case create = "create-shortcut", edit = "open-shortcut", run = "run-shortcut" }

    // Only the public shortcut name goes in the URL. Notes and call data stay out of it.
    static func shortcutURL(_ page: ShortcutPage) -> URL {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = page.rawValue
        if page != .create {
            components.queryItems = [URLQueryItem(name: "name", value: shortcutName)]
        }
        return components.url!
    }

    var template = Self.defaultTemplate
    var dateStyle = DateStyle.standard
    var timeStyle = TimeStyle.seconds

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.validationError == nil else { return Self() }
        return saved
    }

    func save(to defaults: UserDefaults = .standard) throws {
        if let validationError { throw validationError }
        defaults.set(try JSONEncoder().encode(self), forKey: Self.storageKey)
    }

    /// An individual Shortcut can override the format without changing the user's folder settings.
    func forAction(template override: String?) throws -> Self {
        var copy = self
        if let override, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.template = override
            if let error = copy.validationError { throw error }
        }
        return copy
    }

    /// Split the format once, never interpret the resulting name as another token.
    private enum Part { case literal(String), field(Token) }

    private func parts() throws -> [Part] {
        let format = template.trimmingCharacters(in: .whitespaces)
        guard !format.isEmpty, template.count <= 120, !template.contains(where: \.isNewline) else {
            throw FolderError.invalidTemplate
        }
        var result = [Part]()
        var rest = format[...]
        var hasField = false
        while let boundary = rest.firstIndex(where: { $0 == "<" || $0 == ">" }) {
            guard rest[boundary] == "<", let end = rest[boundary...].firstIndex(of: ">"),
                  let token = Token(rawValue: String(rest[boundary...end])) else { throw FolderError.unknownToken }
            if boundary != rest.startIndex { result.append(.literal(String(rest[..<boundary]))) }
            result.append(.field(token))
            hasField = true
            rest = rest[rest.index(after: end)...]
        }
        if !rest.isEmpty { result.append(.literal(String(rest))) }
        guard hasField else { throw FolderError.noToken }
        return result
    }

    var validationError: FolderError? {
        do { _ = try parts(); return nil }
        catch { return (error as? FolderError) ?? .invalidTemplate }
    }

    static func caller(from noteTitle: String?) -> String? {
        // Never use a note body or an already formatted title as a person's name.
        guard let title = clean(noteTitle) else { return nil }
        if title == "통화 녹음" { return "상대방 미상" }
        let suffix = "님과 통화"
        guard title.hasSuffix(suffix) else { return nil }
        return clean(String(title.dropLast(suffix.count)))
    }

    private static func clean(_ input: String?) -> String? {
        guard let text = input?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, !text.contains(where: \.isNewline) else { return nil }
        return text
    }

    static func formattedDate(_ date: Date, pattern: String, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    static func durationText(_ seconds: Int) -> String {
        let components = [(seconds / 3600, "시간"), ((seconds / 60) % 60, "분"), (seconds % 60, "초")]
        return components.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    func render(date: Date?, caller: String? = nil, noteTitle: String? = nil,
                duration: Int? = nil, direction: String? = nil,
                zone: TimeZone = .current) throws -> String {
        let name = try parts().map { part -> String in
            switch part {
            case .literal(let value): return value
            case .field(.date):
                guard let date else { throw FolderError.missingDate }
                return Self.formattedDate(date, pattern: dateStyle.rawValue, zone: zone)
            case .field(.time):
                guard let date else { throw FolderError.missingDate }
                return Self.formattedDate(date, pattern: timeStyle.rawValue, zone: zone)
            case .field(.yearMonth):
                guard let date else { throw FolderError.missingDate }
                return Self.formattedDate(date, pattern: "yyyy-MM", zone: zone)
            case .field(.caller):
                guard let name = Self.clean(caller) ?? Self.caller(from: noteTitle) else { throw FolderError.missingCaller }
                return name
            case .field(.duration):
                guard let duration, duration > 0 else { throw FolderError.missingDuration }
                return Self.durationText(duration)
            case .field(.direction):
                guard let direction = Self.clean(direction), ["발신", "수신"].contains(direction) else {
                    throw FolderError.missingDirection
                }
                return direction
            }
        }.joined()
        let result = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty, result.count <= 120, result != "통화 녹음",
              result.lowercased() != "call recordings",
              result.rangeOfCharacter(from: .controlCharacters) == nil else { throw FolderError.invalidName }
        return result
    }

    /// The selected note's date is authoritative. Optional timing is used only for a matched call.
    func nameForShortcut(noteTitle: String?, createdAt: Date?, caller: String?,
                          duration: Int?, direction: String?, matchedCall: AirRecordNoteCall?) throws -> String {
        try render(date: createdAt, caller: caller, noteTitle: noteTitle,
                   duration: duration ?? matchedCall?.durationSeconds,
                   direction: Self.clean(direction) ?? matchedCall.map { $0.isOutgoing ? "발신" : "수신" })
    }
}
