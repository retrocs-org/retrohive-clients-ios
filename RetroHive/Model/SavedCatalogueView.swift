import Foundation

struct SavedCatalogueView: Codable, Identifiable {
    let id: UUID
    let name: String
    let search: String
    let everywhere: Bool
    let listFilter: String
    let platform: String?
    let missingParts: Bool
    let sort: SortOrder
    let locationID: Int?
    let condition: Condition?
    let unboxed: Bool
}
