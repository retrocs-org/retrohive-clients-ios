import SwiftUI

struct BatchScanView: View {
    private struct Entry: Codable, Identifiable {
        let code: String
        var matches: [Item]?
        var id: String { code }
    }

    let domain: Domain
    let scope: CatalogScope
    let initialStatus: Status
    let onCreated: (Item) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [Entry] = []
    @State private var active: Entry?
    @State private var existing: Item?
    @State private var editingDefaults = false
    @State private var batchDefaults = BatchDefaults()
    @State private var draftRevision = 0
    @State private var code = ""
    @State private var scanning = true
    @State private var cameraProblem: String?
    @State private var problem: String?
    @State private var checking = false

    private var key: String { "batch-\(domain.rawValue)" }

    private var defaultsKey: String { "batch-defaults-\(domain.rawValue)" }

    var body: some View {
        List {
            if scanning {
                Section("Scan barcodes") {
                    if let cameraProblem {
                        Text(cameraProblem)
                    } else {
                        ScannerView(continuous: true, onFound: add, onFailed: { cameraProblem = $0 })
                            .frame(height: 200)
                            .accessibilityLabel("Barcode scanner")
                    }
                    HStack {
                        TextField("Enter a barcode", text: $code)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit { add(code) }
                        Button("Queue") { add(code) }.disabled(code.isEmpty)
                    }
                    Button("Review \(entries.count) queued") { scanning = false }
                        .disabled(entries.isEmpty)
                }
            } else {
                Section {
                    Button("Batch defaults") { editingDefaults = true }
                    Button("Scan more") { scanning = true }
                }
            }
            if let problem {
                Section { Text(problem) }
            }
            Section("Queued barcodes") {
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.code).font(.headline)
                        if scanning {
                            Text(entry.matches.map { $0.isEmpty ? "No catalogue match" : "\($0.count) existing copies" }
                                 ?? "Lookup pending").foregroundStyle(.secondary)
                        } else {
                            Text(reviewStatus(entry)).font(.footnote)
                                .foregroundStyle(.secondary)
                            ForEach(entry.matches ?? []) { match in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(match.title)
                                    Text(matchSummary(match)).font(.caption).foregroundStyle(.secondary)
                                    Button("Open existing") { existing = match }
                                        .buttonStyle(.borderless)
                                }
                            }
                            Button(entry.matches?.isEmpty == false ? "Add another copy…" : "Review and add…") {
                                active = entry
                            }
                            .buttonStyle(.borderless)
                            Button("Skip") { replace(entries.filter { $0.id != entry.id }) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                .onDelete { offsets in
                    var updated = entries
                    updated.remove(atOffsets: offsets)
                    replace(updated)
                }
                .id(draftRevision)
                if entries.contains(where: { $0.matches == nil }) {
                    Button(checking ? "Checking…" : "Check queued barcodes") {
                        Task { await checkQueue() }
                    }
                    .disabled(checking)
                }
            }
        }
        .navigationTitle("Batch scan")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
        .sheet(item: $active, onDismiss: { draftRevision += 1 }) { entry in
            NavigationStack {
                NewItemView(domain: domain, initialStatus: initialStatus, queuedBarcode: entry.code,
                            batchDefaults: batchDefaults, suggestedTitle: suggestedTitle(entry)) { item in
                    replace(entries.filter { $0.id != entry.id })
                    onCreated(item)
                }
            }
            .themedSheet()
        }
        .sheet(item: $existing) { item in
            NavigationStack {
                ItemDetailView(item: item, allowsChanges: false)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { existing = nil } }
                    }
            }
            .themedSheet()
        }
        .sheet(isPresented: $editingDefaults) {
            NavigationStack {
                BatchDefaultsView(domain: domain, scope: scope, defaults: batchDefaults) { defaults in
                    do {
                        try scope.write(defaults, defaultsKey)
                        batchDefaults = defaults
                        editingDefaults = false
                    } catch {
                        problem = error.localizedDescription
                        editingDefaults = false
                    }
                }
            }
            .themedSheet()
        }
        .task {
            batchDefaults = scope.read(BatchDefaults.self, defaultsKey) ?? BatchDefaults()
            entries = scope.read([Entry].self, key) ?? []
            await checkQueue()
        }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
    }

    private func suggestedTitle(_ entry: Entry) -> String? {
        guard let matches = entry.matches, matches.count == 1 else { return nil }
        return matches.first?.title
    }

    private func reviewStatus(_ entry: Entry) -> String {
        if let draft = scope.read(CatalogDraft.self, CatalogDraft.key(domain: domain, barcode: entry.code)) {
            if draft.creationUnconfirmed || draft.created != nil { return "Save needs attention" }
            return draft.hasRequiredFields ? "Ready for review" : "Needs item details"
        }
        if batchDefaults.platformID != nil, batchDefaults.categoryID != nil, suggestedTitle(entry) != nil {
            return "Ready for review"
        }
        return entry.matches == nil ? "Lookup pending" : "Needs item details"
    }

    private func matchSummary(_ item: Item) -> String {
        [item.library?.name ?? "Library unavailable", item.location?.path ?? item.location?.name ?? "No location",
         item.conditionLabel ?? item.condition ?? "Condition unavailable"].joined(separator: " · ")
    }

    private func add(_ rawCode: String) {
        let value = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 100, !entries.contains(where: { $0.code == value }) else { return }
        replace(entries + [Entry(code: value)])
        code = ""
        Task { await checkQueue() }
    }

    private func replace(_ updated: [Entry]) {
        do {
            try scope.write(updated, key)
            entries = updated
        } catch {
            problem = error.localizedDescription
        }
    }

    private func checkQueue() async {
        guard let client = session.client, scope == session.catalogScope, !checking else { return }
        checking = true
        defer { checking = false }
        problem = nil
        while let entry = entries.first(where: { $0.matches == nil }) {
            do {
                let found = try await client.barcode(entry.code)
                guard scope == session.catalogScope, !Task.isCancelled else { return }
                guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { continue }
                var updated = entries
                updated[index].matches = found.items
                replace(updated)
                if entries[index].matches == nil { return }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
                return
            }
        }
    }
}
