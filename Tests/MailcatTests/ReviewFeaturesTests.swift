import Foundation
import XCTest
@testable import Mailcat

final class ReviewFeaturesTests: XCTestCase {
    private func message(_ id: String, from: String, subject: String,
                         listID: String? = nil, size: Int? = nil) -> MailMessage {
        MailMessage(account: "me@example.com", gmailID: id, threadID: id,
                    from: from, subject: subject, snippet: "",
                    date: Date(timeIntervalSince1970: 1_700_000_000),
                    labelIDs: [], listUnsubscribe: false,
                    mailingListID: listID, sizeEstimate: size)
    }

    func testScanPresetsUseFocusedGmailQueries() {
        for preset in ScanPreset.allCases {
            XCTAssertTrue(preset.query.contains("-in:spam -in:trash"))
        }
        XCTAssertTrue(ScanPreset.olderPromotions.query.contains("category:promotions older_than:1y"))
        XCTAssertTrue(ScanPreset.olderRead.query.contains("is:read older_than:1y"))
        XCTAssertTrue(ScanPreset.largeAttachments.query.contains("has:attachment larger:10M"))
    }

    func testMailingListGroupingSplitsOneSenderAndCombinesOneList() {
        let items = [
            message("1", from: "news@example.com", subject: "Offer", listID: "offers.example"),
            message("2", from: "news@example.com", subject: "Receipt", listID: "orders.example"),
            message("3", from: "other@example.com", subject: "Offer", listID: "offers.example")
        ]
        XCTAssertEqual(ReviewGroups.make(items, by: .sender, largestFirst: false).count, 2)
        let lists = ReviewGroups.make(items, by: .mailingList, largestFirst: false)
        XCTAssertEqual(lists.count, 2)
        XCTAssertEqual(lists.first(where: { $0.title == "offers.example" })?.messageIDs,
                       Set([items[0].id, items[2].id]))
    }

    func testSubjectGroupingAndLargestFirstOrdering() {
        let items = [
            message("1", from: "a@example.com", subject: "Weekly Update", size: 2_000_000),
            message("2", from: "b@example.com", subject: "Re: weekly   update", size: 3_000_000),
            message("3", from: "c@example.com", subject: "Other", size: 4_000_000)
        ]
        let groups = ReviewGroups.make(items, by: .subject, largestFirst: true)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].messageIDs, Set([items[0].id, items[1].id]))
        XCTAssertEqual(groups[0].totalSizeBytes, 5_000_000)
        XCTAssertEqual(groups[1].totalSizeBytes, 4_000_000)
    }
}
