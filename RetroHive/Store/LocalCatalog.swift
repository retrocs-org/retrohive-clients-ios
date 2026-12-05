import Foundation

struct CatalogScope: Equatable, Identifiable {
    let account: UUID
    let library: Int
    var id: String { "\(account.uuidString)-\(library)" }

    private static func folder(_ account: UUID, cache: Bool) -> URL {
        let base = cache ? URL.cachesDirectory : URL.applicationSupportDirectory
        return base.appending(path: "RetroHive/\(account.uuidString)", directoryHint: .isDirectory)
    }

    private func file(_ name: String, cache: Bool) -> URL {
        Self.folder(account, cache: cache).appending(path: "\(library)-\(name).json")
    }

    func read<T: Decodable>(_ type: T.Type, _ name: String, cache: Bool = false) -> T? {
        guard let data = try? Data(contentsOf: file(name, cache: cache)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func write<T: Encodable>(_ value: T, _ name: String, cache: Bool = false) throws {
        let url = file(name, cache: cache)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func remove(_ name: String) throws {
        do {
            try FileManager.default.removeItem(at: file(name, cache: false))
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            // Already removed.
        }
    }

    static func clearCache(for account: UUID) {
        try? FileManager.default.removeItem(at: folder(account, cache: true))
    }
}

struct CatalogSnapshot<Value: Codable>: Codable {
    let value: Value
    let refreshed: Date
}

struct CatalogDraft: Codable, Equatable {
    struct Photo: Codable, Equatable, Identifiable {
        let id: UUID
        let data: Data
        var filename: String { "retrohive-\(id.uuidString).jpg" }
    }

    var title = ""
    var barcode = ""
    var platformID: Int?
    var categoryID: Int?
    var condition: Condition = .unknown
    var status: Status = .owned
    var locationID: Int?
    var notes = ""
    var photos: [Photo] = []
    var creationUnconfirmed = false
    var creationKey: UUID?
    var keyedPhoto: UUID?
    var created: Item?
    var unconfirmedPhoto: UUID?
    var photoIDsBeforeUpload: Set<Int>?

    var hasRequiredFields: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            platformID != nil && categoryID != nil
    }

    static func key(domain: Domain, barcode: String?) -> String {
        let base = "draft-\(domain.rawValue)"
        guard let barcode else { return base }
        return base + "-" + barcode.utf8.map { String(format: "%02x", $0) }.joined()
    }

    func matches(_ item: Item) -> Bool {
        item.title == title.trimmingCharacters(in: .whitespacesAndNewlines) &&
        item.platform?.id == platformID && item.category?.id == categoryID &&
        (barcode.isEmpty || item.barcode == barcode.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct BatchDefaults: Codable {
    var platformID: Int?
    var categoryID: Int?
    var locationID: Int?
    var condition: Condition = .unknown

    func apply(to draft: inout CatalogDraft) {
        draft.platformID = platformID
        draft.categoryID = categoryID
        draft.locationID = locationID
        draft.condition = condition
    }
}

func savedCatalogueSearch(_ items: [Item], query: String) -> [Item] {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return items }
    return items.filter {
        $0.title.localizedStandardContains(query) ||
        $0.barcode?.localizedStandardContains(query) == true
    }
}
