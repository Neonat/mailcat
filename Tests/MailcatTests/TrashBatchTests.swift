import Foundation
import XCTest
@testable import Mailcat

private actor FakeGmailMessageAccess: GmailMessageAccess {
    let labelsByID: [String: [String]]
    let threadSizesByID: [String: Int]
    private var activeReads = 0
    private var maximumReads = 0
    private var trashedIDs: Set<String> = []

    init(labelsByID: [String: [String]], threadSizesByID: [String: Int] = [:]) {
        self.labelsByID = labelsByID
        self.threadSizesByID = threadSizesByID
    }

    func reviewSafetySnapshot(account: String, threadID: String,
                              messageID: String) async throws -> GmailSafetySnapshot {
        activeReads += 1
        maximumReads = max(maximumReads, activeReads)
        defer { activeReads -= 1 }
        try await Task.sleep(nanoseconds: 20_000_000)
        return GmailSafetySnapshot(labelIDs: Set(labelsByID[messageID] ?? []),
                                   threadMessageCount: threadSizesByID[messageID, default: 1])
    }

    func trash(account: String, id: String) async throws {
        trashedIDs.insert(id)
    }

    func snapshot() -> (maximumReads: Int, trashedIDs: Set<String>) {
        (maximumReads, trashedIDs)
    }
}

final class TrashBatchTests: XCTestCase {
    private func message(_ id: String, subject: String = "Sale") -> MailMessage {
        MailMessage(account: "test@example.com", gmailID: id, threadID: id,
                    from: "Offers <news@example.com>", subject: subject, snippet: "",
                    date: Date(timeIntervalSince1970: 1_700_000_000),
                    labelIDs: ["review", "CATEGORY_PROMOTIONS"], listUnsubscribe: false)
    }

    @MainActor
    func testBatchMovesEligibleMessagesWithBoundedConcurrency() async {
        let items = (0..<9).map { message(String($0)) }
        let fake = FakeGmailMessageAccess(labelsByID: Dictionary(uniqueKeysWithValues:
            items.map { ($0.gmailID, ["review", "CATEGORY_PROMOTIONS"]) }))
        var progress: [Int] = []
        let result = await moveReviewedBatch(
            items, api: fake, reviewLabelID: "review", keepLabelID: "keep",
            preferences: SortPreferences(), maxConcurrent: 4
        ) { progress.append($0) }
        let observed = await fake.snapshot()

        XCTAssertEqual(result.movedIDs, Set(items.map(\.id)))
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(observed.trashedIDs, Set(items.map(\.gmailID)))
        XCTAssertEqual(progress, Array(1...items.count))
        XCTAssertGreaterThan(observed.maximumReads, 1)
        XCTAssertLessThanOrEqual(observed.maximumReads, 4)
    }

    @MainActor
    func testBatchSkipsMessagesWhoseLabelsOrProtectionsChanged() async {
        let items = [message("safe"), message("starred"), message("unreviewed"),
                     message("receipt", subject: "Your order receipt"), message("kept"),
                     message("threaded")]
        let fake = FakeGmailMessageAccess(labelsByID: [
            "safe": ["review", "CATEGORY_PROMOTIONS"],
            "starred": ["review", "STARRED", "CATEGORY_PROMOTIONS"],
            "unreviewed": ["CATEGORY_PROMOTIONS"],
            "receipt": ["review", "CATEGORY_PROMOTIONS"],
            "kept": ["review", "keep", "CATEGORY_PROMOTIONS"],
            "threaded": ["review", "CATEGORY_PROMOTIONS"]
        ], threadSizesByID: ["threaded": 2])
        let result = await moveReviewedBatch(
            items, api: fake, reviewLabelID: "review", keepLabelID: "keep",
            preferences: SortPreferences()
        ) { _ in }
        let observed = await fake.snapshot()

        XCTAssertEqual(result.movedIDs, [items[0].id])
        XCTAssertEqual(observed.trashedIDs, ["safe"])
        XCTAssertEqual(result.failures.count, 5)
    }
}
