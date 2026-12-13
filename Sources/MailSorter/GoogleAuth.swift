import AppKit
import CryptoKit
import Darwin
import Foundation
import Security

struct GoogleTokenResponse: Decodable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Int
    let scope: String?
}

enum GoogleAuth {
    static let scope = "https://www.googleapis.com/auth/gmail.modify"

    @MainActor
    static func connect(client: GoogleClient) async throws -> (email: String, token: GoogleTokenResponse) {
        let callback = try LoopbackCallbackServer()
        let state = randomURLSafeBytes(count: 24)
        let verifier = randomURLSafeBytes(count: 32)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        let redirect = "http://127.0.0.1:\(callback.port)/"
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: client.clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account consent"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components.url, NSWorkspace.shared.open(url) else {
            throw MailSorterError.message("Could not open your browser for Google sign-in.")
        }
        let code = try await callback.receive(expectedState: state)
        let token = try await exchangeCode(code, client: client, redirect: redirect, verifier: verifier)
        guard token.scope?.split(separator: " ").contains(Substring(scope)) != false else {
            throw MailSorterError.message("Gmail access was not granted. Connect the account again.")
        }
        let profile = try await GmailAPI.profile(accessToken: token.access_token)
        return (profile.emailAddress, token)
    }

    static func exchangeCode(_ code: String, client: GoogleClient, redirect: String, verifier: String) async throws -> GoogleTokenResponse {
        var values = [
            "code": code,
            "client_id": client.clientID,
            "redirect_uri": redirect,
            "grant_type": "authorization_code",
            "code_verifier": verifier
        ]
        if !client.clientSecret.isEmpty { values["client_secret"] = client.clientSecret }
        return try await requestToken(values)
    }

    static func refresh(client: GoogleClient, refreshToken: String) async throws -> GoogleTokenResponse {
        var values = [
            "client_id": client.clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        if !client.clientSecret.isEmpty { values["client_secret"] = client.clientSecret }
        return try await requestToken(values)
    }

    private static func requestToken(_ values: [String: String]) async throws -> GoogleTokenResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MailSorterError.message("Google did not return an HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw MailSorterError.message("Google sign-in failed (\(detail ?? "HTTP \(http.statusCode)")). Check the OAuth setup and try again.")
        }
        return try JSONDecoder().decode(GoogleTokenResponse.self, from: data)
    }

    private static func randomURLSafeBytes(count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess)
        return Data(bytes).base64URLEncodedString()
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

final class LoopbackCallbackServer: @unchecked Sendable {
    let port: UInt16
    private let socketFD: Int32

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MailSorterError.message("Could not start the local sign-in callback.") }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, listen(fd, 5) == 0 else {
            close(fd)
            throw MailSorterError.message("Could not listen on 127.0.0.1 for Google sign-in.")
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard named == 0 else {
            close(fd)
            throw MailSorterError.message("Could not determine the local sign-in port.")
        }
        socketFD = fd
        port = UInt16(bigEndian: address.sin_port)
    }

    deinit { close(socketFD) }

    func receive(expectedState: String, timeout: TimeInterval = 180) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try self.waitForCode(expectedState: expectedState, timeout: timeout)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func waitForCode(expectedState: String, timeout: TimeInterval) throws -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var descriptor = pollfd(fd: socketFD, events: Int16(POLLIN), revents: 0)
            let remaining = Int32(max(1, deadline.timeIntervalSinceNow * 1_000))
            let ready = poll(&descriptor, 1, remaining)
            if ready == 0 { break }
            if ready < 0 { continue }
            let connection = accept(socketFD, nil, nil)
            guard connection >= 0 else { continue }
            defer { close(connection) }
            var timeout = timeval(tv_sec: 5, tv_usec: 0)
            _ = withUnsafePointer(to: &timeout) {
                setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
            }
            var bytes = [UInt8](repeating: 0, count: 8_192)
            let count = recv(connection, &bytes, bytes.count, 0)
            guard count > 0,
                  let firstLine = String(bytes: bytes[..<count], encoding: .utf8)?.components(separatedBy: "\r\n").first,
                  firstLine.hasPrefix("GET "),
                  let target = firstLine.split(separator: " ").dropFirst().first,
                  let url = URLComponents(string: "http://127.0.0.1\(target)") else {
                respond(connection, status: "400 Bad Request", body: "Invalid sign-in response")
                continue
            }
            let query = Dictionary(url.queryItems?.compactMap { item -> (String, String)? in
                guard let value = item.value else { return nil }
                return (item.name, value)
            } ?? [], uniquingKeysWith: { first, _ in first })
            guard query["state"] == expectedState else {
                respond(connection, status: "400 Bad Request", body: "This sign-in request was not recognized.")
                continue
            }
            if let error = query["error"] {
                respond(connection, status: "200 OK", body: "Sign-in was cancelled. You can close this tab.")
                throw MailSorterError.message("Google sign-in was cancelled (\(error)).")
            }
            guard let code = query["code"], !code.isEmpty else {
                respond(connection, status: "400 Bad Request", body: "Google did not provide a sign-in code.")
                continue
            }
            respond(connection, status: "200 OK", body: "Account connected. You can close this tab and return to Mail Sorter.")
            return code
        }
        throw MailSorterError.message("Google sign-in timed out. Choose Add account to try again.")
    }

    private func respond(_ connection: Int32, status: String, body: String) {
        let html = "<!doctype html><html><head><meta charset=\"utf-8\"></head><body style=\"font:16px system-ui;padding:32px\"><p>\(body)</p></body></html>"
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n\(html)"
        let data = Array(response.utf8)
        _ = data.withUnsafeBytes { send(connection, $0.baseAddress, data.count, 0) }
    }
}
