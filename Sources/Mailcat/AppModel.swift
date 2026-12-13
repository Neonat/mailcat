import AppKit
import SwiftUI

enum SidebarDestination: Hashable {
    case all
    case account(String)
    case rules
}

private enum TrashOutcome: Sendable {
    case moved(String)
    case skipped(String)
}

private func moveReviewedMessageToTrash(
    _ item: MailMessage,
    api: any GmailMessageAccess,
    reviewLabelID: String,
    keepLabelID: String?,
    preferences: SortPreferences
) async -> TrashOutcome {
    do {
        let current = try await api.reviewSafetySnapshot(
            account: item.account, threadID: item.threadID, messageID: item.gmailID
        )
        let labels = current.labelIDs
        guard labels.contains(reviewLabelID) else {
            return .skipped("\(item.subject): review label was removed")
        }
        var latest = item
        latest.labelIDs = labels
        let assessment = MailClassifier.assess(
            latest, preferences: preferences, reviewLabelID: nil,
            keepLabelID: keepLabelID, conversationSize: current.threadMessageCount
        )
        guard assessment.kind == .suggested || assessment.kind == .other else {
            return .skipped("\(item.subject): \(assessment.reason); kept out of Trash")
        }
        try await api.trash(account: item.account, id: item.gmailID)
        return .moved(item.id)
    } catch {
        return .skipped("\(item.subject): \(error.localizedDescription)")
    }
}

struct TrashBatchResult: Sendable {
    var movedIDs: Set<String> = []
    var failures: [String] = []
}

@MainActor
func moveReviewedBatch(
    _ items: [MailMessage],
    api: any GmailMessageAccess,
    reviewLabelID: String,
    keepLabelID: String?,
    preferences: SortPreferences,
    maxConcurrent: Int = 4,
    onProgress: @escaping @MainActor (Int) -> Void
) async -> TrashBatchResult {
    var result = TrashBatchResult()
    let worker: @Sendable (MailMessage) async -> TrashOutcome = { item in
        await moveReviewedMessageToTrash(
            item, api: api, reviewLabelID: reviewLabelID, keepLabelID: keepLabelID,
            preferences: preferences
        )
    }
    await withTaskGroup(of: TrashOutcome.self) { group in
        let concurrency = min(max(1, maxConcurrent), items.count)
        var nextIndex = 0
        for item in items.prefix(concurrency) {
            group.addTask { await worker(item) }
            nextIndex += 1
        }
        var checked = 0
        for await outcome in group {
            switch outcome {
            case .moved(let id): result.movedIDs.insert(id)
            case .skipped(let reason): result.failures.append(reason)
            }
            checked += 1
            onProgress(checked)
            if nextIndex < items.count {
                let next = items[nextIndex]
                group.addTask { await worker(next) }
                nextIndex += 1
            }
        }
    }
    return result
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
    @Published private(set) var loadedPreset: ScanPreset?
    @Published private(set) var completedMutationCount = 0

    private let store = LocalStore()
    private let sessions = SessionTokens()
    private var api: GmailAPI?
    private var labelsByAccount: [String: [String: String]] = [:]
    private var scanTask: Task<Void, Never>?

    init() {
        client = GoogleClient.configured(local: store.loadClient())
        accounts = []
        preferences = store.loadPreferences()
        if let client { api = GmailAPI(client: client, sessions: sessions) }
        status = client == nil ? "Google sign-in is unavailable in this build." : "Sign in with Google to begin."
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
            errorMessage = "Google sign-in has not been set up for this copy of Mailcat."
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
                    throw MailcatError.message("Google did not provide a token for this session. Try connecting again.")
                }
                sessions.saveRefreshToken(refresh, for: connected.email)
                if let api {
                    await api.useAccessToken(connected.token.access_token,
                                             expiresIn: connected.token.expires_in,
                                             for: connected.email)
                }
                if !accounts.contains(connected.email) {
                    accounts.append(connected.email)
                    accounts.sort()
                }
                destination = .account(connected.email)
                status = "Connected \(connected.email) for this session. Choose Scan mail to preview the backlog."
            } catch {
                errorMessage = error.localizedDescription
                status = "Account connection failed."
            }
        }
    }

    func removeAccount(_ account: String) {
        guard !isWorking else { return }
        sessions.remove(account)
        accounts.removeAll { $0 == account }
        messages.removeAll { $0.account == account }
        labelsByAccount[account] = nil
        if case .account(let selected) = destination, selected == account { destination = .all }
        if let client { api = GmailAPI(client: client, sessions: sessions) }
        status = "Disconnected \(account) from this session."
        errorMessage = nil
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

    func beginScan(preset: ScanPreset) {
        guard !isWorking, api != nil, !selectedAccounts.isEmpty else { return }
        isWorking = true
        isScanning = true
        listedCount = 0
        scannedCount = 0
        errorMessage = nil
        let targets = selectedAccounts
        let previous = loadedPreset == preset ? messages : []
        messages = previous.filter { !targets.contains($0.account) }
        loadedPreset = preset
        scanTask = Task { await scan(accounts: targets, previous: previous, preset: preset) }
    }

    func cancelScan() {
        guard isScanning else { return }
        scanTask?.cancel()
        status = "Cancelling scan…"
    }

    private func scan(accounts targets: [String], previous: [MailMessage],
                      preset: ScanPreset) async {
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
                    let page = try await api.listMessages(account: account, pageToken: pageToken,
                                                          preset: preset)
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
            status = "Scanned \(scannedCount.formatted()) messages in \(preset.rawValue.lowercased()) across \(targets.count) account\(targets.count == 1 ? "" : "s")."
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
        if kind == .trash {
            status = "Moving to Trash: 0 of \(selected.count.formatted()) checked…"
        }
        Task {
            var completed = 0
            var failures: [String] = []
            var movedIDs: Set<String> = []
            var checked = 0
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
                        guard let review = labelsByAccount[account]?[MailLabel.review] else {
                            failures.append("\(account): Review label is unavailable. Scan again.")
                            checked += items.count
                            continue
                        }
                        let result = await moveReviewedBatch(
                            items, api: api, reviewLabelID: review,
                            keepLabelID: labelsByAccount[account]?[MailLabel.keep],
                            preferences: preferences
                        ) { accountChecked in
                            let totalChecked = checked + accountChecked
                            let updateEvery = max(1, (selected.count + 19) / 20)
                            if totalChecked % updateEvery == 0 || accountChecked == items.count {
                                self.status = "Moving to Trash: \(totalChecked.formatted()) of \(selected.count.formatted()) checked…"
                            }
                        }
                        checked += items.count
                        movedIDs.formUnion(result.movedIDs)
                        completed += result.movedIDs.count
                        failures.append(contentsOf: result.failures)
                    }
                } catch {
                    failures.append("\(account): \(error.localizedDescription)")
                }
            }
            if !movedIDs.isEmpty { messages.removeAll { movedIDs.contains($0.id) } }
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
