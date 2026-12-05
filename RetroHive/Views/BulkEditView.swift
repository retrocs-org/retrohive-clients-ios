import SwiftUI

struct BulkEditView: View {
    let scope: CatalogScope
    let items: [Item]
    let recordsActivity: Bool
    let onApplied: ([Item]) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int> = []
    @State private var edit = BulkEdit()
    @State private var locations: [Location] = []
    @State private var locationProblem: String?
    @State private var preview: [BulkEditRow]?
    @State private var preparationIssues: [String] = []
    @State private var result: (updated: [Item], failed: [String])?
    @State private var busy = false
    @State private var activityBatch: UUID?
    @State private var undoResult = false
    @State private var confirmingUndo = false

    var body: some View {
        Form {
            if let result {
                Section {
                    Text("\(result.updated.count) updated · \(result.failed.count) failed")
                    if activityBatch != nil && !result.updated.isEmpty {
                        Button("Undo this batch") { confirmingUndo = true }
                    }
                }
                if !result.updated.isEmpty {
                    Section("Updated") {
                        ForEach(result.updated) { Text($0.title) }
                    }
                }
                if !result.failed.isEmpty {
                    Section("Failed") {
                        ForEach(result.failed.indices, id: \.self) { Text(result.failed[$0]) }
                    }
                }
                if !preparationIssues.isEmpty {
                    Section("Excluded before applying") {
                        ForEach(preparationIssues.indices, id: \.self) { Text(preparationIssues[$0]) }
                    }
                }
            } else if let preview {
                Section("Changes for \(preview.filter { !$0.patch.isEmpty }.count) entries") {
                    ForEach(preview) { row in
                        VStack(alignment: .leading) {
                            Text(row.item.title).font(.headline)
                            if row.descriptions.isEmpty { Text("No change").foregroundStyle(.secondary) }
                            ForEach(row.descriptions, id: \.self) { Text($0).font(.subheadline) }
                        }
                    }
                }
                if !preparationIssues.isEmpty {
                    Section("Excluded from this update") {
                        ForEach(preparationIssues.indices, id: \.self) { Text(preparationIssues[$0]) }
                    }
                }
            } else {
                Section("Changes") {
                    Picker("Location", selection: $edit.location) {
                        Text("Leave unchanged").tag(BulkEdit.LocationChange.keep)
                        Text("Clear location").tag(BulkEdit.LocationChange.clear)
                        ForEach(locations) { Text($0.label).tag(BulkEdit.LocationChange.move($0.id)) }
                    }
                    if let locationProblem {
                        Text(locationProblem)
                        Button("Retry locations") { Task { await loadLocations() } }
                    }
                    Picker("Status", selection: $edit.status) {
                        Text("Leave unchanged").tag(Status?.none)
                        ForEach(Status.allCases) { Text($0.label).tag(Optional($0)) }
                    }
                    TextField("Tags to add, separated by commas", text: $edit.tagText)
                }
                Section("Select from \(items.count) loaded entries") {
                    Button(selected.count == items.count ? "Clear selection" : "Select all") {
                        selected = selected.count == items.count ? [] : Set(items.map(\.id))
                    }
                    ForEach(items) { item in
                        Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { value in
                            if value { selected.insert(item.id) } else { selected.remove(item.id) }
                        })) {
                            VStack(alignment: .leading) {
                                Text(item.title)
                                let place = item.location?.path ?? item.location?.name ?? "No location"
                                Text("\(place) · #\(item.id)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if busy { ProgressView() }
        }
        .disabled(busy)
        .navigationTitle(result == nil ? "Bulk edit" : (undoResult ? "Undo results" : "Bulk edit results"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(result == nil ? (preview == nil ? "Cancel" : "Back") : "Done") {
                    if preview != nil && result == nil { preview = nil } else { dismiss() }
                }
                .disabled(busy)
            }
            if result == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(preview == nil ? "Preview" : "Apply") {
                        Task {
                            if let preview { await apply(preview) } else { await prepare() }
                        }
                    }
                    .disabled(busy || (preview.map { $0.allSatisfy { $0.patch.isEmpty } } ?? (edit.isEmpty || selected.isEmpty)))
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .confirmationDialog("Undo this batch?", isPresented: $confirmingUndo) {
            Button("Undo eligible changes") { Task { await undoBatch() } }
        }
        .task { await loadLocations() }
        .onChange(of: session.catalogScope) { _, _ in
            if !busy { dismiss() }
        }
    }

    private func loadLocations() async {
        guard let client = session.client, scope == session.catalogScope else { return }
        do {
            locations = try await client.locations(libraryID: scope.library)
            locationProblem = nil
        } catch {
            if !Task.isCancelled { locationProblem = error.localizedDescription }
        }
    }

    private func prepare() async {
        guard let client = session.client, scope == session.catalogScope, !busy else { return }
        busy = true
        defer { busy = false }
        var rows: [BulkEditRow] = []
        var issues: [String] = []
        for item in items where selected.contains(item.id) {
            guard scope == session.catalogScope else { break }
            do {
                let current = try await client.item(id: item.id)
                guard current.canEdit == true, current.library?.id == scope.library else {
                    issues.append("\(item.title): This entry is no longer editable in the selected library.")
                    continue
                }
                rows.append(edit.preview(current, locations: locations))
            } catch {
                issues.append("\(item.title): \(error.localizedDescription)")
            }
        }
        preparationIssues = issues
        preview = rows
    }

    private func apply(_ rows: [BulkEditRow]) async {
        guard let client = session.client, !busy else { return }
        busy = true
        defer { busy = false }
        let batch = recordsActivity ? UUID() : nil
        var updated: [Item] = []
        var failed: [String] = []
        for row in rows where !row.patch.isEmpty {
            guard scope == session.catalogScope else {
                failed.append("\(row.item.title): The active library changed.")
                continue
            }
            do {
                let current = try await client.item(id: row.id)
                guard scope == session.catalogScope, row.stillMatches(current) else {
                    failed.append("\(row.item.title): Details changed since preview. Create a new preview to retry.")
                    continue
                }
                var patch = row.patch
                if let batch {
                    patch["activity_batch"] = batch.uuidString
                    patch["expected"] = row.expectedFields
                }
                updated.append(try await client.updateItem(id: row.id, changes: patch))
            } catch {
                failed.append("\(row.item.title): \(error.localizedDescription)")
            }
        }
        activityBatch = batch
        result = (updated, failed)
        if scope == session.catalogScope { onApplied(updated) }
    }
    private func undoBatch() async {
        guard let client = session.client, let activityBatch, let result, !busy else { return }
        busy = true
        defer { busy = false }
        let undone = await undoCatalogueBatch(client: client, items: result.updated, batch: activityBatch) {
            scope == session.catalogScope
        }
        self.result = undone
        self.activityBatch = nil
        undoResult = true
        if scope == session.catalogScope { onApplied(undone.updated) }
    }

}
