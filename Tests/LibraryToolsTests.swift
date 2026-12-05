import CoreGraphics
import XCTest
@testable import RetroHive

final class LibraryToolsTests: XCTestCase {
    func testCheckpointKeepsUnresolvedScanAndDetectsMovedAndLoanedEntries() throws {
        let decoder = JSONDecoder()
        let expected = try decoder.decode([Item].self, from: Data("""
            [{"id":1,"title":"Moved","location":{"id":3}},{"id":2,"title":"Lent","location":{"id":3}},
             {"id":3,"title":"Still in place","location":{"id":3}}]
            """.utf8))
        let current = try decoder.decode([Item].self, from: Data("""
            [{"id":1,"title":"Moved","location":{"id":4}},{"id":2,"title":"Lent","location":{"id":3}},
             {"id":3,"title":"Still in place","location":{"id":3}}]
            """.utf8))
        let scope = CatalogScope(account: UUID(), library: 17)
        let checkpoint = ShelfCheckCheckpoint(started: .now, locationID: 3, expected: expected,
                                              scanned: [expected[2]], loanIDs: [], unmatched: ["xyz"],
                                              pendingCode: "0123", choices: [expected[0], expected[1]],
                                              reviewing: false, excluded: [])
        defer { try? scope.remove(ShelfCheckCheckpoint.key) }
        try scope.write(checkpoint, ShelfCheckCheckpoint.key)
        let reopened = try XCTUnwrap(scope.read(ShelfCheckCheckpoint.self, ShelfCheckCheckpoint.key))
        XCTAssertEqual(reopened.pendingCode, "0123")
        XCTAssertEqual(reopened.choices?.map(\.id), [1, 2])
        XCTAssertEqual(reopened.scanned.map(\.id), [3])
        XCTAssertEqual(Set(reopened.changedItems(current: current, currentLoanIDs: [2]).map(\.id)), [1, 2])
    }

    @MainActor
    func testLabelSheetPaginatesAndUsesSelectedPaper() throws {
        let labels = (1...11).map {
            CatalogueLabelArtwork(code: "label-\($0)", title: "Test", subtitle: "Shelf")
        }
        let data = try XCTUnwrap(CatalogueLabelSheet.pdf(labels: labels, paper: .letter))
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertEqual(pdf.numberOfPages, 2)
        XCTAssertEqual(pdf.page(at: 1)?.getBoxRect(.mediaBox), LabelPaper.letter.bounds)
        XCTAssertNil(CatalogueLabelSheet.pdf(labels: [], paper: .a4))
    }
}
