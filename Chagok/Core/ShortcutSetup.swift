import Foundation

// Catalog labels are for building instructions only. They are not a list of verified integrations.
enum ShortcutSource: String, CaseIterable, Codable, Identifiable {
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
    var isNamed: Bool { self != .other && self != .sms }
    static let action = "금융 알림 기록"
    static let create = URL(string: "shortcuts://create-shortcut")!
    static let resume = URL(string: "shortcuts://")!
    var shortcutName: String { "차곡 " + rawValue + " 기록" }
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
            자동화에서 받은 알림의 본문을 본문에, 제목을 제목에, 부제를 부제에, 날짜를 시각에 연결해. \
            출처는 ‘\(rawValue)’로 지정해. 실행할 때 입력을 묻거나 앱을 열지 마.
            """
    }
    var mapping: String { self == .sms ? "메시지 → 콘텐츠" : "알림 → 본문" }
    // Never consume a user-entered URL or execute a remote workflow. Only open the import page.
    func importPage(_ configured: [String: String]) -> URL? {
        guard isNamed, let value = configured[rawValue],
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
    enum Outcome: String, Codable { case empty, ignored, recorded, review, duplicate, needsTitle, amount }
    let time: Date
    let outcome: Outcome
    let bodyPresent: Bool
    let titlePresent: Bool
    var lastRecorded: Date?

    static func bucket(_ source: String) -> String {
        let key = Parser.normalize(source)
        return ShortcutSource.allCases.first {
            $0.isNamed && Parser.normalize($0.rawValue) == key
        }?.rawValue ?? "unattributed"
    }

    var title: String {
        switch outcome {
        case .empty: return "동작은 실행됐지만 내용이 없어요"
        case .ignored: return "내용을 받았지만 거래를 찾지 못했어요"
        case .recorded: return "거래 제안이 도착했어요"
        case .review: return "확인이 필요한 제안이 도착했어요"
        case .duplicate: return "겹치는 거래를 찾았어요"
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
                ? "동작을 펼쳐 제목에 ‘알림 → 제목’을 연결하세요. 이번 거래는 거래 제안에서 보완할 수 있어요." : "거래 제안에서 사용처만 채워 주세요."
        case .amount: return "거래 제안에서 실제 원화 금액을 선택하거나 입력하세요."
        case .recorded: return "거래 제안에서 검토하고 확정하면 장부에 반영돼요."
        case .review: return "확인 전까지 합계와 Google 시트에서 제외돼요."
        case .duplicate: return "중복으로 합산하지 않았어요. 실제로 두 번 결제했다면 거래 제안을 살펴보세요."
        }
    }
}

extension Ledger {
    // Diagnostics and the transaction share the same Store.update commit.
    mutating func receive(_ notice: Notice, now: Date = Date()) throws -> String {
        let count = rows.count
        let body = !notice.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let title = !notice.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let bucket = ShortcutReceipt.bucket(notice.source)
        var receipts = prefs.receipts ?? [:]
        let result: ShortcutReceipt.Outcome
        if notice.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result = .empty
        } else {
            _ = try ingest(notice, now: now)
            if rows.count > count, let row = rows.last {
                switch row.review {
                case .ready: result = .recorded
                case .merchant: result = .needsTitle
                case .amount: result = .amount
                case .duplicate: result = .duplicate
                default: result = .review
                }
            } else {
                result = prefs.status == "이미 기록한 거래" ? .duplicate : .ignored
            }
        }
        let receipt = ShortcutReceipt(
            time: now, outcome: result, bodyPresent: body, titlePresent: title,
            lastRecorded: result == .recorded ? now : receipts[bucket]?.lastRecorded)
        receipts[bucket] = receipt
        prefs.receipts = receipts
        return receipt.title
    }
}

struct SetupProgress {
    let source: ShortcutSource
    let attempt: SetupAttempt?
    let prefs: Preferences
    var match: ShortcutReceipt? {
        guard source.isNamed, let r = prefs.receipts?[source.rawValue],
            r.time >= (attempt?.started ?? .distantPast)
        else { return nil }
        return r
    }
    var unidentified: ShortcutReceipt? {
        guard let attempt, let r = prefs.receipts?["unattributed"], r.time >= attempt.started,
            r.time > (match?.time ?? .distantPast)
        else { return nil }
        return r
    }
    var latest: ShortcutReceipt? { unidentified ?? match }
    var hasAttempt: Bool { attempt != nil || match != nil }
    var title: String {
        if let latest { return latest.title }
        if hasAttempt { return "첫 알림을 기다리고 있어요" }
        return "자동 기록 시작하기"
    }
}
