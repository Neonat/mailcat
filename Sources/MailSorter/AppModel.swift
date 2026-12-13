import AppKit
import SwiftUI

enum SidebarDestination: Hashable {
    case all
    case account(String)
    case rules
}

@MainActor
final class AppModel: ObservableObject {
    @Published var client: GoogleClient?
    @Published var accounts: [String]
    @Published var messages: [MailMessage] = []
    @Published var preferences: SortPreferences
    @Published var destination: SidebarDestination = .all
    @Published var isWorking = false
    @Published var isScanning = false
    @Published var listedCount = 0
    @Published var scannedCount = 0
    @Published var status = "Sign in with Google to begin."
    @Published var errorMessage: String?
    @Published private(set) var completedMutationCount = 0

    private let store = LocalStore()
    private var api: GmailAPI?
    private var labelsByAccount: [String: [String: String]] = [:]
    private var scanTask: Task<Void, Never>?

    init() {
        client = GoogleClient.bundled() ?? store.loadClient()
        accounts = store.loadAccounts()
        preferences = store.loadPreferences()
        if let client { api = GmailAPI(client: client) }
        status = client == nil ? "Google sign-in is unavailable in this build." :
            (accounts.isEmpty ? "Sign in with Google to begin." : "Ready to scan \(accounts.count) account\(accounts.count == 1 ? "" : "s").")
    }

    var selectedAccounts: [String] {
        switch destination {
        case .all, .rules: accounts
        case .account(let account): [account]
        }
    }

    func connectAccount() {
        guard !isWorking else { return }
        guard let client else {
            errorMessage = "Google sign-in has not been set up for this copy of Mail Sorter."
            return
        }
        isWorking = true
        status = "Waiting for Google sign-in in your browser…"
        errorMessage = nil
        Task {
            defer { isWorking = false }
            do {
                let connected = try await GoogleAuth.connect(client: client)
                guard let refresh = connected.token.refresh_token else {
                    throw MailSorterError.message("Google did not provide a reusable sign-in token. Try connecting again.")
                }
                try TokenStore().saveRefreshToken(refresh, for: connected.email)
                if !accounts.contains(connected.email) {
                    accounts.append(connected.email)
                    accounts.sort()
                    try store.saveAccounts(accounts)
                }
                destination = .account(connected.email)
                status = "Connected \(connected.email). Choose Scan mail to preview the backlog."
            } catch {
                errorMessage = error.localizedDescription
                status = "Account connection failed."
            }
        }
    }

