import Foundation

struct GmailProfile: Decodable {
    let emailAddress: String
}

struct GmailMessagePage: Decodable {
    struct Entry: Decodable {
        let id: String
        let threadId: String
    }
    let messages: [Entry]?
    let nextPageToken: String?
}

struct GmailLabel: Decodable {
    let id: String
    let name: String
}

struct GmailLabelPage: Decodable {
    let labels: [GmailLabel]?
}

struct GmailMetadata: Decodable, Sendable {
    struct Payload: Decodable, Sendable {
        struct Header: Decodable, Sendable {
            let name: String
            let value: String
        }
        let headers: [Header]?
    }
    let id: String
    let threadId: String
    let labelIds: [String]?
    let snippet: String?
    let internalDate: String?
    let sizeEstimate: Int?
    let payload: Payload?

    func mailMessage(account: String) -> MailMessage {
        let headers = Dictionary(payload?.headers?.map { ($0.name.lowercased(), $0.value) } ?? [],
                                 uniquingKeysWith: { first, _ in first })
        let milliseconds = Double(internalDate ?? "")
        let rawListID = headers["list-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mailingListID: String? = {
            guard let rawListID, !rawListID.isEmpty else { return nil }
            if let start = rawListID.lastIndex(of: "<"),
               let end = rawListID[start...].firstIndex(of: ">") {
                let value = rawListID[rawListID.index(after: start)..<end]
                return value.isEmpty ? nil : value.lowercased()
            }
            return rawListID.lowercased()
        }()
        return MailMessage(
            account: account,
            gmailID: id,
            threadID: threadId,
            from: headers["from"] ?? "Unknown sender",
            subject: headers["subject"] ?? "(No subject)",
            snippet: snippet ?? "",
            date: milliseconds.map { Date(timeIntervalSince1970: $0 / 1_000) } ?? .now,
            labelIDs: Set(labelIds ?? []),
            listUnsubscribe: headers["list-unsubscribe"] != nil,
            mailingListID: mailingListID,
            sizeEstimate: sizeEstimate
        )
    }
}

struct GmailSafetySnapshot: Sendable {
    let labelIDs: Set<String>
    let threadMessageCount: Int
}

protocol GmailMessageAccess: Sendable {
    func reviewSafetySnapshot(account: String, threadID: String,
                              messageID: String) async throws -> GmailSafetySnapshot
    func trash(account: String, id: String) async throws
}

struct GmailHTTPError: LocalizedError {
    let status: Int
    let detail: String

    var errorDescription: String? {
        if status == 401 { return "Google access expired. Connect this account again." }
        if status == 403 { return "Gmail access was denied. Check that the Gmail API is enabled and the account is allowed in your Google Cloud project." }
        return "Gmail returned HTTP \(status): \(detail)"
    }
}

