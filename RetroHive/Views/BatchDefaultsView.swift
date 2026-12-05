import SwiftUI

struct BatchDefaultsView: View {
    let domain: Domain
    let scope: CatalogScope
    @State var defaults: BatchDefaults
    let onSave: (BatchDefaults) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var platforms: [Platform] = []
    @State private var categories: [Category] = []
    @State private var locations: [Location] = []
    @State private var loading = true
    @State private var problem: String?

    private var branches: [Category] { categories.filter { $0.platformId == defaults.platformID } }

    var body: some View {
        Form {
            Section {
                Picker("Platform", selection: Binding(
                    get: { defaults.platformID },
                    set: { id in
                        defaults.platformID = id
                        defaults.categoryID = nil
                    }
                )) {
                    Text("Choose per item").tag(Int?.none)
                    ForEach(platforms) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Category", selection: $defaults.categoryID) {
                    Text("Choose per item").tag(Int?.none)
                    ForEach(branches) { Text($0.label).tag(Optional($0.id)) }
                }
                .disabled(defaults.platformID == nil)
                Picker("Location", selection: $defaults.locationID) {
                    Text("Choose per item").tag(Int?.none)
                    ForEach(locations) { Text($0.label).tag(Optional($0.id)) }
                }
                Picker("Condition", selection: $defaults.condition) {
                    ForEach(Condition.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                Text("These defaults apply when opening a new item from the queue. You can override them per item.")
            }
            .disabled(loading || problem != nil)
            if loading { ProgressView() }
            if let problem {
                Section {
                    Text(problem)
                    Button("Try again") { Task { await load() } }
                }
            }
        }
        .navigationTitle("Batch defaults")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { onSave(defaults) }.disabled(loading || problem != nil)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = session.client, scope == session.catalogScope else { return }
        loading = true
        problem = nil
        defer { loading = false }
        do {
            async let machines = client.platforms(domain: domain, libraryID: scope.library)
            async let leaves = client.categories(domain: domain, libraryID: scope.library)
            async let places = client.locations(libraryID: scope.library)
            let result = try await (machines, leaves, places)
            guard !Task.isCancelled, scope == session.catalogScope else { return }
            (platforms, categories, locations) = result
            if !platforms.contains(where: { $0.id == defaults.platformID }) { defaults.platformID = nil }
            if !branches.contains(where: { $0.id == defaults.categoryID }) { defaults.categoryID = nil }
            if !locations.contains(where: { $0.id == defaults.locationID }) { defaults.locationID = nil }
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}
