import Foundation

// Catalog labels are for building instructions only. They are not a list of verified integrations.
enum ShortcutSource: String, CaseIterable, Codable, Identifiable {
    case multiple = "금융 앱 여러 개"
    case toss = "토스"
    case kakao = "카카오뱅크"
    case kb = "KB스타뱅킹"
    case shinhan = "신한 SOL뱅크"
    case hana = "하나원큐"
    case woori = "우리WON뱅킹"
    case nh = "NH스마트뱅킹"
    case kbank = "케이뱅크"
    case kbpay = "KB Pay"
    case hyundai = "현대카드"
    case samsung = "삼성카드"
    case sol = "신한 SOL페이"
    case kakaopay = "카카오페이"
    case naver = "네이버페이"
    case other = "다른 금융 앱"
    case sms = "거래 문자"

    var id: String { rawValue }
    var isNamed: Bool { self != .other && self != .sms && self != .multiple }
    static let action = "금융 알림 기록"
    static let create = URL(string: "shortcuts://create-shortcut")!
    static let resume = URL(string: "shortcuts://")!
    var shortcutName: String { self == .multiple ? "차곡 금융 알림" : "차곡 " + rawValue + " 기록" }
    var edit: URL { editURL(named: shortcutName) }
    func editURL(named name: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "shortcuts"
        parts.host = "open-shortcut"
        parts.queryItems = [URLQueryItem(name: "name", value: name)]
        return parts.url ?? Self.resume
    }
    var instruction: String? {
        guard isNamed else { return nil }
        return """
            ‘\(shortcutName)’ 단축어를 만들어 줘. ‘\(rawValue)’ 앱에서 알림을 받을 때만 자동 실행해. \
            동작은 ‘차곡’의 ‘금융 알림 기록’ 하나만 추가해. \
            ‘단축어 입력’ 대신 트리거의 알림 변수에서 본문과 제목을 각각 본문과 제목에 연결해. \
            부제와 날짜가 제공될 때만 부제와 시각에 연결해. 필터와 실행 전 확인은 꺼 줘. \
            출처는 ‘\(rawValue)’로 지정해. 실행할 때 입력을 묻거나 앱을 열지 마.
            """
    }
    var mapping: String { self == .sms ? "메시지 → 콘텐츠" : "알림 → 본문" }
    var fields: [(name: String, value: String)] {
        if self == .multiple {
            return [
                ("본문", mapping), ("제목", "알림 → 제목"), ("출처", "앱 이름 변수가 없으면 빈칸"),
                ("부제", "알림 → 부제 (선택)"), ("시각", "알림 → 날짜 (선택)"),
            ]
        }
        if self == .sms { return [("본문", mapping), ("출처", rawValue)] }
        return [
            ("본문", mapping), ("제목", "알림 → 제목"), ("출처", isNamed ? rawValue : "금융 앱 이름"),
            ("부제", "알림 → 부제"), ("시각", "알림 → 날짜"),
        ]
    }
    // Never consume a user-entered URL or execute a remote workflow. Only open the import page.
    func importPage(_ configured: [String: String]) -> URL? {
        guard isNamed || self == .multiple, let value = configured[rawValue],
            value.wholeMatch(of: #/https:\/\/www\.icloud\.com\/shortcuts\/[0-9a-fA-F]{32}/#) != nil
        else { return nil }
        return URL(string: value)
    }
}

enum SetupMethod: String, Codable { case description, manual, template }
struct SetupAttempt: Codable, Equatable {
    let method: SetupMethod
    let started: Date
    var createdName: String? = nil
    func editURL(for source: ShortcutSource) -> URL {
        source.editURL(named: createdName ?? "하루 " + source.rawValue + " 기록")
    }
}

// Retain only field presence, a status and timestamps, never the notification text.
struct ShortcutReceipt: Codable, Equatable, Sendable {
    enum Outcome: String, Codable {
        case empty, ignored, recorded, review, duplicate, repeated, needsTitle, amount
    }
    let time: Date
    let outcome: Outcome
    let bodyPresent: Bool
    let titlePresent: Bool
    var lastRecorded: Date?
    var lastDuplicate: Date?
    var lastInput: Date?
    // Optional to read receipts from installations predating the activity summary.
    var activity: [Event]?
    struct Event: Codable, Equatable, Sendable {
        let time: Date
        let outcome: Outcome
        var stored: Bool {
            switch outcome {
            case .recorded, .review, .duplicate, .needsTitle, .amount: true
            case .empty, .ignored, .repeated: false
            }
        }
    }
    func recent(at now: Date) -> [Event] {
        (activity ?? []).filter { $0.time > now - 86400 && $0.time <= now }
    }

