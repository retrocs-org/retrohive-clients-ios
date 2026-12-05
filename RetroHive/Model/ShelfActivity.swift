import Foundation

struct ItemLoan: Decodable, Identifiable {
    let itemId: Int
    let borrower: String?
    let dueOn: String?
    let lentAt: String
    var itemTitle: String? = nil
    var canEdit: Bool? = nil
    var id: Int { itemId }

    var overdue: Bool {
        guard let dueOn else { return false }
        return dueOn < Self.localDay(.now)
    }

    static func localDay(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}

struct ItemActivity: Decodable, Identifiable {
    struct Values: Decodable {
        let locationId: Int?
        let locationPosition: String?
        let status: String?
        let condition: String?
        let tags: [String]?
        let parts: [SetPart]?
        let loan: ItemLoan?
    }

    let id: Int
    let actor: String?
    let itemId: Int?
    let itemTitle: String?
    let kind: String
    let occurredAt: String
    let batchId: UUID?
    let fields: [String]
    let before: Values
    let after: Values
    let canUndo: Bool
    let undone: Bool

    var title: String {
        switch kind {
        case "loan": return "Loan recorded"
        case "return": return "Return recorded"
        case "loan_due": return "Loan due date changed"
        case "checklist": return "Checklist changed"
        case "undo": return "Change undone"
        default: return batchId == nil ? "Entry edited" : "Batch edit"
        }
    }

    func description(for field: String, locations: [Location]) -> String {
        func display(_ value: Values) -> String {
            switch field {
            case "location_id":
                guard let id = value.locationId else { return "No location" }
                return locations.first(where: { $0.id == id })?.label ?? "#\(id)"
            case "location_position": return value.locationPosition ?? "No position"
            case "status":
                return value.status.flatMap(Status.init(rawValue:))?.label ?? "Unknown"
            case "condition":
                return value.condition.flatMap(Condition.init(rawValue:))?.label ?? "Unknown"
            case "tags":
                return value.tags?.isEmpty == false ? value.tags?.joined(separator: ", ") ?? "" : "No tags"
            case "parts":
                let parts = value.parts ?? []
                return parts.isEmpty ? "No checklist" : parts.map {
                    "\($0.label) (\($0.present ? "present" : "missing"))"
                }.joined(separator: ", ")
            case "loan":
                return value.loan.map { loan in
                    let name = loan.borrower ?? "On loan"
                    return loan.dueOn.map { "\(name), due \($0)" } ?? name
                } ?? "No active loan"
            default: return "Unknown"
            }
        }
        let title = field == "location_id" ? "Location" : field.replacingOccurrences(of: "_", with: " ").capitalized
        return "\(title): \(display(before)) → \(display(after))"
    }
}

struct ShelfReconciliation {
    let expected: [Item]
    let scanned: [Item]
    let loans: [Int: ItemLoan]

    private var expectedIDs: Set<Int> { Set(expected.map(\.id)) }
    private var scannedIDs: Set<Int> { Set(scanned.map(\.id)) }
    var accounted: [Item] { expected.filter { scannedIDs.contains($0.id) } }
    var missing: [Item] { expected.filter { !scannedIDs.contains($0.id) && loans[$0.id] == nil } }
    var onLoan: [Item] { expected.filter { !scannedIDs.contains($0.id) && loans[$0.id] != nil } }
    var misplaced: [Item] { scanned.filter { !expectedIDs.contains($0.id) } }
    func eligibleMoves(to destination: Int, checkingShelf: Bool) -> [Item] {
        let candidates = checkingShelf ? misplaced : scanned
        return candidates.filter { $0.canEdit == true && $0.location?.id != destination && loans[$0.id] == nil }
    }

}

struct ShelfCheckCheckpoint: Codable {
    static let key = "shelf-check"
    let started: Date
    let locationID: Int
    var expected: [Item]
    var scanned: [Item]
    var loanIDs: Set<Int>
    var unmatched: [String]
    var pendingCode: String?
    var choices: [Item]?
    var reviewing: Bool
    var excluded: Set<Int>

    func changedItems(current: [Item], currentLoanIDs: Set<Int>) -> [Item] {
        let latest = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let original = Dictionary((expected + scanned + (choices ?? [])).map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
        return original.values.filter { item in
            guard let updated = latest[item.id] else { return true }
            return item.location?.id != updated.location?.id ||
                item.locationPosition != updated.locationPosition ||
                item.status != updated.status ||
                loanIDs.contains(item.id) != currentLoanIDs.contains(item.id)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
