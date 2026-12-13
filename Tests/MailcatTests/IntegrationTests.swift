import Foundation
import XCTest
@testable import Mailcat

final class IntegrationTests: XCTestCase {
    @MainActor
    func testGoogleTokensStayInTheCurrentSession() throws {
        let firstSession = SessionTokens()
        firstSession.saveRefreshToken("test-token", for: "user@example.com")
        XCTAssertEqual(try firstSession.refreshToken(for: "user@example.com"), "test-token")

        let nextSession = SessionTokens()
        XCTAssertThrowsError(try nextSession.refreshToken(for: "user@example.com"))
        firstSession.remove("user@example.com")
        XCTAssertThrowsError(try firstSession.refreshToken(for: "user@example.com"))
    }

    func testLoopbackCallbackAcceptsMatchingState() async throws {
        let callback = try LoopbackCallbackServer()
        let codeTask = Task { try await callback.receive(expectedState: "expected-state", timeout: 5) }
        let url = URL(string: "http://127.0.0.1:\(callback.port)/?state=expected-state&code=test-code")!
        let (_, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        let code = try await codeTask.value
        XCTAssertEqual(code, "test-code")
    }

    func testGmailMetadataProducesLocalPreview() throws {
        let json = """
        {
          "id":"m1", "threadId":"t1", "labelIds":["INBOX","CATEGORY_PROMOTIONS"],
          "snippet":"A short preview", "internalDate":"1700000000000",
          "sizeEstimate":12500000,
          "payload":{"headers":[
            {"name":"From","value":"Offers <news@example.com>"},
            {"name":"Subject","value":"Weekend sale"},
            {"name":"List-Unsubscribe","value":"<mailto:leave@example.com>"},
            {"name":"List-ID","value":"Shop news <Offers.Shop.Example>"}
          ]}
        }
        """
        let metadata = try JSONDecoder().decode(GmailMetadata.self, from: Data(json.utf8))
        let mail = metadata.mailMessage(account: "user@gmail.com")
        XCTAssertEqual(mail.senderAddress, "news@example.com")
        XCTAssertEqual(mail.subject, "Weekend sale")
        XCTAssertTrue(mail.listUnsubscribe)
        XCTAssertEqual(mail.mailingListID, "offers.shop.example")
        XCTAssertEqual(mail.sizeEstimate, 12_500_000)
        XCTAssertEqual(mail.date.timeIntervalSince1970, 1_700_000_000)
    }
}
