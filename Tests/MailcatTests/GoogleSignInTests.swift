import Foundation
import XCTest
@testable import Mailcat

final class GoogleSignInTests: XCTestCase {
    private let clientID = "123456789-example.apps.googleusercontent.com"
    private let scheme = "com.googleusercontent.apps.123456789-example"
    private var redirect: String { "\(scheme):/oauth2redirect" }
    private var info: [String: Any] {
        [
            "CFBundleIdentifier": GoogleClient.releaseBundleID,
            "GIDClientID": clientID,
            "CFBundleURLTypes": [["CFBundleURLSchemes": [scheme]]]
        ]
    }

    func testReleaseRequiresMatchingAppAndRegisteredCallback() throws {
        let client = try XCTUnwrap(GoogleClient.native(info: info))
        XCTAssertEqual(client.clientID, clientID)
        XCTAssertEqual(client.callbackScheme, scheme)
        XCTAssertTrue(client.clientSecret.isEmpty)
        for key in info.keys {
            var incomplete = info
            incomplete.removeValue(forKey: key)
            XCTAssertNil(GoogleClient.native(info: incomplete))
        }
        var wrong = info
        wrong["CFBundleIdentifier"] = "local.mailcat"
        XCTAssertNil(GoogleClient.native(info: wrong))
        wrong = info
        wrong["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["other"]]]
        XCTAssertNil(GoogleClient.native(info: wrong))
        wrong = info
        wrong["GIDClientID"] = "\(clientID).invalid"
        XCTAssertNil(GoogleClient.native(info: wrong))
    }

    func testBrokenReleaseCannotReadDevelopmentConfiguration() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        let contents = directory.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": GoogleClient.releaseBundleID, "CFBundlePackageType": "APPL"],
            format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        let json = #"{"installed":{"client_id":"12-dev.apps.googleusercontent.com","client_secret":"dummy"}}"#
        try Data(json.utf8).write(to: resources.appendingPathComponent("google-client.json"))
        let bundle = try XCTUnwrap(Bundle(url: directory))
        XCTAssertEqual(bundle.bundleIdentifier, GoogleClient.releaseBundleID)
        func unexpectedLoad() -> GoogleClient? {
            XCTFail("Should not consult local settings for a release")
            return GoogleClient(clientID: clientID)
        }
        XCTAssertNil(GoogleClient.configured(in: bundle, local: unexpectedLoad()))
    }

    func testAuthorizationUsesGooglePKCEAndOnlyGmailModify() throws {
        let client = try XCTUnwrap(GoogleClient.native(info: info))
        let url = try GoogleAuth.authorizationURL(client: client, redirect: redirect,
                                                  state: "test-state", challenge: "proof")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "accounts.google.com")
        let fields = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["client_id"], clientID)
        XCTAssertEqual(query["redirect_uri"], redirect)
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["state"], "test-state")
        XCTAssertEqual(query["code_challenge"], "proof")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["scope"], "https://www.googleapis.com/auth/gmail.modify")
        XCTAssertNil(query["client_secret"])
        XCTAssertNil(query["code_verifier"])
    }

    func testNativeCallbackChecksDestinationAndSingleUseFields() throws {
        func parse(_ string: String) throws -> String {
            let url = try XCTUnwrap(URL(string: string))
            return try GoogleAuth.callbackCode(from: url, redirect: redirect, expectedState: "expected")
        }
        XCTAssertEqual(try parse("\(redirect)?code=abc%2B123&state=expected&scope=gmail"), "abc+123")
        for invalid in [
            "other:/oauth2redirect?state=expected&code=abc",
            "\(scheme)://other/oauth2redirect?state=expected&code=abc",
            "\(scheme):/wrong?state=expected&code=abc",
            "\(redirect)?state=expected&code=abc#fragment",
            "\(redirect)?state=wrong&code=abc",
            "\(redirect)?code=abc",
            "\(redirect)?state=expected&code=",
            "\(redirect)?state=expected&code=a&code=b",
            "\(redirect)?state=expected&state=expected&code=a",
            "\(redirect)?state=expected&error=access_denied&code=abc"
        ] {
            XCTAssertThrowsError(try parse(invalid))
        }
    }

    func testOnlyDevelopmentClientsSendClientSecret() throws {
        let native = try XCTUnwrap(GoogleClient.native(info: info))
        let legacy = try JSONDecoder().decode(GoogleClient.self, from:
            Data(#"{"clientID":"desktop","clientSecret":"dummy"}"#.utf8))
        XCTAssertNil(legacy.callbackScheme)
        for grant in ["authorization_code", "refresh_token"] {
            let fields = ["grant_type": grant, "code": "a+b"]
            let request = GoogleAuth.tokenRequest(client: native, fields: fields)
            XCTAssertEqual(request.url?.absoluteString, "https://oauth2.googleapis.com/token")
            XCTAssertEqual(request.httpMethod, "POST")
            let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
            XCTAssertFalse(body.contains("client_secret"))
            XCTAssertTrue(body.contains("code=a%2Bb"))
            let desktop = GoogleAuth.tokenRequest(client: legacy, fields: fields)
            XCTAssertTrue(String(decoding: try XCTUnwrap(desktop.httpBody), as: UTF8.self).contains("client_secret=dummy"))
        }
    }

    func testAPIRequestsHaveNoPersistentCacheOrCookieStore() {
        let config = GoogleAuth.session.configuration
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCredentialStorage)
    }
}
