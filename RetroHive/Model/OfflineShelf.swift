import Foundation

struct OfflineShelf: Codable {
    static func key(_ id: Int) -> String { "offline-shelf-\(id)" }
    let downloaded: Date
    let expected: [Item]
    let catalogue: [Item]
    let loanIDs: Set<Int>

    func matches(_ code: String, root: URL) -> [Item] {
        if CatalogueLabel.hasPrefix(code) {
            guard case let .item(id)? = CatalogueLabel(code: code, root: root) else { return [] }
            return catalogue.filter { $0.id == id }
        }
        return catalogue.filter { $0.barcode == code }
    }

    var redactedLoans: [Int: ItemLoan] {
        Dictionary(uniqueKeysWithValues: loanIDs.map {
            ($0, ItemLoan(itemId: $0, borrower: nil, dueOn: nil, lentAt: ""))
        })
    }
}

struct CompletedShelfCheck: Codable, Identifiable {
    static let key = "completed-shelves"

    struct Entry: Codable, Identifiable {
        let id: Int
        let title: String

        init(_ item: Item) { id = item.id; title = item.title }
    }

    let started: Date
    let finished: Date
    let locationID: Int
    let locationName: String
    let missing: [Entry]
    let accounted: [Entry]
    let misplaced: [Entry]
    let loaned: [Entry]
    let changed: [Entry]
    let unmatched: [String]
    let offline: Bool
    var id: String { "\(locationID)-\(started.timeIntervalSinceReferenceDate)" }

    var uncertainIDs: Set<Int> { Set(changed.map(\.id)) }

    func compare(to previous: Self) -> ShelfCheckDifference {
        let oldMissing = Set(previous.missing.map(\.id))
        let oldMisplaced = Set(previous.misplaced.map(\.id))
        let previousUncertain = previous.uncertainIDs
        let uncertain = uncertainIDs
        let seen = accounted + misplaced
        return ShelfCheckDifference(
            newlyMissing: missing.filter { !oldMissing.contains($0.id) && !previousUncertain.contains($0.id) },
            foundAgain: seen.filter { oldMissing.contains($0.id) && !uncertain.contains($0.id) },
            repeatedlyMisplaced: misplaced.filter { oldMisplaced.contains($0.id) && !uncertain.contains($0.id) }
        )
    }
}

struct ShelfCheckDifference {
    let newlyMissing: [CompletedShelfCheck.Entry]
    let foundAgain: [CompletedShelfCheck.Entry]
    let repeatedlyMisplaced: [CompletedShelfCheck.Entry]
}