    static func bucket(_ source: String) -> String {
        let key = Parser.normalize(source)
        return ShortcutSource.allCases.first {
            $0 != .other && $0 != .multiple && Parser.normalize($0.rawValue) == key
        }?.rawValue ?? "unattributed"
    }

    var title: String {
        switch outcome {
        case .empty: return "동작은 실행됐지만 내용이 없어요"
        case .ignored: return "내용을 받았지만 거래를 찾지 못했어요"
        case .recorded: return "거래 제안이 도착했어요"
        case .review: return "확인이 필요한 제안이 도착했어요"
        case .duplicate: return "같은 거래일 수 있어요"
        case .repeated: return "이미 받은 알림이에요"
        case .needsTitle: return "사용처를 찾지 못했어요"
        case .amount: return "거래 금액을 확인해 주세요"
        }
    }
    func detail(for source: ShortcutSource) -> String {
        let mapping = "‘\(source.mapping)’"
        switch outcome {
        case .empty:
            return "편집기에서 직접 실행하면 내용이 없을 수 있어요. 실제 알림에도 이 상태라면 본문 칸에 \(mapping)을 연결하세요."
        case .ignored:
            if !bodyPresent { return "본문 칸을 눌러 \(mapping)을 선택하세요." }
            if !titlePresent && source != .sms {
                return "금액이나 승인 문구가 제목에 있다면 ‘알림 → 제목’도 추가하세요. 광고와 인증 안내는 기록하지 않아요."
            }
            return "금액과 거래 문구가 있는지 확인하세요. 거절·광고·인증 안내는 기록하지 않아요."
        case .needsTitle:
            return source != .sms && !titlePresent
                ? "동작을 펼쳐 제목에 ‘알림 → 제목’을 연결하세요. 이번에는 거래 제안에서 사용처를 직접 채워 주세요." : "거래 제안에서 사용처만 채워 주세요."
        case .amount: return "거래 제안에서 실제 원화 금액을 선택하거나 입력하세요."
        case .recorded: return "거래 제안을 확인하고 확정하면 내역에 저장돼요."
        case .review: return "확정하기 전까지 합계에 넣지 않아요."
        case .duplicate: return "거래 제안에서 두 건을 비교해 주세요. 확정하기 전까지 합계에 넣지 않아요."
        case .repeated: return "같은 승인 정보가 있어 새 제안을 추가하지 않았어요."
        }
    }
}

// Keep only the redacted preview on the draft. Receipts contain no message text.
struct ShortcutDelivery: Sendable {
    let now: Date
    let bucket: String
    let bodyPresent: Bool
    let titlePresent: Bool
    let empty: Bool
    let row: Entry?
    init(_ notice: Notice, prefs: Preferences, now: Date) {
        self.now = now
        bucket = ShortcutReceipt.bucket(notice.source)
        let whitespace = CharacterSet.whitespacesAndNewlines
        bodyPresent = !notice.body.trimmingCharacters(in: whitespace).isEmpty
        titlePresent = !notice.title.trimmingCharacters(in: whitespace).isEmpty
        empty = notice.text.trimmingCharacters(in: whitespace).isEmpty
        row = empty ? nil : Parser.parse(notice, prefs: prefs, now: now)
    }

    enum Scope: Equatable {
        case settingsOnly, all
        case window(DateInterval)
    }
    func scope(in prefs: Preferences) -> Scope {
        guard let row else { return .settingsOnly }
        // Refunds need historical balances. Learned transfers also inspect unresolved
        // duplicate references, including candidates whose dates the user changed.
        if row.review == .refund || (row.waiting && !prefs.directory.rules.isEmpty) { return .all }
        // Date-only OCR rows can be anywhere in this Seoul day. Cover the 3 minute
        // duplicate window even when a payment crosses midnight.
        let day = Seoul.calendar.dateInterval(of: .day, for: row.date)!
        return .window(DateInterval(start: min(day.start, row.date - 180), end: max(day.end, row.date + 180)))
    }
}

extension Ledger {
    mutating func receive(_ notice: Notice, now: Date = Date()) throws -> String {
        try receive(ShortcutDelivery(notice, prefs: prefs, now: now))
    }

