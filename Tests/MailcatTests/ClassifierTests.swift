import Foundation
import XCTest
@testable import Mailcat

final class ClassifierTests: XCTestCase {
    private let old = Date(timeIntervalSince1970: 1_700_000_000)
    private let now = Date(timeIntervalSince1970: 1_710_000_000)

    private func message(subject: String = "Sale", from: String = "Shop <news@shop.example>",
                         labels: Set<String> = ["CATEGORY_PROMOTIONS"],
                         unsubscribe: Bool = false) -> MailMessage {
        MailMessage(account: "me@example.com", gmailID: "1", threadID: "thread",
                    from: from, subject: subject, snippet: "", date: old,
                    labelIDs: labels, listUnsubscribe: unsubscribe)
    }

    func testOlderPromotionIsSuggestedButTransactionalMailIsProtected() {
        let promotion = MailClassifier.assess(message(), preferences: SortPreferences(),
                                              reviewLabelID: nil, keepLabelID: nil,
                                              conversationSize: 1, now: now)
        let receipt = MailClassifier.assess(message(subject: "Your order receipt"),
                                            preferences: SortPreferences(), reviewLabelID: nil,
                                            keepLabelID: nil, conversationSize: 1, now: now)
        XCTAssertEqual(promotion.kind, .suggested)
        XCTAssertEqual(receipt.kind, .protected)
    }

    func testOlderMailingListIDIsSuggestedWithoutUnsubscribeHeader() {
        var item = message(subject: "Weekly roundup", labels: [])
        item.mailingListID = "weekly.example"
        let assessment = MailClassifier.assess(item, preferences: SortPreferences(),
                                               reviewLabelID: nil, keepLabelID: nil,
                                               conversationSize: 1, now: now)
        XCTAssertEqual(assessment.kind, .suggested)
        XCTAssertEqual(assessment.reason, "Older mailing-list message")
    }

    func testConversationAndStarredMailAreProtected() {
        let conversation = MailClassifier.assess(message(), preferences: SortPreferences(),
                                                 reviewLabelID: nil, keepLabelID: nil,
                                                 conversationSize: 2, now: now)
        let starred = MailClassifier.assess(message(labels: ["STARRED", "CATEGORY_PROMOTIONS"]),
                                            preferences: SortPreferences(), reviewLabelID: nil,
                                            keepLabelID: nil, conversationSize: 1, now: now)
        XCTAssertEqual(conversation.kind, .protected)
        XCTAssertEqual(starred.kind, .protected)
    }

    func testKeepRuleTakesPriorityOverReviewRule() {
        let preferences = SortPreferences(keepSenders: ["@shop.example"],
                                          reviewSenders: ["shop.example"], minimumAgeDays: 0)
        let assessment = MailClassifier.assess(message(), preferences: preferences,
                                               reviewLabelID: nil, keepLabelID: nil,
                                               conversationSize: 1, now: now)
        XCTAssertEqual(assessment.kind, .protected)
    }

    func testReviewAndKeepLabelsPersistAcrossRescans() {
        let reviewed = MailClassifier.assess(message(labels: ["review", "CATEGORY_PROMOTIONS"]),
                                             preferences: SortPreferences(), reviewLabelID: "review",
                                             keepLabelID: "keep", conversationSize: 1, now: now)
        let kept = MailClassifier.assess(message(labels: ["review", "keep"]),
                                         preferences: SortPreferences(), reviewLabelID: "review",
                                         keepLabelID: "keep", conversationSize: 1, now: now)
        XCTAssertEqual(reviewed.kind, .staged)
        XCTAssertEqual(reviewed.reason, "Older promotion")
        XCTAssertEqual(kept.kind, .kept)
    }

    func testReviewedMessageKeepsItsOriginalSafetyReason() {
        let reviewedReceipt = MailClassifier.assess(message(subject: "Your order receipt", labels: ["review", "CATEGORY_PROMOTIONS"]),
                                                    preferences: SortPreferences(), reviewLabelID: "review",
                                                    keepLabelID: nil, conversationSize: 1, now: now)
        XCTAssertEqual(reviewedReceipt.kind, .staged)
        XCTAssertEqual(reviewedReceipt.reason, "Possible receipt, account, or personal record")
    }

    func testGmailCategoryFiltersUseSystemLabelsWithoutChangingProtection() {
        let promotion = message(labels: ["CATEGORY_PROMOTIONS"])
        let social = message(labels: ["CATEGORY_SOCIAL"])
        let update = message(subject: "Your payment receipt", labels: ["CATEGORY_UPDATES"])

        XCTAssertTrue(GmailCategoryFilter.promotions.includes(promotion))
        XCTAssertFalse(GmailCategoryFilter.promotions.includes(social))
        XCTAssertTrue(GmailCategoryFilter.social.includes(social))
        XCTAssertTrue(GmailCategoryFilter.updates.includes(update))
        XCTAssertTrue(GmailCategoryFilter.all.includes(update))
        XCTAssertEqual(MailClassifier.assess(update, preferences: SortPreferences(),
                                            reviewLabelID: nil, keepLabelID: nil,
                                            conversationSize: 1, now: now).kind, .protected)
    }
}
