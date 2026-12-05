import CoreGraphics
import CoreImage
import XCTest
@testable import RetroHive

final class CatalogueActionsTests: XCTestCase {
    func testLabelOnlyResolvesOnItsOwnInstance() throws {
        let root = try XCTUnwrap(URL(string: "https://example.com/api/v1"))
        let other = try XCTUnwrap(URL(string: "https://other.example.com/api/v1"))
        let equivalent = try XCTUnwrap(URL(string: "https://EXAMPLE.com:443/api/v1"))
        let item = CatalogueLabel.item(99)
        let location = CatalogueLabel.location(library: 10, id: 20)
        XCTAssertEqual(CatalogueLabel(code: item.code(for: root), root: root), item)
        XCTAssertEqual(CatalogueLabel(code: item.code(for: root), root: equivalent), item)
        XCTAssertEqual(CatalogueLabel(code: location.code(for: root), root: root), location)
        XCTAssertNil(CatalogueLabel(code: location.code(for: root), root: other))
        XCTAssertNil(CatalogueLabel(code: item.code(for: root) + ":extra", root: root))
        XCTAssertNil(CatalogueLabel(code: CatalogueLabel.item(0).code(for: root), root: root))
    }

    @MainActor
    func testPrintedLabelHasExpectedPageSizeAndReadableQRCode() throws {
        let root = try XCTUnwrap(URL(string: "https://example.com/api/v1"))
        let code = CatalogueLabel.item(99).code(for: root)
        let artwork = CatalogueLabelArtwork(code: code, title: "Test entry", subtitle: "Library")
        let data = try XCTUnwrap(artwork.pdf())
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let bounds = page.getBoxRect(.mediaBox)
        XCTAssertEqual(bounds.size, CGSize(width: 288, height: 144))

        let image = try XCTUnwrap(artwork.qrImage()?.cgImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode,
                                               context: CIContext(options: [.useSoftwareRenderer: true]),
                                               options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let decoded = detector.features(in: CIImage(cgImage: image)).compactMap { $0 as? CIQRCodeFeature }
        XCTAssertEqual(decoded.first?.messageString, code)
    }

    func testWantedAndOwnedBarcodeMatchesStaySeparate() throws {
        let data = Data("""
            {"barcode":"0123","found":true,"items":[
                {"id":1,"title":"Wanted copy","status":"wishlist"},
                {"id":2,"title":"Owned copy","status":"owned","condition_label":"Good"},
                {"id":3,"title":"Sold copy","status":"sold"}
            ]}
            """.utf8)
        let result = try JSONDecoder.catalogue.decode(BarcodeResult.self, from: data)
        XCTAssertEqual(result.wanted.map(\.id), [1])
        XCTAssertEqual(result.owned.first?.conditionLabel, "Good")
        XCTAssertEqual(result.other.map(\.id), [3])
    }

    func testBulkPreviewPreservesExistingTagsAndDetectsStaleFields() throws {
        let original = try decodeItem(tags: ["Owned Tag"])
        let edit = BulkEdit(location: .clear, status: .wishlist, tagText: "owned tag, Verify,verify")
        let row = edit.preview(original, locations: [])
        XCTAssertTrue(row.patch["location_id"] is NSNull)
        XCTAssertEqual(row.patch["status"] as? String, "wishlist")
        XCTAssertEqual(row.patch["tags"] as? [String], ["Owned Tag", "Verify"])
        XCTAssertTrue(row.stillMatches(original))
        XCTAssertFalse(row.stillMatches(try decodeItem(tags: ["Changed elsewhere"])))
        XCTAssertTrue(BulkEdit(tagText: "owned tag").preview(original, locations: []).patch.isEmpty)
    }

    private func decodeItem(tags: [String]) throws -> Item {
        let json: [String: Any] = [
            "id": 1, "title": "Original", "can_edit": true, "status": "owned", "tags": tags,
            "library": ["id": 5], "location": ["id": 8, "name": "Shelf"],
        ]
        return try JSONDecoder.catalogue.decode(Item.self, from: JSONSerialization.data(withJSONObject: json))
    }
}

private extension JSONDecoder {
    static var catalogue: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}
