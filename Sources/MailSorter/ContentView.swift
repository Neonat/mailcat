import AppKit
import SwiftUI

private enum MessageFilter: String, CaseIterable, Identifiable {
    case suggested = "Suggested"
    case staged = "For review"
    case kept = "Kept"
    case protected = "Protected"
    case other = "Other"
    case all = "All mail"

    var id: String { rawValue }
    var kind: AssessmentKind? {
        switch self {
        case .suggested: .suggested
        case .staged: .staged
        case .kept: .kept
        case .protected: .protected
        case .other: .other
        case .all: nil
        }
    }
}

private struct SenderKey: Hashable, Comparable {
    let account: String
    let address: String

    static func < (lhs: SenderKey, rhs: SenderKey) -> Bool {
        if lhs.address != rhs.address { return lhs.address < rhs.address }
        return lhs.account < rhs.account
    }
}

private struct SenderGroup: Identifiable {
    let id: SenderKey
    let messages: [MailMessage]

    var messageIDs: Set<String> { Set(messages.map(\.id)) }
}

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var filter: MessageFilter = .suggested
    @State private var categoryFilter: GmailCategoryFilter = .all
    @State private var search = ""
    @State private var selectedIDs: Set<String> = []
    @State private var selectedSender: SenderKey?
    @State private var pendingStageIDs: Set<String> = []
    @State private var pendingKeepIDs: Set<String> = []
    @State private var pendingTrashIDs: Set<String> = []
    @State private var confirmStageGroup = false
    @State private var confirmKeepGroup = false
    @State private var confirmTrash = false
    @State private var confirmRemove = false

    private var scoped: [MailMessage] {
        switch model.destination {
        case .account(let email): model.messages.filter { $0.account == email }
        default: model.messages
        }
    }

    private var visible: [MailMessage] {
        scoped.filter { message in
            (filter.kind == nil || message.assessment.kind == filter.kind) &&
            categoryFilter.includes(message) &&
            (search.isEmpty || [message.from, message.subject, message.snippet, message.assessment.reason]
                .contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    private var visibleSelectedIDs: Set<String> {
        selectedIDs.intersection(Set(visible.map(\.id)))
    }

    private var selectedMessages: [MailMessage] {
        visible.filter { visibleSelectedIDs.contains($0.id) }
    }

    private var setAsideSelectedIDs: Set<String> {
        Set(selectedMessages.filter { $0.assessment.kind == .suggested || $0.assessment.kind == .other }
            .map(\.id))
    }

    private var stagedSelectedIDs: Set<String> {
        Set(selectedMessages.filter { $0.assessment.kind == .staged }.map(\.id))
    }

    private var isReviewQueue: Bool { filter == .suggested || filter == .staged }

    private var senderGroups: [SenderGroup] {
        Dictionary(grouping: visible) {
            SenderKey(account: $0.account, address: $0.senderAddress)
        }
        .map { SenderGroup(id: $0.key, messages: $0.value) }
        .sorted { $0.id < $1.id }
    }

    private var activeGroup: SenderGroup? {
        senderGroups.first { $0.id == selectedSender } ?? senderGroups.first
    }

    private var groupSelectedIDs: Set<String> {
        selectedIDs.intersection(activeGroup?.messageIDs ?? [])
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                topBar
                Divider()
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(.red.opacity(0.07))
                }
                if model.destination == .rules {
                    RulesPanel(model: model)
                } else {
                    inbox
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onChange(of: model.destination) { selectedIDs = []; search = "" }
        .onChange(of: filter) { selectedIDs = []; search = "" }
        .onChange(of: categoryFilter) { selectedIDs = [] }
        .onChange(of: search) { selectedIDs = [] }
        .onChange(of: selectedSender) { selectedIDs = [] }
        .onChange(of: model.messages.count) {
            selectedIDs.formIntersection(Set(model.messages.map(\.id)))
        }
        .onChange(of: model.completedMutationCount) {
            selectedIDs = []
        }
        .alert("Set aside this sender's suggestions?", isPresented: $confirmStageGroup) {
            Button("Set aside \(pendingStageIDs.count.formatted())") {
                let ids = pendingStageIDs
                pendingStageIDs = []
                model.stage(ids)
            }
            Button("Cancel", role: .cancel) { pendingStageIDs = [] }
        } message: {
            Text("This adds the \(MailLabel.review) label. Messages stay in Gmail and are not deleted.")
        }
        .alert("Keep this sender's messages?", isPresented: $confirmKeepGroup) {
            Button("Keep \(pendingKeepIDs.count.formatted())") {
                let ids = pendingKeepIDs
                pendingKeepIDs = []
                model.keep(ids)
            }
            Button("Cancel", role: .cancel) { pendingKeepIDs = [] }
        } message: {
            Text("This adds the \(MailLabel.keep) label to these messages. They stay in Gmail.")
        }
        .alert("Move reviewed messages to Trash?", isPresented: $confirmTrash) {
            Button("Move \(pendingTrashIDs.count.formatted()) to Trash", role: .destructive) {
                let ids = pendingTrashIDs
                pendingTrashIDs = []
                model.trash(ids)
                selectedIDs = []
            }
            Button("Cancel", role: .cancel) { pendingTrashIDs = [] }
        } message: {
            Text("Only these reviewed messages will be moved. Mail Sorter rechecks protection rules first. Gmail keeps them in Trash for recovery.")
        }
        .alert("Disconnect this account?", isPresented: $confirmRemove) {
            if case .account(let account) = model.destination {
                Button("Disconnect \(account)", role: .destructive) { model.removeAccount(account) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This session's connection will be removed. Gmail messages and labels stay as they are.")
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $model.destination) {
                Label("All accounts", systemImage: "tray.full")
                    .badge(model.messages.count)
                    .tag(SidebarDestination.all)
                Section("Accounts") {
                    ForEach(model.accounts, id: \.self) { account in
                        Label(account, systemImage: "envelope")
                            .badge(model.messages.filter { $0.account == account }.count)
                            .tag(SidebarDestination.account(account))
                    }
                }
                Section {
                    Label("Rules", systemImage: "slider.horizontal.3")
                        .tag(SidebarDestination.rules)
                }
            }
            Divider()
            HStack {
                Button { model.connectAccount() } label: {
                    Label(model.accounts.isEmpty ? "Sign in with Google" : "Add Google account", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .disabled(model.client == nil || model.isWorking)
                Spacer()
            }
            .padding(14)
        }
        .navigationSplitViewColumnWidth(min: 220, ideal: 260)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "envelope.open")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.teal)
                .frame(width: 40, height: 40)
                .background(.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Mail Sorter").font(.title2.weight(.semibold))
                Text(model.status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if model.isWorking { ProgressView().controlSize(.small) }
            if model.destination != .rules, model.client != nil, !model.accounts.isEmpty {
                if model.isScanning {
                    Button("Stop scan") { model.cancelScan() }
                } else {
                    Button { model.beginScan() } label: {
                        Label("Scan mail", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isWorking)
                }
            }
            Menu {
                Button(model.accounts.isEmpty ? "Sign in with Google" : "Add Google account") { model.connectAccount() }
                    .disabled(model.client == nil || model.isWorking)
                if case .account = model.destination {
                    Divider()
                    Button("Disconnect selected account…", role: .destructive) { confirmRemove = true }
                        .disabled(model.isWorking)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: 28, height: 28)
            }
            .help("Accounts")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var inbox: some View {
        if model.client == nil {
            ContentUnavailableView {
                Label("Google sign-in unavailable", systemImage: "person.crop.circle.badge.exclamationmark")
            } description: {
                Text("This copy of Mail Sorter needs its Google connection configured before you can sign in.")
            }
        } else if model.accounts.isEmpty {
            ContentUnavailableView {
                Label("Ready to sort your mail?", systemImage: "envelope.badge")
            } description: {
                Text("Sign in through your browser for this session. Mail Sorter only scans when you choose Scan mail, and it never moves messages to Trash on its own.")
            } actions: {
                Button("Sign in with Google") { model.connectAccount() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isWorking)
            }
        } else if model.messages.isEmpty && !model.isWorking {
            ContentUnavailableView {
                Label("Scan your mail", systemImage: "envelope.open")
            } description: {
                Text("The scan previews likely bulk mail across \(model.selectedAccounts.count) account\(model.selectedAccounts.count == 1 ? "" : "s"). No messages are changed.")
            } actions: {
                Button("Scan mail") { model.beginScan() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            VStack(spacing: 0) {
                overview
                Divider()
                controls
                if isReviewQueue {
                    reviewQueue
                } else {
                    messageTable
                    if selectedMessages.count == 1, let message = selectedMessages.first {
                        messageDetails(message)
                    }
                }
            }
        }
    }

    private var overview: some View {
        HStack(spacing: 12) {
            countView("Suggested", kind: .suggested, target: .suggested)
            countView("For review", kind: .staged, target: .staged)
            countView("Kept", kind: .kept, target: .kept)
            countView("Protected", kind: .protected, target: .protected)
            Spacer()
            if model.isScanning {
                Text("\(model.scannedCount.formatted()) / \(model.listedCount.formatted()) loaded")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func countView(_ title: String, kind: AssessmentKind, target: MessageFilter) -> some View {
        Button { filter = target } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(scoped.filter { $0.assessment.kind == kind && categoryFilter.includes($0) }
                    .count.formatted())
                    .font(.title3.weight(.semibold).monospacedDigit())
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(filter == target ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help("Show \(title.lowercased()) messages")
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(MessageFilter.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .frame(width: 195)
                TextField("Search sender, subject, or reason", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 340)
                Spacer()
                Text("\(visible.count.formatted()) shown")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("Gmail category")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ForEach(GmailCategoryFilter.allCases) { option in
                    categoryButton(option)
                }
                Spacer()
            }
            if !isReviewQueue {
                HStack(spacing: 10) {
                    Button("Select shown") { selectedIDs = Set(visible.map(\.id)) }
                        .disabled(visible.isEmpty || model.isWorking)
                    Button("Clear") { selectedIDs = [] }
                        .disabled(selectedIDs.isEmpty)
                    Divider().frame(height: 18)
                    Button("Set aside \(setAsideSelectedIDs.count)") { model.stage(setAsideSelectedIDs) }
                        .disabled(setAsideSelectedIDs.isEmpty || model.isWorking)
                    Button("Keep \(visibleSelectedIDs.count)") { model.keep(visibleSelectedIDs) }
                        .disabled(visibleSelectedIDs.isEmpty || model.isWorking)
                    Button("Move \(stagedSelectedIDs.count) to Trash…", role: .destructive) {
                        pendingTrashIDs = stagedSelectedIDs
                        confirmTrash = true
                    }
                    .disabled(stagedSelectedIDs.isEmpty || model.isWorking)
                    Spacer()
                }
                .font(.callout)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func categoryButton(_ option: GmailCategoryFilter) -> some View {
        let count = scoped.filter {
            (filter.kind == nil || $0.assessment.kind == filter.kind) && option.includes($0)
        }.count
        return Button { categoryFilter = option } label: {
            Text("\(option.rawValue) \(count.formatted())")
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(categoryFilter == option ? Color.accentColor.opacity(0.18) : Color.gray.opacity(0.12),
                            in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(categoryFilter == option ? .isSelected : [])
    }

    private var reviewQueue: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(filter == .suggested ? "Sort suggestions by sender" : "Review messages by sender")
                        .font(.headline)
                    Text(filter == .suggested
                         ? "Inspect subjects, then keep messages or set them aside. Setting aside does not delete mail."
                         : "Keep messages you want, or choose which reviewed messages to move to Trash.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("A–Z · \(senderGroups.count.formatted()) senders")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                if filter == .suggested,
                   scoped.contains(where: { $0.assessment.kind == .staged && categoryFilter.includes($0) }) {
                    Button("Open For review") { filter = .staged }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            Divider()
            if visible.isEmpty {
                emptyReviewQueue
            } else {
                HSplitView {
                    List(selection: $selectedSender) {
                        ForEach(senderGroups) { group in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(group.id.address).font(.body.weight(.medium)).lineLimit(1)
                                    Spacer()
                                    Text(group.messages.count.formatted())
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text(group.messages[0].subject)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if model.destination == .all {
                                    Text(group.id.account)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            .tag(group.id)
                        }
                    }
                    .listStyle(.plain)
                    .frame(minWidth: 220, idealWidth: 270, maxWidth: 360)
                    if let group = activeGroup {
                        reviewGroup(group)
                    }
                }
                .onAppear { selectedSender = activeGroup?.id }
                .onChange(of: senderGroups.map(\.id)) {
                    if !senderGroups.contains(where: { $0.id == selectedSender }) {
                        if let selectedSender {
                            self.selectedSender = senderGroups.first(where: { $0.id > selectedSender })?.id
                                ?? senderGroups.last?.id
                        } else {
                            selectedSender = senderGroups.first?.id
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var emptyReviewQueue: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if categoryFilter != .all {
            ContentUnavailableView {
                Label("No \(categoryFilter.rawValue) messages in \(filter.rawValue)", systemImage: "tray")
            } description: {
                Text("Browse this Gmail category in All mail, or show every category here.")
            } actions: {
                Button("Browse \(categoryFilter.rawValue) in All mail") { filter = .all }
                Button("All categories") { categoryFilter = .all }
            }
        } else if filter == .suggested {
            ContentUnavailableView {
                Label("No suggestions to sort", systemImage: "checkmark.circle")
            } description: {
                Text("Messages you set aside are in For review. No mail was deleted by sorting.")
            } actions: {
                if scoped.contains(where: { $0.assessment.kind == .staged && categoryFilter.includes($0) }) {
                    Button("Open For review") { filter = .staged }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Nothing waiting for review", systemImage: "tray")
            } description: {
                Text("Set aside a suggestion to see it here before deciding whether to move it to Trash.")
            } actions: {
                Button("Show suggestions") { filter = .suggested }
            }
        }
    }

    private func reviewGroup(_ group: SenderGroup) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.id.address).font(.title3.weight(.semibold)).lineLimit(1)
                        Text("\(group.messages.count.formatted()) \(filter == .suggested ? "suggested" : "set aside") · \(group.id.account)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Next sender") { showNextSender() }
                        .disabled(senderGroups.count < 2)
                }
                HStack(spacing: 10) {
                    Button("Keep these \(group.messages.count.formatted())…") {
                        pendingKeepIDs = group.messageIDs
                        confirmKeepGroup = true
                    }
                    if filter == .suggested {
                        Button("Set aside these \(group.messages.count.formatted())…") {
                            pendingStageIDs = group.messageIDs
                            confirmStageGroup = true
                        }
                    } else {
                        Button("Move these \(group.messages.count.formatted()) to Trash…", role: .destructive) {
                            pendingTrashIDs = group.messageIDs
                            confirmTrash = true
                        }
                    }
                    Spacer()
                }
                .disabled(model.isWorking)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Divider()
            Table(group.messages, selection: $selectedIDs) {
                TableColumn("Subject") { message in
                    Text(message.subject).lineLimit(1).help(message.subject)
                }
                .width(min: 190, ideal: 290)
                TableColumn("Date") { message in
                    Text(message.date, format: .dateTime.year().month(.abbreviated).day())
                        .monospacedDigit()
                }
                .width(min: 90, ideal: 105)
                TableColumn("Reason") { message in
                    Text(message.assessment.reason).lineLimit(1).help(message.assessment.reason)
                }
                .width(min: 150, ideal: 210)
            }
            Divider()
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Text("\(groupSelectedIDs.count.formatted()) selected")
                        .foregroundStyle(.secondary)
                    Button("Select all") { selectedIDs = group.messageIDs }
                        .disabled(model.isWorking)
                    Button("Clear") { selectedIDs = [] }
                        .disabled(groupSelectedIDs.isEmpty)
                    Spacer()
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button("Keep selected") { model.keep(groupSelectedIDs) }
                        .disabled(groupSelectedIDs.isEmpty || model.isWorking)
                    if filter == .suggested {
                        Button("Set aside selected") { model.stage(groupSelectedIDs) }
                            .disabled(groupSelectedIDs.isEmpty || model.isWorking)
                    } else {
                        Button("Move selected to Trash…", role: .destructive) {
                            pendingTrashIDs = groupSelectedIDs
                            confirmTrash = true
                        }
                        .disabled(groupSelectedIDs.isEmpty || model.isWorking)
                    }
                }
            }
            .font(.callout)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            if groupSelectedIDs.count == 1,
               let message = group.messages.first(where: { groupSelectedIDs.contains($0.id) }) {
                messageDetails(message)
            }
        }
        .frame(minWidth: 500)
    }

    private func showNextSender() {
        guard let current = activeGroup,
              let index = senderGroups.firstIndex(where: { $0.id == current.id }),
              senderGroups.count > 1 else { return }
        selectedSender = senderGroups[(index + 1) % senderGroups.count].id
    }

    private var messageTable: some View {
        Table(visible, selection: $selectedIDs) {
            TableColumn("From") { message in
                Text(message.from).lineLimit(1).help(message.from)
            }
            .width(min: 150, ideal: 200)
            TableColumn("Subject") { message in
                Text(message.subject).lineLimit(1).help(message.subject)
            }
            .width(min: 190, ideal: 300)
            TableColumn("Date") { message in
                Text(message.date, format: .dateTime.year().month(.abbreviated).day())
                    .monospacedDigit()
            }
            .width(min: 90, ideal: 105)
            TableColumn("Account") { message in
                Text(message.account).lineLimit(1).help(message.account)
            }
            .width(min: 130, ideal: 190)
            TableColumn("Reason") { message in
                Text(message.assessment.reason)
                    .lineLimit(1)
                    .foregroundStyle(message.assessment.kind == .suggested ? .primary : .secondary)
                    .help(message.assessment.reason)
            }
            .width(min: 155, ideal: 240)
        }
        .overlay {
            if visible.isEmpty && !model.isWorking {
                if search.isEmpty {
                    if categoryFilter == .all {
                        ContentUnavailableView("No messages in \(filter.rawValue)", systemImage: "tray")
                    } else {
                        ContentUnavailableView {
                            Label("No \(categoryFilter.rawValue) messages in \(filter.rawValue)", systemImage: "tray")
                        } actions: {
                            Button("All categories") { categoryFilter = .all }
                        }
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
    }

    private func messageDetails(_ message: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            HStack {
                Text(message.subject).font(.headline).lineLimit(1)
                Spacer()
                Button("Open in Gmail") { openInGmail(message) }
                    .font(.callout)
            }
            Text("\(message.from) · \(message.account)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(message.assessment.reason)
                .font(.callout.weight(.medium))
            if !message.snippet.isEmpty {
                Text(message.snippet)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    private func openInGmail(_ message: MailMessage) {
        var url = URLComponents(string: "https://mail.google.com/mail/")!
        url.queryItems = [URLQueryItem(name: "authuser", value: message.account)]
        url.fragment = "all/\(message.threadID)"
        if let url = url.url { NSWorkspace.shared.open(url) }
    }
}

private struct RulesPanel: View {
    @ObservedObject var model: AppModel
    @State private var keepText: String
    @State private var reviewText: String
    @State private var minimumAgeDays: Int

    init(model: AppModel) {
        self.model = model
        _keepText = State(initialValue: model.preferences.keepSenders.joined(separator: "\n"))
        _reviewText = State(initialValue: model.preferences.reviewSenders.joined(separator: "\n"))
        _minimumAgeDays = State(initialValue: model.preferences.minimumAgeDays)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sorting rules").font(.title2.weight(.semibold))
                    Text("Rules change the preview. They never delete mail automatically.")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Always keep senders").font(.headline)
                    Text("One email address or domain per line. Matching mail stays out of suggestions.")
                        .font(.callout).foregroundStyle(.secondary)
                    TextEditor(text: $keepText)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 125)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Suggest these senders for review").font(.headline)
                    Text("One email address or domain per line. Always-keep rules take priority.")
                        .font(.callout).foregroundStyle(.secondary)
                    TextEditor(text: $reviewText)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 125)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                }
                Stepper("Suggest bulk mail older than \(minimumAgeDays) days", value: $minimumAgeDays, in: 0...3_650)
                    .font(.headline)
                Text("The app also protects starred, important, conversational, and likely transactional mail. A suggestion only places a message in the preview; you choose what to label or trash.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Save rules") {
                        model.savePreferences(SortPreferences(
                            keepSenders: SortPreferences.entries(from: keepText),
                            reviewSenders: SortPreferences.entries(from: reviewText),
                            minimumAgeDays: minimumAgeDays
                        ))
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
            }
            .frame(maxWidth: 650, alignment: .leading)
            .padding(24)
        }
    }
}
