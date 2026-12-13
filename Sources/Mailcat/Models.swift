import Foundation

enum MailLabel {
    static let review = "Mail Sorter/Review"
    static let keep = "Mail Sorter/Keep"
}

struct SortPreferences: Codable, Equatable, Sendable {
    var keepSenders: [String] = []
    var reviewSenders: [String] = []
    var minimumAgeDays = 30

    static func entries(from text: String) -> [String] {
        Array(Set(text.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty })).sorted()
    }
}

enum AssessmentKind: String, CaseIterable, Identifiable, Sendable {
    case suggested = "Suggested"
    case staged = "For review"
    case kept = "Kept"
    case protected = "Protected"
    case other = "Other"

    var id: String { rawValue }
}

enum GmailCategoryFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All categories"
    case promotions = "Promotions"
    case social = "Social"
    case updates = "Updates"

    var id: String { rawValue }

    private var labelID: String? {
        switch self {
        case .all: nil
        case .promotions: "CATEGORY_PROMOTIONS"
        case .social: "CATEGORY_SOCIAL"
        case .updates: "CATEGORY_UPDATES"
        }
    }

    func includes(_ message: MailMessage) -> Bool {
        guard let labelID else { return true }
        return message.labelIDs.contains(labelID)
    }
}

enum ScanPreset: String, CaseIterable, Identifiable, Sendable {
    case all = "All mail"
    case olderPromotions = "Promotions over 1 year old"
    case olderSocial = "Social over 1 year old"
    case olderRead = "Read mail over 1 year old"
    case largeAttachments = "Messages over 10 MB with attachments"

    var id: String { rawValue }

    var query: String {
        let base = "-in:spam -in:trash"
        switch self {
        case .all: return base
        case .olderPromotions: return base + " category:promotions older_than:1y"
        case .olderSocial: return base + " category:social older_than:1y"
        case .olderRead: return base + " is:read older_than:1y"
        case .largeAttachments: return base + " has:attachment larger:10M"
        }
    }
}

struct Assessment: Equatable, Sendable {
    let kind: AssessmentKind
    let reason: String
}

struct MailMessage: Identifiable, Sendable {
    let account: String
    let gmailID: String
    let threadID: String
    let from: String
    let subject: String
    let snippet: String
    let date: Date
    var labelIDs: Set<String>
    let listUnsubscribe: Bool
    var mailingListID: String? = nil
    var sizeEstimate: Int? = nil
    var assessment = Assessment(kind: .other, reason: "No bulk-mail signal")

    var id: String { account + ":" + gmailID }

    var senderAddress: String {
        let value = from.lowercased()
        if let start = value.lastIndex(of: "<"), let end = value[start...].firstIndex(of: ">") {
            return String(value[value.index(after: start)..<end]).trimmingCharacters(in: .whitespaces)
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum MailClassifier {
    private static let sensitiveWords = [
        "receipt", "invoice", "payment", "order", "booking", "reservation", "itinerary",
        "ticket", "security", "password", "verification", "verify", "statement", "bill",
        "tax", "insurance", "appointment", "medical", "refund", "delivery", "shipment"
    ]

    static func assess(
        _ message: MailMessage,
        preferences: SortPreferences,
        reviewLabelID: String?,
        keepLabelID: String?,
        conversationSize: Int,
        now: Date = .now
    ) -> Assessment {
        if let keepLabelID, message.labelIDs.contains(keepLabelID) {
            return Assessment(kind: .kept, reason: "You marked this message to keep")
        }
        if let reviewLabelID, message.labelIDs.contains(reviewLabelID) {
            let original = assess(message, preferences: preferences, reviewLabelID: nil,
                                  keepLabelID: nil, conversationSize: conversationSize, now: now)
            return Assessment(kind: .staged, reason: original.reason)
        }
        if !preferences.keepSenders.isEmpty,
           preferences.keepSenders.contains(where: { matchesSender(message.senderAddress, rule: $0) }) {
            return Assessment(kind: .protected, reason: "Sender matches an always-keep rule")
        }
        if !message.labelIDs.isDisjoint(with: ["STARRED", "IMPORTANT", "SENT", "DRAFT"]) {
            return Assessment(kind: .protected, reason: "Starred, important, sent, or draft mail")
        }
        if conversationSize > 1 {
            return Assessment(kind: .protected, reason: "Part of a conversation")
        }
        let subject = message.subject.lowercased()
        if sensitiveWords.contains(where: { subject.contains($0) }) {
            return Assessment(kind: .protected, reason: "Possible receipt, account, or personal record")
        }
        if preferences.reviewSenders.contains(where: { matchesSender(message.senderAddress, rule: $0) }) {
            return Assessment(kind: .suggested, reason: "Sender matches your review rule")
        }
        let days = max(0, preferences.minimumAgeDays)
        if message.date > now.addingTimeInterval(-Double(days) * 86_400) {
            return Assessment(kind: .other, reason: "Newer than your \(days)-day review threshold")
        }
        if message.labelIDs.contains("CATEGORY_PROMOTIONS") {
            return Assessment(kind: .suggested, reason: "Older promotion")
        }
        if message.labelIDs.contains("CATEGORY_SOCIAL") {
            return Assessment(kind: .suggested, reason: "Older social notification")
        }
        if message.labelIDs.contains("CATEGORY_FORUMS") {
            return Assessment(kind: .suggested, reason: "Older forum mail")
        }
        if message.listUnsubscribe || message.mailingListID != nil {
            return Assessment(kind: .suggested, reason: "Older mailing-list message")
        }
        return Assessment(kind: .other, reason: "No bulk-mail signal")
    }

    private static func matchesSender(_ address: String, rule: String) -> Bool {
        let value = rule.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if value.contains("@") && !value.hasPrefix("@") { return address == value }
        let domain = value.hasPrefix("@") ? String(value.dropFirst()) : value
        guard let at = address.lastIndex(of: "@") else { return false }
        let senderDomain = String(address[address.index(after: at)...])
        return senderDomain == domain || senderDomain.hasSuffix("." + domain)
    }
}
