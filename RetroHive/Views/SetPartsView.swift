import SwiftUI

struct SetPartsView: View {
    private struct Row: Identifiable {
        let id = UUID()
        var part: SetPart
    }

    let item: Item
    let client: APIClient
    let canEdit: Bool
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = []
    @State private var original: [SetPart] = []
    @State private var loaded = false
    @State private var busy = true
    @State private var problem: String?
    @State private var confirmingDiscard = false

    private var parts: [SetPart] {
        rows.map { SetPart(label: $0.part.label.trimmingCharacters(in: .whitespacesAndNewlines),
                           present: $0.part.present) }
    }
    private var dirty: Bool { loaded && parts != original }
    private var valid: Bool {
        parts.allSatisfy { !$0.label.isEmpty && $0.label.count <= 80 } &&
        Set(parts.map { $0.label.lowercased() }).count == parts.count
    }

    var body: some View {
        Form {
            if let problem {
                Section {
                    Text(problem)
                    if !loaded { Button("Try again") { Task { await load() } } }
                }
            }
            if loaded {
                Section {
                    if rows.isEmpty {
                        Text("No expected parts recorded.").foregroundStyle(.secondary)
                    }
                    ForEach($rows) { $row in
                        if canEdit {
                            HStack {
                                TextField("Part name", text: $row.part.label)
                                Toggle("Present", isOn: $row.part.present)
                                    .labelsHidden()
                                    .accessibilityLabel("Present: \(row.part.label)")
                            }
                        } else {
                            Label(row.part.label, systemImage: row.part.present ? "checkmark.circle" : "circle")
                                .accessibilityValue(row.part.present ? "Present" : "Missing")
                        }
                    }
                    .onDelete(perform: canEdit ? { rows.remove(atOffsets: $0) } : nil)
                } header: {
                    Text(item.title)
                } footer: {
                    if !rows.isEmpty {
                        let count = rows.filter { $0.part.present }.count
                        Text("\(count) of \(rows.count) parts present")
                    }
                    if !valid { Text("Use a unique name of up to 80 characters for each part.") }
                }
                if canEdit && rows.count < 50 {
                    Section {
                        Button("Add part") { rows.append(Row(part: .init(label: "", present: false))) }
                        if rows.isEmpty {
                            Button("Start with box, media, and manual") {
                                rows = ["Box", "Media", "Manual"].map { Row(part: .init(label: $0, present: false)) }
                            }
                        }
                    }
                }
            }
            if busy { ProgressView() }
        }
        .disabled(busy)
        .navigationTitle("Set completeness")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    if dirty { confirmingDiscard = true } else { dismiss() }
                }
                .disabled(busy && loaded)
            }
            if canEdit {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(!dirty || !valid || busy)
                }
            }
        }
        .interactiveDismissDisabled(dirty)
        .confirmationDialog("Discard checklist changes?", isPresented: $confirmingDiscard) {
            Button("Discard changes", role: .destructive) { dismiss() }
        }
        .task { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        problem = nil
        do {
            original = try await client.setParts(itemID: item.id)
            rows = original.map { Row(part: $0) }
            loaded = true
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func save() async {
        guard canEdit, dirty, valid, !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        do {
            original = try await client.updateSetParts(itemID: item.id, parts: parts)
            onSave()
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}
