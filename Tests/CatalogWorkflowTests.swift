import Security
import XCTest
@testable import RetroHive

final class CatalogWorkflowTests: XCTestCase {
    @MainActor
    func testLibraryResponseFromPreviousServerIsDiscarded() async throws {
        let suite = "CatalogWorkflowTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = Session.Server(id: UUID(), address: "previous.example", accountName: "A", isCurrent: true)
        let next = Session.Server(id: UUID(), address: "next.example", accountName: "B", isCurrent: false)
        try Keychain.store("previous", for: previous.id)
        try Keychain.store("next", for: next.id)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? Keychain.delete(for: previous.id)
            try? Keychain.delete(for: next.id)
            CatalogScope.clearCache(for: previous.id)
            CatalogScope.clearCache(for: next.id)
        }
        defaults.set(try JSONEncoder().encode([previous, next]), forKey: "instance.servers")
        let oldLibraries = try JSONDecoder().decode([Library].self, from: Data(#"[{"id":11,"name":"Old"}]"#.utf8))
        let newLibraries = try JSONDecoder().decode([Library].self, from: Data(#"[{"id":22,"name":"New"}]"#.utf8))
        let started = expectation(description: "Previous server request is suspended")
        var pending: CheckedContinuation<[Library], Never>?
        let session = Session(defaults: defaults) { client in
            if client.token == "next" { return newLibraries }
            return await withCheckedContinuation { continuation in
                pending = continuation
                started.fulfill()
            }
        }
        let oldRequest = Task { await session.loadLibraries() }
        await fulfillment(of: [started], timeout: 3)
        let previousResponse = try XCTUnwrap(pending)
        session.use(next)
        await session.loadLibraries(force: true)
        previousResponse.resume(returning: oldLibraries)
        await oldRequest.value

        XCTAssertEqual(session.libraries.map(\.id), [22])
        XCTAssertEqual(session.libraryID, 22)
    }

    func testFailedKeychainReplacementKeepsTheOriginalToken() throws {
        let id = UUID()
        defer { try? Keychain.delete(for: id) }
        try Keychain.store("original", for: id)
        XCTAssertThrowsError(try Keychain.store("replacement", for: id, update: { _, _ in
            errSecInteractionNotAllowed
        }))
        XCTAssertEqual(try Keychain.read(for: id), "original")
        try Keychain.store("replacement", for: id)
        XCTAssertEqual(try Keychain.read(for: id), "replacement")
    }

    @MainActor
    func testPhotoAPIFailureShowsErrorWithoutSuccessfulRefresh() async {
        var refreshed = false
        var problem: String?
        await PhotosView.applyPhotoChange({
            throw APIClient.Failure.http(403, "Photo deletion denied")
        }, onSuccess: {
            refreshed = true
        }, onFailure: { problem = $0 })

        XCTAssertFalse(refreshed)
        XCTAssertEqual(problem, "Photo deletion denied")
    }

    func testDraftPersistsUnconfirmedSaveAndIsolatesAccountsAndLibraries() throws {
        let scope = CatalogScope(account: UUID(), library: 3)
        let otherLibrary = CatalogScope(account: scope.account, library: 4)
        let otherAccount = CatalogScope(account: UUID(), library: 3)
        let key = "test-draft"
        defer { try? scope.remove(key) }
        var draft = CatalogDraft()
        draft.title = "Boxed copy"
        draft.creationUnconfirmed = true
        draft.photos = [.init(id: UUID(), data: Data([1, 2, 3]))]
        try scope.write(draft, key)

        XCTAssertEqual(scope.read(CatalogDraft.self, key), draft)
        XCTAssertNil(otherLibrary.read(CatalogDraft.self, key))
        XCTAssertNil(otherAccount.read(CatalogDraft.self, key))
        XCTAssertFalse(APIClient.Failure.transport("Timed out").writeWasRejected)
        XCTAssertTrue(APIClient.Failure.http(422, nil).writeWasRejected)
    }

    func testVerifiedAccountKeepsItsDraftIdentityAfterSigningInAgain() {
        let first = Session.Server(id: UUID(), address: "example.com", accountName: "A", isCurrent: true, userID: 1)
        let again = Session.Server(id: UUID(), address: "https://example.com/", accountName: "A", isCurrent: true, userID: 1)
        let otherUser = Session.Server(id: UUID(), address: "example.com", accountName: "A", isCurrent: true, userID: 2)
        XCTAssertEqual(first.catalogAccount, again.catalogAccount)
        XCTAssertNotEqual(first.catalogAccount, otherUser.catalogAccount)
    }

    func testOfflineSnapshotsAreRemovedOnAccountCacheClear() throws {
        let scope = CatalogScope(account: UUID(), library: 3)
        let other = CatalogScope(account: UUID(), library: 3)
        defer { CatalogScope.clearCache(for: other.account) }
        let key = "shelf"
        let item = try JSONDecoder().decode(Item.self, from: Data(#"{"id":3,"title":"Boxed copy"}"#.utf8))
        let now = Date()
        try scope.write(CatalogSnapshot(value: [item], refreshed: now), key, cache: true)
        try other.write(CatalogSnapshot(value: [item], refreshed: now), key, cache: true)
        XCTAssertEqual(scope.read(CatalogSnapshot<[Item]>.self, key, cache: true)?.value, [item])

        CatalogScope.clearCache(for: scope.account)

        XCTAssertNil(scope.read(CatalogSnapshot<[Item]>.self, key, cache: true))
        XCTAssertNotNil(other.read(CatalogSnapshot<[Item]>.self, key, cache: true))
    }
    func testBatchDefaultsSeedAnItemThatCanBeOverridden() {
        var draft = CatalogDraft()
        let defaults = BatchDefaults(platformID: 2, categoryID: 7, locationID: 8, condition: .good)
        defaults.apply(to: &draft)
        XCTAssertFalse(draft.hasRequiredFields)
        draft.title = "Boxed copy"
        draft.locationID = 9
        XCTAssertTrue(draft.hasRequiredFields)
        XCTAssertEqual(draft.condition, .good)
        XCTAssertEqual(draft.categoryID, 7)
        XCTAssertEqual(draft.locationID, 9)
        XCTAssertEqual(defaults.locationID, 8)
    }

    func testOfflineSearchMatchesAccentsAndBarcodes() throws {
        let saved = try JSONDecoder().decode([Item].self, from: Data("""
            [{"id":1,"title":"Pokémon","barcode":"01234567"},{"id":2,"title":"Tetris"}]
            """.utf8))
        XCTAssertEqual(savedCatalogueSearch(saved, query: "pokemon").map(\.id), [1])
        XCTAssertEqual(savedCatalogueSearch(saved, query: " 2345 ").map(\.id), [1])
        XCTAssertEqual(savedCatalogueSearch(saved, query: "missing").map(\.id), [])
    }

    func testDraftPersistsKeysForSafeRetryAfterRelaunch() throws {
        let scope = CatalogScope(account: UUID(), library: 3)
        let key = "test-safe-retry"
        defer { try? scope.remove(key) }
        var pending = CatalogDraft()
        pending.creationKey = UUID()
        pending.creationUnconfirmed = true
        pending.keyedPhoto = UUID()
        try scope.write(pending, key)
        let recovered = try XCTUnwrap(scope.read(CatalogDraft.self, key))
        XCTAssertEqual(recovered.creationKey, pending.creationKey)
        XCTAssertEqual(recovered.keyedPhoto, pending.keyedPhoto)
        XCTAssertTrue(recovered.creationUnconfirmed)
    }

}
