import Foundation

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
    private var preferencesURL: URL { folder.appendingPathComponent("preferences.json") }

    func loadClient() -> GoogleClient? {
        guard let data = try? Data(contentsOf: clientURL) else { return nil }
        return try? JSONDecoder().decode(GoogleClient.self, from: data)
    }

    func saveClient(_ client: GoogleClient) throws {
        try save(client, to: clientURL)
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