    func removeAccount(_ account: String) {
        guard !isWorking else { return }
        do {
            try TokenStore().remove(account)
            accounts.removeAll { $0 == account }
            try store.saveAccounts(accounts)
            messages.removeAll { $0.account == account }
            labelsByAccount[account] = nil
            if case .account(let selected) = destination, selected == account { destination = .all }
            if let client { api = GmailAPI(client: client) }
            status = "Removed \(account) from this app."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func savePreferences(_ updated: SortPreferences) {
        do {
            var checked = updated
            checked.minimumAgeDays = max(0, min(3_650, checked.minimumAgeDays))
            checked.keepSenders = SortPreferences.entries(from: checked.keepSenders.joined(separator: "\n"))
            checked.reviewSenders = SortPreferences.entries(from: checked.reviewSenders.joined(separator: "\n"))
            try store.savePreferences(checked)
            preferences = checked
            reassess()
            status = "Rules saved. The preview has been updated."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func beginScan() {
        guard !isWorking, api != nil, !selectedAccounts.isEmpty else { return }
        isWorking = true
        isScanning = true
        listedCount = 0
        scannedCount = 0
        errorMessage = nil
        let targets = selectedAccounts
        let previous = messages
        messages.removeAll { targets.contains($0.account) }
        scanTask = Task { await scan(accounts: targets, previous: previous) }
    }

    func cancelScan() {
        guard isScanning else { return }
        scanTask?.cancel()
        status = "Cancelling scan…"
    }

    private func scan(accounts targets: [String], previous: [MailMessage]) async {
        guard let api else { isWorking = false; isScanning = false; return }
        var collected = previous.filter { !targets.contains($0.account) }
        var handled: Set<String> = []
        var failures: [String] = []
        for account in targets {
            if Task.isCancelled { break }
            var accountMessages: [MailMessage] = []
            do {
                status = "Reading labels for \(account)…"
                labelsByAccount[account] = Dictionary(try await api.labels(account: account).map { ($0.name, $0.id) },
                                                      uniquingKeysWith: { first, _ in first })
                var pageToken: String?
                repeat {
                    try Task.checkCancellation()
                    let page = try await api.listMessages(account: account, pageToken: pageToken)
                    let entries = page.messages ?? []
                    listedCount += entries.count
                    status = "Scanning \(account): \(scannedCount.formatted()) of \(listedCount.formatted()) listed"
                    for batch in entries.chunks(of: 8) {
                        try Task.checkCancellation()
                        let results = try await withThrowingTaskGroup(of: MailMessage?.self) { group in
                            for entry in batch {
                                group.addTask {
                                    do {
                                        return try await api.getMessage(account: account, id: entry.id)
                                            .mailMessage(account: account)
                                    } catch let error as GmailHTTPError where error.status == 404 {
                                        return nil
                                    }
                                }
                            }
                            var messages: [MailMessage] = []
                            for try await result in group { if let result { messages.append(result) } }
                            return messages
                        }
                        accountMessages.append(contentsOf: results)
                        scannedCount += batch.count
                        status = "Scanning \(account): \(scannedCount.formatted()) of \(listedCount.formatted()) listed"
                    }
                    pageToken = page.nextPageToken
                } while pageToken != nil
                collected.append(contentsOf: accountMessages)
                handled.insert(account)
            } catch is CancellationError {
                collected.append(contentsOf: accountMessages.isEmpty
                                 ? previous.filter { $0.account == account } : accountMessages)
                handled.insert(account)
                break
            } catch {
                collected.append(contentsOf: previous.filter { $0.account == account })
                handled.insert(account)
                failures.append("\(account): \(error.localizedDescription)")
            }
        }
        if Task.isCancelled {
            for account in targets where !handled.contains(account) {
                collected.append(contentsOf: previous.filter { $0.account == account })
            }
        }
        messages = collected.sorted { $0.date > $1.date }
        reassess()
        isWorking = false
        isScanning = false
        scanTask = nil
        if Task.isCancelled {
            status = "Scan stopped. \(messages.count.formatted()) messages were loaded."
        } else {
            status = "Scanned \(scannedCount.formatted()) messages across \(targets.count) account\(targets.count == 1 ? "" : "s")."
        }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    private func reassess() {
        let sizes = Dictionary(grouping: messages, by: { $0.account + ":" + $0.threadID }).mapValues(\.count)
        for index in messages.indices {
            let account = messages[index].account
            let labels = labelsByAccount[account] ?? [:]
            messages[index].assessment = MailClassifier.assess(
                messages[index], preferences: preferences,
                reviewLabelID: labels[MailLabel.review], keepLabelID: labels[MailLabel.keep],
                conversationSize: sizes[account + ":" + messages[index].threadID, default: 1]
            )
        }
    }

    func stage(_ ids: Set<String>) { beginMutation(kind: .stage, ids: ids) }
    func keep(_ ids: Set<String>) { beginMutation(kind: .keep, ids: ids) }
    func trash(_ ids: Set<String>) { beginMutation(kind: .trash, ids: ids) }

    private enum MutationKind { case stage, keep, trash }

    private func beginMutation(kind: MutationKind, ids: Set<String>) {
        guard !isWorking, let api else { return }
        let selected = messages.filter {
            ids.contains($0.id) && (kind != .stage ||
                $0.assessment.kind == .suggested || $0.assessment.kind == .other)
        }
        guard !selected.isEmpty else { return }
        isWorking = true
        errorMessage = nil
        Task {
            var completed = 0
            var failures: [String] = []
            let conversationSizes = Dictionary(grouping: messages, by: { $0.account + ":" + $0.threadID })
                .mapValues(\.count)
            for (account, items) in Dictionary(grouping: selected, by: \.account) {
                do {
                    switch kind {
                    case .stage:
                        let label = try await api.ensureLabel(account: account, name: MailLabel.review)
                        labelsByAccount[account, default: [:]][MailLabel.review] = label
                        try await api.modify(account: account, ids: items.map(\.gmailID), add: [label], remove: [])
                        for item in items {
                            if let index = messages.firstIndex(where: { $0.id == item.id }) { messages[index].labelIDs.insert(label) }
                        }
                        completed += items.count
                    case .keep:
                        let label = try await api.ensureLabel(account: account, name: MailLabel.keep)
                        labelsByAccount[account, default: [:]][MailLabel.keep] = label
                        let review = labelsByAccount[account]?[MailLabel.review]
                        try await api.modify(account: account, ids: items.map(\.gmailID),
                                             add: [label], remove: review.map { [$0] } ?? [])
                        for item in items {
                            if let index = messages.firstIndex(where: { $0.id == item.id }) {
                                messages[index].labelIDs.insert(label)
                                if let review { messages[index].labelIDs.remove(review) }
                            }
                        }
                        completed += items.count
                    case .trash:
                        guard let review = labelsByAccount[account]?[MailLabel.review] else { continue }
                        for item in items {
                            do {
                                let current = try await api.getMessage(account: account, id: item.gmailID)
                                let labels = Set(current.labelIds ?? [])
                                var latest = item
                                latest.labelIDs = labels
                                let currentAssessment = MailClassifier.assess(
                                    latest, preferences: preferences, reviewLabelID: nil,
                                    keepLabelID: labelsByAccount[account]?[MailLabel.keep],
                                    conversationSize: conversationSizes[account + ":" + item.threadID, default: 1]
                                )
                                guard labels.contains(review) else {
                                    failures.append("\(item.subject): review label was removed")
                                    continue
                                }
                                guard currentAssessment.kind == .suggested || currentAssessment.kind == .other else {
                                    failures.append("\(item.subject): \(currentAssessment.reason); kept out of Trash")
                                    continue
                                }
                                try await api.trash(account: account, id: item.gmailID)
                                messages.removeAll { $0.id == item.id }
                                completed += 1
                                status = "Moved \(completed.formatted()) to Trash…"
                            } catch {
                                failures.append("\(item.subject): \(error.localizedDescription)")
                            }
                        }
                    }
                } catch {
                    failures.append("\(account): \(error.localizedDescription)")
                }
            }
            reassess()
            isWorking = false
            switch kind {
            case .stage:
                status = "Set aside \(completed.formatted()) messages for review. Nothing was deleted."
            case .keep: status = "Marked \(completed.formatted()) messages to keep."
            case .trash: status = "Moved \(completed.formatted()) reviewed messages to Gmail Trash."
            }
            if completed > 0 { completedMutationCount += 1 }
            if !failures.isEmpty { errorMessage = failures.prefix(8).joined(separator: "\n") }
        }
    }
}
