import CryptoKit
import Foundation

struct SetPart: Codable, Equatable, Hashable {
    var label: String
    var present: Bool
}

enum CatalogueLabel: Equatable {
    case item(Int)
    case location(library: Int, id: Int)

    private static let prefix = "RH1:"

    static func hasPrefix(_ code: String) -> Bool { code.hasPrefix(prefix) }

    private static func instanceKey(_ root: URL) -> String {
        var origin = URLComponents(url: root, resolvingAgainstBaseURL: false)
        let scheme = origin?.scheme?.lowercased()
        let host = origin?.host?.lowercased()
        origin?.scheme = scheme
        origin?.host = host
        if origin?.port == 443 && origin?.scheme == "https" { origin?.port = nil }
        origin?.user = nil
        origin?.password = nil
        origin?.query = nil
        origin?.fragment = nil
        let identity = origin?.string ?? root.absoluteString
        return SHA256.hash(data: Data(identity.utf8)).prefix(12)
            .map { String(format: "%02x", $0) }.joined()
    }

    func code(for root: URL) -> String {
        let start = Self.prefix + Self.instanceKey(root)
        switch self {
        case let .item(id): return "\(start):i:\(id)"
        case let .location(library, id): return "\(start):l:\(library):\(id)"
        }
    }

    init?(code: String, root: URL) {
        let fields = code.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count >= 4, fields[0] == "RH1",
              fields[1] == Self.instanceKey(root), let first = Int(fields[3]), first > 0 else { return nil }
        switch (fields[2], fields.count) {
        case ("i", 4): self = .item(first)
        case ("l", 5):
            guard let id = Int(fields[4]), id > 0 else { return nil }
            self = .location(library: first, id: id)
        default: return nil
        }
    }
}

extension BarcodeResult: Identifiable {
    var id: String { barcode }
    var wanted: [Item] { items.filter { $0.status == Status.wishlist.rawValue } }
    var owned: [Item] { items.filter { $0.status == Status.owned.rawValue } }
    var other: [Item] {
        items.filter { $0.status != Status.owned.rawValue && $0.status != Status.wishlist.rawValue }
    }
}

struct BulkEdit {
    enum LocationChange: Hashable {
        case keep, clear, move(Int)
    }

    var location: LocationChange = .keep
    var status: Status?
    var tagText = ""

    var tags: [String] {
        var seen: Set<String> = []
        return tagText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    var isEmpty: Bool { location == .keep && status == nil && tags.isEmpty }

    func preview(_ item: Item, locations: [Location]) -> BulkEditRow {
        var descriptions: [String] = []
        var patch: [String: Any] = [:]
        let previousLocation = item.location?.path ?? item.location?.name ?? "No location"
        switch location {
        case .keep: break
        case .clear where item.location?.id != nil:
            patch["location_id"] = NSNull()
            descriptions.append("Location: \(previousLocation) → No location")
        case let .move(id) where item.location?.id != id:
            patch["location_id"] = id
            let name = locations.first { $0.id == id }?.label ?? "#\(id)"
            descriptions.append("Location: \(previousLocation) → \(name)")
        default: break
        }
        if let status, item.status != status.rawValue {
            patch["status"] = status.rawValue
            let previous = item.status.flatMap(Status.init(rawValue:))?.label ?? "Unknown"
            descriptions.append("Status: \(previous) → \(status.label)")
        }
        let current = item.tags ?? []
        let names = Set(current.map { $0.lowercased() })
        let additions = tags.filter { !names.contains($0.lowercased()) }
        if !additions.isEmpty {
            patch["tags"] = current + additions
            descriptions.append("Add tags: \(additions.joined(separator: ", "))")
        }
        return BulkEditRow(item: item, descriptions: descriptions, patch: patch)
    }
}

struct BulkEditRow: Identifiable {
    var id: Int { item.id }
    let item: Item
    let descriptions: [String]
    let patch: [String: Any]

    var expectedFields: [String: Any] {
        var fields: [String: Any] = [:]
        if let libraryID = item.library?.id { fields["library_id"] = libraryID }
        if patch["location_id"] != nil { fields["location_id"] = item.location?.id as Any? ?? NSNull() }
        if patch["status"] != nil, let status = item.status { fields["status"] = status }
        if patch["tags"] != nil { fields["tags"] = item.tags ?? [] }
        return fields
    }

    func stillMatches(_ current: Item) -> Bool {
        guard current.canEdit == true, current.library?.id == item.library?.id else { return false }
        if patch["location_id"] != nil, current.location?.id != item.location?.id { return false }
        if patch["status"] != nil, current.status != item.status { return false }
        if patch["tags"] != nil, Set(current.tags ?? []) != Set(item.tags ?? []) { return false }
        return true
    }
}
