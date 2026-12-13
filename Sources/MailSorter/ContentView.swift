import AppKit
import SwiftUI

private enum MessageFilter: String, CaseIterable, Identifiable {
    case suggested = "Suggested"
    case staged = "Review label"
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

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var filter: MessageFilter = .suggested
    @State private var search = ""
    @State private var selectedIDs: Set<String> = []
    @State private var confirmStageAll = false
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

    private var suggestedIDs: Set<String> {
        Set(visible.filter { $0.assessment.kind == .suggested }.map(\.id))
    }

    private var stagedSelectedIDs: Set<String> {
        Set(selectedMessages.filter { $0.assessment.kind == .staged }.map(\.id))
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
        .onChange(of: model.destination) { selectedIDs = [] }
        .onChange(of: filter) { selectedIDs = [] }
        .onChange(of: search) { selectedIDs = [] }
        .onChange(of: model.messages.count) {
            selectedIDs.formIntersection(Set(model.messages.map(\.id)))
        }
        .onChange(of: model.successfulStageCount) {
            filter = .staged
            search = ""
            selectedIDs = []
        }
        .alert("Stage suggested messages?", isPresented: $confirmStageAll) {
            Button("Stage \(suggestedIDs.count.formatted())") { model.stage(suggestedIDs) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds the \(MailLabel.review) label. Messages stay in Gmail and are not deleted.")
        }
        .alert("Move reviewed messages to Trash?", isPresented: $confirmTrash) {
            Button("Move \(stagedSelectedIDs.count.formatted()) to Trash", role: .destructive) {
                model.trash(stagedSelectedIDs)
                selectedIDs = []
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only selected messages with the review label will be moved. Gmail keeps them in Trash for recovery.")
        }
        .alert("Remove account from Mail Sorter?", isPresented: $confirmRemove) {
            if case .account(let account) = model.destination {
                Button("Remove \(account)", role: .destructive) { model.removeAccount(account) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The saved token and local account entry will be removed. Gmail messages and labels stay as they are.")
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
                    Button("Remove selected account…", role: .destructive) { confirmRemove = true }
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
                Text("Sign in through your browser. Mail Sorter only scans when you choose Scan mail, and it never moves messages to Trash on its own.")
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
                messageTable
                if selectedMessages.count == 1, let message = selectedMessages.first {
                    messageDetails(message)
                }
            }
        }
    }

    private var overview: some View {
        HStack(spacing: 28) {
            countView("Suggested", kind: .suggested)
            countView("Review label", kind: .staged)
            countView("Kept", kind: .kept)
            countView("Protected", kind: .protected)
            Spacer()
            if model.isScanning {
                Text("\(model.scannedCount.formatted()) / \(model.listedCount.formatted()) loaded")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Button("Stage shown suggestions (\(suggestedIDs.count))…") { confirmStageAll = true }
                    .disabled(suggestedIDs.isEmpty || model.isWorking)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func countView(_ title: String, kind: AssessmentKind) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(scoped.filter { $0.assessment.kind == kind }.count.formatted())
                .font(.title3.weight(.semibold).monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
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
            HStack(spacing: 10) {
                Button("Select shown") { selectedIDs = Set(visible.map(\.id)) }
                    .disabled(visible.isEmpty || model.isWorking)
                Button("Clear") { selectedIDs = [] }
                    .disabled(selectedIDs.isEmpty)
                Divider().frame(height: 18)
                Button("Stage \(visibleSelectedIDs.count)") { model.stage(visibleSelectedIDs) }
                    .disabled(visibleSelectedIDs.isEmpty || model.isWorking)
                Button("Keep") { model.keep(visibleSelectedIDs) }
                    .disabled(visibleSelectedIDs.isEmpty || model.isWorking)
                Button("Trash reviewed…", role: .destructive) { confirmTrash = true }
                    .disabled(stagedSelectedIDs.isEmpty || model.isWorking)
                Spacer()
            }
            .font(.callout)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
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
                    if filter == .suggested, !scoped.filter({ $0.assessment.kind == .staged }).isEmpty {
                        ContentUnavailableView {
                            Label("No suggestions left", systemImage: "tray")
                        } description: {
                            Text("Staged messages are in Review label. Nothing was deleted.")
                        } actions: {
                            Button("View Review label") { filter = .staged }
                        }
                    } else {
                        ContentUnavailableView("No messages in \(filter.rawValue)", systemImage: "tray")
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
