import XCTest
import Foundation
@testable import RetroHive

/// Decoding, against JSON captured from a live server.
///
/// These payloads are not invented. They were taken from a running RetroHive at
/// /api/v1/items, trimmed, and pasted here - which is the only way a fixture can
/// disagree with the code. One written from the same understanding as the code
/// always agrees with it and proves nothing.
///
/// The suite shrank with the app: what it used to check about syncing, writing
/// and metadata went with those features. What is left is what a read-only
/// browser has to survive, and the cases worth keeping are the awkward ones -
/// nulls where a field is expected, and fields this app does not know about.
final class DecodingTests: XCTestCase {

    private func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }

    /// A hardware entry, exactly as the server sends it.
    func testItemFromLiveResponse() throws {
        let json = """
        {"id":2,"title":"Amiga 2000","subtitle":null,"sort_title":null,
         "library":{"id":1,"name":"My Private Library","slug":"my-private-library","color":"#cba6f7"},
         "platform":{"id":82,"name":"Amiga","slug":"amiga","color":"#f38ba8"},
         "model":{"id":102,"name":"Amiga 2000","slug":"amiga-2000"},
         "domain":"hardware","kind":"machine","kind_label":"Machine",
         "category":{"id":337,"name":"Computers","slug":"amiga-computers"},
         "developer":{"id":170,"name":"Commodore","slug":"commodore","website":null,"logo":null},
         "publisher":null,"release_year":1987,"release_date":null,
         "condition":"unknown","condition_label":"Not graded",
         "location":{"id":3,"name":"Book Shelf 1","path":"Retroway 22 › Basement › Book Shelf 1"},
         "status":"owned","status_label":"Owned","is_wishlist":false,
         "notes":null,"description":null,"image_count":0,
         "cover":{"thumb":null,"display":null,"source":null},
         "updated_at":"2026-08-02T05:44:25Z","can_edit":true}
        """.data(using: .utf8)!

        let item = try decoder().decode(Item.self, from: json)
        XCTAssertEqual(item.id, 2)
        XCTAssertEqual(item.title, "Amiga 2000")
        XCTAssertEqual(item.platform?.name, "Amiga")
        XCTAssertEqual(item.developer?.name, "Commodore")
        XCTAssertEqual(item.releaseYear, 1987)
        XCTAssertEqual(item.conditionLabel, "Not graded")
        XCTAssertEqual(item.location?.path, "Retroway 22 › Basement › Book Shelf 1")
        // Absent rather than empty: the screen skips a field with no answer, and
        // it can only do that if a null arrives as nil.
        XCTAssertNil(item.subtitle)
        XCTAssertNil(item.publisher)
    }

    /// The server knows far more about an entry than this app reads.
    ///
    /// Every field it does not name has to be ignored rather than refused - an
    /// app that stops decoding because the server grew a column is an app that
    /// breaks on somebody else's release day.
    func testUnknownFieldsAreIgnored() throws {
        let json = """
        {"id":9,"title":"Deluxe Paint IV","something_new":{"deep":[1,2,3]},
         "specs":[{"label":"Processor","value":"68000"}],"copies":4}
        """.data(using: .utf8)!
        let item = try decoder().decode(Item.self, from: json)
        XCTAssertEqual(item.title, "Deluxe Paint IV")
    }

    /// The envelope, and the pagination the browser reads off it.
    func testEnvelopeAndPaging() throws {
        let json = """
        {"data":[{"id":1,"title":"Turrican"},{"id":2,"title":"Katakis"}],
         "meta":{"page":2,"pages":5,"total":183}}
        """.data(using: .utf8)!
        let envelope = try decoder().decode(Envelope<[Item]>.self, from: json)
        XCTAssertEqual(envelope.data.count, 2)
        XCTAssertEqual(envelope.meta?.pages, 5)
        XCTAssertEqual(envelope.meta?.total, 183)
    }

    /// A response with no meta at all still decodes.
    ///
    /// `GET /libraries` sends none, and an optional that is not optional enough
    /// fails the whole call.
    func testEnvelopeWithoutMeta() throws {
        let json = """
        {"data":[{"id":1,"name":"My Private Library","slug":"my-private-library"}]}
        """.data(using: .utf8)!
        let envelope = try decoder().decode(Envelope<[Library]>.self, from: json)
        XCTAssertEqual(envelope.data.first?.name, "My Private Library")
        XCTAssertNil(envelope.meta)
    }

    /// What a sign-in answers with.
    func testLoginResponse() throws {
        let json = """
        {"data":{"token":"abc123","token_id":7,"token_type":"Bearer","scope":"read",
                 "expires_at":null,
                 "user":{"id":1,"username":"frossmant","display_name":"Tommy",
                         "role":"admin","is_admin":true,"can_edit":true,"libraries":[]}}}
        """.data(using: .utf8)!
        let envelope = try decoder().decode(Envelope<LoginResponse>.self, from: json)
        XCTAssertEqual(envelope.data.token, "abc123")
        XCTAssertEqual(envelope.data.user.name, "Tommy")
    }

    /// An account with no display name falls back to the username.
    func testDisplayNameFallback() throws {
        let json = """
        {"id":2,"username":"retroadm","display_name":null,"is_admin":false}
        """.data(using: .utf8)!
        let user = try decoder().decode(LoginResponse.User.self, from: json)
        XCTAssertEqual(user.name, "retroadm")
    }

    /// The server's own refusal, which the screens show rather than translate.
    func testErrorBody() throws {
        let json = """
        {"error":{"code":"invalid_credentials",
                  "message":"That username and password do not match."}}
        """.data(using: .utf8)!
        let body = try decoder().decode(APIErrorBody.self, from: json)
        XCTAssertEqual(body.error.message, "That username and password do not match.")
    }

    /// A stock cover is told apart from a photograph.
    func testStockCoverIsMarked() throws {
        let json = """
        {"id":3,"title":"Katakis",
         "cover":{"thumb":"https://x/t.webp","display":"https://x/d.webp","source":"stock"}}
        """.data(using: .utf8)!
        let item = try decoder().decode(Item.self, from: json)
        XCTAssertTrue(item.cover?.isStock == true)
    }

    func testOwnPhotoIsNotMarkedStock() throws {
        let json = """
        {"id":4,"title":"Turrican",
         "cover":{"thumb":"https://x/t.jpg","display":"https://x/d.jpg","source":"photo"}}
        """.data(using: .utf8)!
        let item = try decoder().decode(Item.self, from: json)
        XCTAssertFalse(item.cover?.isStock == true)
    }

    // MARK: - Addresses

    /// What somebody types, turned into the API root.
    func testAddressNormalisation() {
        let cases: [(String, String?)] = [
            ("retrohive.example",              "https://retrohive.example/api/v1"),
            ("https://retrohive.example",      "https://retrohive.example/api/v1"),
            ("https://retrohive.example/",     "https://retrohive.example/api/v1"),
            // Refused now, and deliberately.
            //
            // This asserted that a plain-http address was accepted, and it was -
            // right up until the request, which App Transport Security blocks.
            // What somebody got was "the server did not answer" about an
            // instance that was answering perfectly well. Refusing here is the
            // only place the real reason can be said.
            ("http://192.168.1.10:8080",      nil),
            ("http://retrohive.example",      nil),
            // Somebody who pasted the API address rather than the instance one.
            ("https://retrohive.example/api/v1", "https://retrohive.example/api/v1"),
            ("  retrohive.example  ",          "https://retrohive.example/api/v1"),
            ("",                              nil),
            ("   ",                           nil),
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(APIClient.apiRoot(from: typed)?.absoluteString, expected,
                           "for input \"\(typed)\"")
        }
    }

    /// Whether the lookup is worth offering, per entry.
    ///
    /// Two states that must stay apart: an engine that says no, and an engine
    /// too old to say. The first hides the button; the second offers it, because
    /// not knowing is not a reason to take a control away.
    func testCanLookUpDecodes() throws {
        let json = """
        {"data":{"id":1,"title":"Superfrog","can_value":true,"can_look_up":false}}
        """.data(using: .utf8)!
        let one = try decoder().decode(Envelope<Item>.self, from: json).data
        XCTAssertEqual(one.canLookUp, false)
        XCTAssertNotEqual(one.canLookUp, nil)

        let older = """
        {"data":{"id":1,"title":"Superfrog","can_value":true}}
        """.data(using: .utf8)!
        XCTAssertNil(try decoder().decode(Envelope<Item>.self, from: older).data.canLookUp)
    }

    // MARK: - Which section a platform belongs to

    /// A platform list as the engine sends it, `domains` included.
    ///
    /// Taken from `/api/v1/platforms`, which has carried this field since the
    /// manage screen needed it. This app dropped it on the floor until now, so
    /// the check is that it arrives - a filter reading a field that decodes to
    /// nil narrows nothing and looks exactly like no filter at all.
    func testPlatformDomainsDecode() throws {
        let json = """
        {"data":[
          {"id":82,"name":"Amiga","slug":"amiga","manufacturer":"Commodore",
           "vendor_id":170,"year_introduced":1985,"color":"#f38ba8",
           "description":null,"item_count":41,"domains":["software","hardware"]},
          {"id":91,"name":"Blu-ray","slug":"blu-ray","manufacturer":null,
           "vendor_id":null,"year_introduced":2006,"color":null,
           "description":null,"item_count":12,"domains":["video"]}
        ]}
        """.data(using: .utf8)!
        let envelope = try decoder().decode(Envelope<[Platform]>.self, from: json)
        XCTAssertEqual(envelope.data.first?.domains ?? [], ["software", "hardware"])
        XCTAssertEqual(envelope.data.last?.domains ?? [], ["video"])
    }

    /// The rule the pickers apply, and the two states that must stay apart.
    ///
    /// "Add a movie" offered the C64 because nothing here narrowed the list. It
    /// does now - but a platform that names no section, and one from an engine
    /// that does not send the field at all, both stay offered. Hiding either
    /// would make somebody's own machine vanish from the form with no way to
    /// tell why.
    func testPlatformBelongsToSection() throws {
        let json = """
        {"data":[
          {"id":1,"name":"Amiga","slug":"amiga","domains":["software","hardware"]},
          {"id":2,"name":"Blu-ray","slug":"blu-ray","domains":["video"]},
          {"id":3,"name":"Hand-added","slug":"hand-added","domains":[]},
          {"id":4,"name":"Older engine","slug":"older-engine"}
        ]}
        """.data(using: .utf8)!
        let rows = try decoder().decode(Envelope<[Platform]>.self, from: json).data

        XCTAssertEqual(rows.filter { $0.belongs(to: .video) }.map(\.id), [2, 3, 4])
        XCTAssertEqual(rows.filter { $0.belongs(to: .software) }.map(\.id), [1, 3, 4])
        XCTAssertEqual(rows.filter { $0.belongs(to: .hardware) }.map(\.id), [1, 3, 4])
        // Nothing declares audio, so only the two that decline to say.
        XCTAssertEqual(rows.filter { $0.belongs(to: .audio) }.map(\.id), [3, 4])
    }
}