    mutating func stageDelivery(_ delivery: ShortcutDelivery) throws -> (message: String, input: ProposalInput?) {
        let count = rows.count
        let message = try receive(delivery)
        guard rows.count > count, let row = rows.last, row.id == delivery.row?.id else {
            return (message, nil)
        }
        return (message, ProposalInput(row))
    }

    // The receipt and all affected proposals are committed together.
    mutating func receive(_ input: ShortcutDelivery) throws -> String {
        let now = input.now
        let count = rows.count
        var receipts = prefs.receipts ?? [:]
        let previous = receipts[input.bucket]
        let lastInput = prefs.lastInput
        let result: ShortcutReceipt.Outcome
        if input.empty {
            result = .empty
        } else {
            _ = try ingestParsed(input.row, now: now)
            if rows.count > count, let row = rows.last {
                switch row.review {
                case .ready: result = row.selectable ? .recorded : .review
                case .merchant: result = .needsTitle
                case .amount: result = .amount
                case .duplicate: result = .duplicate
                default: result = .review
                }
            } else {
                result = input.row == nil ? .ignored : .repeated
            }
        }
        let event = ShortcutReceipt.Event(time: now, outcome: result)
        // A model-assisted delivery can finish behind a newer, rule-only one.
        prefs.lastInput = max(lastInput ?? now, now)
        let newest = max(previous?.time ?? now, now)
        var activity = previous?.recent(at: newest) ?? []
        activity.append(event)
        var receipt = ShortcutReceipt(
            time: now, outcome: result, bodyPresent: input.bodyPresent, titlePresent: input.titlePresent,
            lastRecorded: event.stored ? now : previous?.lastRecorded,
            lastDuplicate: result == .duplicate || result == .repeated ? now : previous?.lastDuplicate,
            lastInput: input.empty ? previous?.lastInput : now, activity: activity)
        let title = receipt.title
        if var latest = previous, latest.time > now {
            latest.activity = activity.filter { $0.time > newest - 86400 }.sorted { $0.time < $1.time }
            latest.lastRecorded = [latest.lastRecorded, receipt.lastRecorded].compactMap { $0 }.max()
            latest.lastDuplicate = [latest.lastDuplicate, receipt.lastDuplicate].compactMap { $0 }.max()
            latest.lastInput = [latest.lastInput, receipt.lastInput].compactMap { $0 }.max()
            receipt = latest
        }
        receipts[input.bucket] = receipt
        prefs.receipts = receipts
        return title
    }
}

struct SetupProgress {
    let source: ShortcutSource
    let attempt: SetupAttempt?
    let prefs: Preferences
    // Multiple automations may report to the same intent. Show observed deliveries,
    // never infer which apps are configured or which shortcut produced an event.
    private var observed: [(key: String, value: ShortcutReceipt)] {
        guard source == .multiple, let start = attempt?.started else { return [] }
        return (prefs.receipts ?? [:]).filter {
            $0.key != ShortcutSource.sms.rawValue && $0.value.time >= start
        }.sorted { $0.value.time > $1.value.time }
    }
    var latestOrigin: String? {
        guard source == .multiple else { return match == nil ? nil : source.rawValue }
        guard let key = observed.first?.key, key != "unattributed" else { return nil }
        return key
    }
    var match: ShortcutReceipt? {
        if source == .multiple {
            let recent = observed.map { $0.value }
            guard let start = attempt?.started, var summary = recent.first else { return nil }
            summary.lastRecorded = recent.compactMap(\.lastRecorded).filter { $0 >= start }.max()
            summary.lastDuplicate = recent.compactMap(\.lastDuplicate).filter { $0 >= start }.max()
            summary.lastInput = recent.compactMap(\.lastInput).filter { $0 >= start }.max()
            summary.activity = recent.flatMap { $0.activity ?? [] }.filter { $0.time >= start }
            return summary
        }
        guard source != .other, let r = prefs.receipts?[source.rawValue],
            r.time >= (attempt?.started ?? .distantPast)
        else { return nil }
        return r
    }
    var unidentified: ShortcutReceipt? {
        guard source != .multiple, source != .sms, match == nil, let attempt, let r = prefs.receipts?["unattributed"], r.time >= attempt.started
        else { return nil }
        return r
    }
    var latest: ShortcutReceipt? { unidentified ?? match }
    var hasAttempt: Bool { attempt != nil || match != nil }
    var title: String {
        if let latest { return latest.title }
        if hasAttempt { return "첫 알림을 기다리고 있어요" }
        return "알림 연결 시작하기"
    }
}