actor GmailAPI {
    private struct AccessToken {
        let value: String
        let expiresAt: Date
    }

    private let client: GoogleClient
    private let sessions: SessionTokens
    private var accessTokens: [String: AccessToken] = [:]
    private var refreshTasks: [String: Task<AccessToken, Error>] = [:]
    private let base = "https://gmail.googleapis.com/gmail/v1/users/me"

    init(client: GoogleClient, sessions: SessionTokens) {
        self.client = client
        self.sessions = sessions
    }

    func useAccessToken(_ token: String, expiresIn: Int, for account: String) {
        accessTokens[account] = AccessToken(value: token,
                                            expiresAt: Date().addingTimeInterval(Double(expiresIn)))
    }

    static func profile(accessToken: String) async throws -> GmailProfile {
        var request = URLRequest(url: URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/profile")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await GoogleAuth.session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MailcatError.message("Gmail did not return an HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GmailHTTPError(status: http.statusCode, detail: String(decoding: data.prefix(300), as: UTF8.self))
        }
        return try JSONDecoder().decode(GmailProfile.self, from: data)
    }

    func listMessages(account: String, pageToken: String?,
                      preset: ScanPreset) async throws -> GmailMessagePage {
        var query = [URLQueryItem(name: "maxResults", value: "500"),
                     URLQueryItem(name: "q", value: preset.query)]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        let data = try await request(account: account, path: "/messages", query: query)
        return try JSONDecoder().decode(GmailMessagePage.self, from: data)
    }

    func getMessage(account: String, id: String) async throws -> GmailMetadata {
        let query = ["From", "Subject", "List-Unsubscribe", "List-ID"].map {
            URLQueryItem(name: "metadataHeaders", value: $0)
        } + [URLQueryItem(name: "format", value: "metadata")]
        let data = try await request(account: account, path: "/messages/\(id)", query: query)
        return try JSONDecoder().decode(GmailMetadata.self, from: data)
    }

    func reviewSafetySnapshot(account: String, threadID: String,
                              messageID: String) async throws -> GmailSafetySnapshot {
        struct Thread: Decodable {
            struct Entry: Decodable {
                let id: String
                let labelIds: [String]?
            }
            let messages: [Entry]?
        }
        let query = [URLQueryItem(name: "format", value: "minimal")]
        let data = try await request(account: account, path: "/threads/\(threadID)", query: query)
        let entries = try JSONDecoder().decode(Thread.self, from: data).messages ?? []
        guard let current = entries.first(where: { $0.id == messageID }) else {
            throw MailcatError.message("Message is no longer in its conversation. Scan again.")
        }
        return GmailSafetySnapshot(labelIDs: Set(current.labelIds ?? []),
                                   threadMessageCount: entries.count)
    }

    func labels(account: String) async throws -> [GmailLabel] {
        let data = try await request(account: account, path: "/labels")
        return try JSONDecoder().decode(GmailLabelPage.self, from: data).labels ?? []
    }

    func ensureLabel(account: String, name: String) async throws -> String {
        if let existing = try await labels(account: account).first(where: { $0.name == name }) {
            return existing.id
        }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["name": name])
            let data = try await request(account: account, path: "/labels", method: "POST", body: body)
            return try JSONDecoder().decode(GmailLabel.self, from: data).id
        } catch let error as GmailHTTPError where error.status == 409 {
            if let existing = try await labels(account: account).first(where: { $0.name == name }) {
                return existing.id
            }
            throw error
        }
    }

    func modify(account: String, ids: [String], add: [String], remove: [String]) async throws {
        for chunk in ids.chunks(of: 1_000) {
            let body = try JSONSerialization.data(withJSONObject: [
                "ids": chunk, "addLabelIds": add, "removeLabelIds": remove
            ])
            _ = try await request(account: account, path: "/messages/batchModify", method: "POST", body: body)
        }
    }

    func trash(account: String, id: String) async throws {
        _ = try await request(account: account, path: "/messages/\(id)/trash", method: "POST")
    }

    private func token(for account: String) async throws -> String {
        if let token = accessTokens[account], token.expiresAt > Date().addingTimeInterval(60) {
            return token.value
        }
        if let task = refreshTasks[account] { return try await task.value.value }
        let client = self.client
        let sessions = self.sessions
        let task = Task<AccessToken, Error> {
            let refreshToken = try await sessions.refreshToken(for: account)
            let response = try await GoogleAuth.refresh(client: client, refreshToken: refreshToken)
            if let replacement = response.refresh_token {
                await sessions.saveRefreshToken(replacement, for: account)
            }
            return AccessToken(value: response.access_token,
                               expiresAt: Date().addingTimeInterval(Double(response.expires_in)))
        }
        refreshTasks[account] = task
        defer { refreshTasks[account] = nil }
        let token = try await task.value
        accessTokens[account] = token
        return token.value
    }

    private func request(account: String, path: String, method: String = "GET",
                         query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var components = URLComponents(string: base + path)!
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw MailcatError.message("Could not create a Gmail request URL.") }
        for attempt in 0..<4 {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.httpBody = body
            request.setValue("Bearer \(try await token(for: account))", forHTTPHeaderField: "Authorization")
            if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            let (data, response) = try await GoogleAuth.session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw MailcatError.message("Gmail did not return an HTTP response.")
            }
            if (200..<300).contains(http.statusCode) { return data }
            if http.statusCode == 401 && attempt == 0 {
                accessTokens[account] = nil
                continue
            }
            if [429, 500, 502, 503, 504].contains(http.statusCode) && attempt < 3 {
                try await Task.sleep(nanoseconds: UInt64(1 << attempt) * 1_000_000_000)
                continue
            }
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            let message = detail?["message"] as? String ?? "Request failed"
            throw GmailHTTPError(status: http.statusCode, detail: message)
        }
        throw MailcatError.message("Gmail request failed after retries.")
    }
}

extension GmailAPI: GmailMessageAccess {}

extension Array {
    func chunks(of size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { offset in
            Array(self[offset..<Swift.min(offset + size, count)])
        }
    }
}
