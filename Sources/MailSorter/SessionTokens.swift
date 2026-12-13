import Foundation

@MainActor
final class SessionTokens {
    private var refreshTokens: [String: String] = [:]

    func saveRefreshToken(_ token: String, for account: String) {
        refreshTokens[account] = token
    }

    func refreshToken(for account: String) throws -> String {
        guard let token = refreshTokens[account] else {
            throw MailSorterError.message("Sign in with Google again for \(account). This app keeps sign-in only for the current session.")
        }
        return token
    }

    func remove(_ account: String) {
        refreshTokens[account] = nil
    }
}
