import SwiftUI

struct LibraryActivityView: View {
    private struct Filters: Equatable {
        var item = ""
        var actor = ""
        var kind = ""
        var batch = ""
    }

    let scope: CatalogScope
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var filters = Filters()
    @State private var applied = Filters()
    @State private var entries: [ItemActivity] = []
    @State private var batchEntries: [ItemActivity]?
    @State private var locations: [Location] = []
    @State private var busy = false
    @State private var hasMore = false
    @State private var loaded = false
    @State private var confirmingUndo = false
    @State private var problem: String?
    @State private var undoReport: [String] = []

    var body: some View {
        List {
            if let batchEntries {
                Section("Past batch") {
                    Text("\(batchEntries.count) changes")
                    Button("Back to feed") { self.batchEntries = nil; undoReport = [] }
                    if batchEntries.contains(where: \.canUndo) {
                        Button("Undo eligible batch changes") { confirmingUndo = true }
                    }
                }
            } else {
                Section("Filters") {
                    TextField("Item title, catalogue number, or #ID", text: $filters.item)
                    TextField("Person", text: $filters.actor)
                    Picker("Change type", selection: $filters.kind) {
                        Text("All changes").tag("")
                        Text("Edits").tag("edit")
                        Text("Checklists").tag("checklist")
                        Text("Loans").tag("loan")
                        Text("Returns").tag("return")
                        Text("Due date changes").tag("loan_due")
                        Text("Undo").tag("undo")
                    }
                    TextField("Batch ID", text: $filters.batch).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Apply filters") { Task { await load(reset: true, filters: filters) } }
                }
            }
            if let problem { Text(problem) }
            if !undoReport.isEmpty {
                Section("Undo results") {
                    ForEach(undoReport.indices, id: \.self) { Text(undoReport[$0]) }
                }
            }
            let shown = batchEntries ?? entries
            if shown.isEmpty && loaded && problem == nil { Text("No matching activity.") }
            ForEach(shown) { event in
                Section {
                    Text(event.itemTitle ?? "Item #\(event.itemId ?? 0)").font(.headline)
                    Text(event.title + " · " + (event.actor ?? "Unknown actor") + " · " + event.occurredAt)
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(event.fields, id: \.self) { Text(event.description(for: $0, locations: locations)) }
                    if event.undone { Label("Undone", systemImage: "arrow.uturn.backward") }
                    if batchEntries == nil, let batch = event.batchId {
                        Button("Open batch") { Task { await openBatch(batch) } }
                    }
                }
            }
            if batchEntries == nil && hasMore {
                Button("Show older activity") { Task { await load(reset: false, filters: applied) } }
            }
            if busy { ProgressView() }
        }
        .disabled(busy)
        .navigationTitle("Library activity")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(busy) }
        }
        .interactiveDismissDisabled(busy)
        .task {
            await load(reset: true, filters: applied)
            if let client = session.client, scope == session.catalogScope {
                locations = (try? await client.locations(libraryID: scope.library)) ?? []
            }
        }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
        .confirmationDialog("Undo eligible changes in this batch?", isPresented: $confirmingUndo) {
            Button("Undo eligible changes") { Task { await undoBatch() } }
        } message: {
            Text("Each change is checked separately. Later edits to the same fields will be preserved.")
        }
    }

    private func load(reset: Bool, filters: Filters) async {
        guard let client = session.client, scope == session.catalogScope, !busy else { return }
        let batchText = filters.batch.trimmingCharacters(in: .whitespacesAndNewlines)
        let batch = UUID(uuidString: batchText)
        guard batchText.isEmpty || batch != nil else {
            problem = "Enter a valid batch ID."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let page = try await client.libraryActivity(libraryID: scope.library, item: filters.item, actor: filters.actor,
                                                       kind: filters.kind, batch: batch, before: reset ? nil : entries.last?.id)
            if reset { entries = page; applied = filters } else { entries += page }
            hasMore = page.count == 50
            loaded = true
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func openBatch(_ batch: UUID) async {
        guard let client = session.client, scope == session.catalogScope, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            var rows: [ItemActivity] = []
            var cursor: Int?
            while scope == session.catalogScope && !Task.isCancelled {
                let page = try await client.libraryActivity(libraryID: scope.library, batch: batch, before: cursor)
                rows += page
                if page.count < 50 { break }
                cursor = page.last?.id
            }
            guard scope == session.catalogScope, !Task.isCancelled else { return }
            batchEntries = rows
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func undoBatch() async {
        guard let client = session.client, scope == session.catalogScope, !busy,
              let rows = batchEntries, let batch = rows.first?.batchId else { return }
        busy = true
        undoReport = []
        for event in rows where event.canUndo {
            guard scope == session.catalogScope else { break }
            guard let itemID = event.itemId else { continue }
            let title = event.itemTitle ?? "Item #\(itemID)"
            do {
                _ = try await client.undoActivity(itemID: itemID, eventID: event.id)
                undoReport.append("\(title): undone")
            } catch {
                undoReport.append("\(title): \(error.localizedDescription)")
            }
        }
        busy = false
        await load(reset: true, filters: applied)
        await openBatch(batch)
    }
}
