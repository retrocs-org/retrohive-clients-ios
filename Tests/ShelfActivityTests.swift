import XCTest
@testable import RetroHive

final class ShelfActivityTests: XCTestCase {
    func testShelfCheckSeparatesMissingLoanedAndMisplacedEntries() throws {
        let items = try JSONDecoder().decode([Item].self, from: Data("""
            [
                {"id":1,"title":"Found"},
                {"id":2,"title":"Missing"},
                {"id":3,"title":"Loaned"},
                {"id":4,"title":"Wrong shelf"},
                {"id":5,"title":"Read-only"}
            ]
            """.utf8))
        let loan = ItemLoan(itemId: 3, borrower: "Alex", dueOn: nil, lentAt: "2026-12-05")
        let review = ShelfReconciliation(expected: Array(items.prefix(3)),
                                         scanned: [items[0], items[3], items[4]], loans: [3: loan])
        XCTAssertEqual(review.accounted.map(\.id), [1])
        XCTAssertEqual(review.missing.map(\.id), [2])
        XCTAssertEqual(review.onLoan.map(\.id), [3])
        XCTAssertEqual(review.misplaced.map(\.id), [4, 5])
    }

    func testMovePlanSkipsReadOnlyEntriesActiveLoansAndMatchingLocation() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let items = try decoder.decode([Item].self, from: Data("""
            [
                {"id":1,"title":"At destination","can_edit":true,"location":{"id":9}},
                {"id":2,"title":"Loaned","can_edit":true,"location":{"id":8}},
                {"id":3,"title":"Read-only","can_edit":false},
                {"id":4,"title":"To move","can_edit":true}
            ]
            """.utf8))
        let loan = ItemLoan(itemId: 2, borrower: "Alex", dueOn: nil, lentAt: "2026-12-05")
        let review = ShelfReconciliation(expected: [items[0]], scanned: items, loans: [2: loan])
        XCTAssertEqual(review.eligibleMoves(to: 9, checkingShelf: true).map(\.id), [4])
        XCTAssertEqual(review.eligibleMoves(to: 9, checkingShelf: false).map(\.id), [4])
    }

    func testActivityDecodesNullableLoanAndBatchAndShowsLocationChange() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(ItemActivity.self, from: Data("""
            {"id":9,"actor":"Alex","kind":"edit","occurred_at":"2026-12-05 03:00:00",
             "batch_id":"082ab737-07be-4631-889e-f67750a43cc4","fields":["location_id"],
             "before":{"location_id":null},"after":{"location_id":12},"can_undo":true,"undone":false}
            """.utf8))
        XCTAssertNotNil(event.batchId)
        XCTAssertTrue(event.canUndo)
        XCTAssertEqual(event.description(for: "location_id", locations: []), "Location: No location → #12")

        let loan = try decoder.decode(Envelope<ItemLoan?>.self, from: Data(#"{"data":null}"#.utf8))
        XCTAssertNil(loan.data)
    }
}
