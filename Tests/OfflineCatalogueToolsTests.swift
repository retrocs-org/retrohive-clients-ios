import CoreGraphics
import XCTest
@testable import RetroHive

final class OfflineCatalogueToolsTests: XCTestCase {
    func testOfflineMatchesPreserveDuplicateBarcodesAndInstanceScoping() throws {
        let root = try XCTUnwrap(URL(string: "https://example.com/api/v1"))
        let foreign = try XCTUnwrap(URL(string: "https://other.example.com/api/v1"))
        let items = try JSONDecoder().decode([Item].self, from: Data("""
            [{"id":1,"title":"First","barcode":"024"},{"id":2,"title":"Second","barcode":"024"}]
            """.utf8))
        let download = OfflineShelf(downloaded: .now, expected: [items[0]], catalogue: items, loanIDs: [2])
        XCTAssertEqual(download.matches("024", root: root).map(\.id), [1, 2])
        XCTAssertEqual(download.matches(CatalogueLabel.item(2).code(for: root), root: root).map(\.id), [2])
        XCTAssertTrue(download.matches(CatalogueLabel.item(2).code(for: foreign), root: root).isEmpty)
        XCTAssertNil(download.redactedLoans[2]?.borrower)
    }

    func testCompletedCheckComparisonFindsThreeKindsOfChange() throws {
        let items = try JSONDecoder().decode([Item].self, from: Data("""
            [{"id":1,"title":"Newly missing"},{"id":2,"title":"Found again"},{"id":3,"title":"Misplaced"}]
            """.utf8))
        let rows = items.map(CompletedShelfCheck.Entry.init)
        let previous = CompletedShelfCheck(started: .distantPast, finished: .distantPast, locationID: 1,
                                           locationName: "Shelf", missing: [rows[1]], accounted: [rows[0]],
                                           misplaced: [rows[2]], loaned: [], changed: [], unmatched: [], offline: false)
        let current = CompletedShelfCheck(started: .now, finished: .now, locationID: 1,
                                          locationName: "Shelf", missing: [rows[0]], accounted: [rows[1]],
                                          misplaced: [rows[2]], loaned: [], changed: [], unmatched: [], offline: true)
        let diff = current.compare(to: previous)
        XCTAssertEqual(diff.newlyMissing.map(\.id), [1])
        XCTAssertEqual(diff.foundAgain.map(\.id), [2])
        XCTAssertEqual(diff.repeatedlyMisplaced.map(\.id), [3])
    }

    @MainActor
    func testPartiallyUsedLabelSheetStartsANewPageAtTheEndOfStock() throws {
        let label = CatalogueLabelArtwork(code: "TEST", title: "Test", subtitle: "Shelf")
        let data = try XCTUnwrap(CatalogueLabelSheet.pdf(labels: [label, label], paper: .a4, stock: .address, start: 30))
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdf.numberOfPages, 2)
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox), LabelPaper.letter.bounds)
    }

    @MainActor
    func testLoanReminderUsesTheLocalDueDateAndHandlesPastReminders() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        let now = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 12, day: 1)))
        let expected = calendar.date(from: .init(year: 2026, month: 12, day: 4, hour: 9))
        XCTAssertEqual(LoanReminders.fireDate(dueOn: "2026-12-05", daysBefore: 1, now: now, calendar: calendar), expected)
        XCTAssertEqual(LoanReminders.fireDate(dueOn: "2026-11-25", daysBefore: 1, now: now, calendar: calendar),
                       now.addingTimeInterval(5))
    }

    func testSavedViewRetainsItsCombinedFilters() throws {
        let view = SavedCatalogueView(id: UUID(), name: "Unboxed shelf", search: "Amiga", everywhere: false,
                                     listFilter: "shelf", platform: "amiga", missingParts: true, sort: .title,
                                     locationID: 23, condition: .good, unboxed: true)
        let restored = try JSONDecoder().decode(SavedCatalogueView.self, from: JSONEncoder().encode(view))
        XCTAssertEqual(restored.locationID, 23)
        XCTAssertEqual(restored.condition, .good)
        XCTAssertTrue(restored.missingParts && restored.unboxed)
        XCTAssertEqual(restored.platform, "amiga")
    }
}
