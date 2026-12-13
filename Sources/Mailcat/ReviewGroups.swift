import Foundation

enum ReviewGrouping: String, CaseIterable, Identifiable {
    case sender = "Sender"
    case mailingList = "Mailing list"
    case subject = "Subject"

    var id: String { rawValue }

    func key(for message: MailMessage) -> ReviewGroupKey {
        let value: String
        switch self {
        case .sender:
            value = message.senderAddress
        case .mailingList:
            value = message.mailingListID.map { "list:\($0.lowercased())" }
                ?? "sender:\(message.senderAddress)"
        case .subject:
            let subject = Self.cleanSubject(message.subject).lowercased()
            value = subject.isEmpty || subject == "(no subject)"
                ? "no-subject:\(message.senderAddress)" : "subject:\(subject)"
        }
        return ReviewGroupKey(account: message.account, grouping: self, value: value)
    }

    func title(for message: MailMessage) -> String {
        switch self {
        case .sender: return message.senderAddress
        case .mailingList: return message.mailingListID ?? message.senderAddress
        case .subject:
            let subject = Self.cleanSubject(message.subject)
            return subject.isEmpty ? "(No subject) · \(message.senderAddress)" : subject
        }
    }

    func subtitle(for message: MailMessage) -> String {
        switch self {
        case .sender: return message.subject
        case .mailingList:
            return message.mailingListID == nil ? "No mailing list ID · grouped by sender" : message.from
        case .subject: return message.from
        }
    }

    private static func cleanSubject(_ subject: String) -> String {
        var result = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        while let prefix = ["re:", "fw:", "fwd:"].first(where: { result.lowercased().hasPrefix($0) }) {
            result = String(result.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct ReviewGroupKey: Hashable {
    let account: String
    let grouping: ReviewGrouping
    let value: String
}

struct ReviewGroup: Identifiable {
    let id: ReviewGroupKey
    let title: String
    let subtitle: String
    let messages: [MailMessage]

    var messageIDs: Set<String> { Set(messages.map(\.id)) }
    var totalSizeBytes: Int64 { messages.reduce(0) { $0 + Int64($1.sizeEstimate ?? 0) } }
    var hasSizeEstimate: Bool { messages.contains { $0.sizeEstimate != nil } }
}

enum ReviewGroups {
    static func make(_ messages: [MailMessage], by grouping: ReviewGrouping,
                     largestFirst: Bool) -> [ReviewGroup] {
        Dictionary(grouping: messages) { grouping.key(for: $0) }
            .map { entry in
                let key = entry.key
                let items = entry.value
                let ordered = items.sorted { lhs, rhs in
                    if largestFirst, lhs.sizeEstimate != rhs.sizeEstimate {
                        return (lhs.sizeEstimate ?? 0) > (rhs.sizeEstimate ?? 0)
                    }
                    return lhs.date > rhs.date
                }
                let sample = ordered[0]
                return ReviewGroup(id: key, title: grouping.title(for: sample),
                                   subtitle: grouping.subtitle(for: sample), messages: ordered)
            }
            .sorted { lhs, rhs in
                if largestFirst, lhs.totalSizeBytes != rhs.totalSizeBytes {
                    return lhs.totalSizeBytes > rhs.totalSizeBytes
                }
                let left = lhs.title.lowercased()
                let right = rhs.title.lowercased()
                if left != right { return left < right }
                return lhs.id.account < rhs.id.account
            }
    }
}
