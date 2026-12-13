import Foundation
import Security

struct GoogleClient: Codable {
    let clientID: String
    let clientSecret: String

    private struct FileFormat: Decodable {
        struct Installed: Decodable {
            let client_id: String
            let client_secret: String?
        }
        let installed: Installed?
    }

    static func imported(from url: URL) throws -> GoogleClient {
        let data = try Data(contentsOf: url)
        let file = try JSONDecoder().decode(FileFormat.self, from: data)
        guard let installed = file.installed,
              installed.client_id.hasSuffix(".apps.googleusercontent.com") else {
            throw MailSorterError.message("Choose a Google OAuth JSON file with a Desktop app client.")
        }
        return GoogleClient(clientID: installed.client_id, clientSecret: installed.client_secret ?? "")
    }

    static func bundled() -> GoogleClient? {
        guard let url = Bundle.main.url(forResource: "google-client", withExtension: "json") else { return nil }
        return try? imported(from: url)
    }
}

enum MailSorterError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

struct LocalStore {
    private let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MailSorter", isDirectory: true)

    private var clientURL: URL { folder.appendingPathComponent("google-client.json") }
    private var accountsURL: URL { folder.appendingPathComponent("accounts.json") }
    private var preferencesURL: URL { folder.appendingPathComponent("preferences.json") }

    func loadClient() -> GoogleClient? {
        guard let data = try? Data(contentsOf: clientURL) else { return nil }
        return try? JSONDecoder().decode(GoogleClient.self, from: data)
    }

    func saveClient(_ client: GoogleClient) throws {
        try save(client, to: clientURL)
    }

    func loadAccounts() -> [String] {
        guard let data = try? Data(contentsOf: accountsURL),
              let accounts = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(Set(accounts)).sorted()
    }

    func saveAccounts(_ accounts: [String]) throws {
        try save(Array(Set(accounts)).sorted(), to: accountsURL)
    }

    func loadPreferences() -> SortPreferences {
        guard let data = try? Data(contentsOf: preferencesURL),
              let preferences = try? JSONDecoder().decode(SortPreferences.self, from: data) else {
            return SortPreferences()
        }
        return preferences
    }

    func savePreferences(_ preferences: SortPreferences) throws {
        try save(preferences, to: preferencesURL)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

struct TokenStore {
    private let service = "local.mail-sorter.gmail-refresh"

    func refreshToken(for account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw MailSorterError.message("Connect \(account) again. Its saved sign-in could not be read from Keychain.")
        }
        return token
    }

    func saveRefreshToken(_ token: String, for account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let data = Data(token.utf8)
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard update == errSecSuccess else {
                throw MailSorterError.message("Keychain could not update the account token (\(update)).")
            }
        } else if status != errSecSuccess {
            throw MailSorterError.message("Keychain could not save the account token (\(status)).")
        }
    }

    func remove(_ account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MailSorterError.message("Keychain could not remove the account token (\(status)).")
        }
    }
}
