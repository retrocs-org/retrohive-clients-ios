import SwiftUI

struct ItemActivityView: View {
    let item: Item
    let client: APIClient
    let allowsChanges: Bool
    let onUndo: (Item) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ItemActivity] = []
    @State private var locations: [Location] = []
    @State private var undoing: ItemActivity?
    @State private var problem: String?
    @State private var busy = false
    @State private var hasMore = false

    var body: some View {
        List {
            if let problem {
                Section {
                    Text(problem)
                    Button("Reload history") { Task { await load(reset: true) } }
                }
            }
            if entries.isEmpty && !busy && problem == nil { Text("No recorded activity.") }
            ForEach(entries) { event in
                Section {
                    Text(event.title).font(.headline)
                    Text([event.actor, event.occurredAt].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(event.fields, id: \.self) { Text(event.description(for: $0, locations: locations)) }
                    if event.undone {
                        Label("Undone", systemImage: "arrow.uturn.backward")
                    } else if event.canUndo && allowsChanges {
                        Button("Undo this change") { undoing = event }
                    }
                }
            }
            if hasMore { Button("Show older activity") { Task { await load(reset: false) } } }
            if busy { ProgressView() }
        }
        .disabled(busy)
        .navigationTitle("Activity history")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(busy) }
        }
        .interactiveDismissDisabled(busy)
        .refreshable { await load(reset: true) }
        .task {
            await load(reset: true)
            if let id = item.library?.id { locations = (try? await client.locations(libraryID: id)) ?? [] }
        }
        .confirmationDialog("Undo this change?", isPresented: Binding(
            get: { undoing != nil }, set: { if !$0 { undoing = nil } }
        ), titleVisibility: .visible, presenting: undoing) { event in
            Button("Undo change") { Task { await undo(event) } }
        } message: { _ in
            Text("Only the fields recorded in this event will be restored.")
        }
    }

    private func load(reset: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let page = try await client.activity(itemID: item.id, before: reset ? nil : entries.last?.id)
            if reset { entries = page } else { entries += page }
            hasMore = page.count == 50
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func undo(_ event: ItemActivity) async {
        guard !busy, allowsChanges else { return }
        busy = true
        do {
            onUndo(try await client.undoActivity(itemID: item.id, eventID: event.id))
            busy = false
            await load(reset: true)
        } catch {
            busy = false
            problem = error.localizedDescription
        }
    }
}

struct ItemLoanView: View {
    let item: Item
    let client: APIClient
    let allowsChanges: Bool
    let onChange: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @State private var loan: ItemLoan?
    @State private var borrower = ""
    @State private var hasDueDate = false
    @State private var dueDate = Date.now
    @State private var busy = true
    @State private var loaded = false
    @State private var returning = false
    @State private var problem: String?

    private var name: String { borrower.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if let loan {
                Section("On loan") {
                    if let borrower = loan.borrower { LabeledContent("Borrower", value: borrower) }
                    LabeledContent("Lent", value: String(loan.lentAt.prefix(10)))
                    if let due = loan.dueOn { LabeledContent(loan.overdue ? "Overdue" : "Due", value: due) }
                    if allowsChanges { Button("Record return") { returning = true }.disabled(busy) }
                }
            } else if loaded {
                if allowsChanges && item.status == Status.owned.rawValue {
                    Section("New loan") {
                        TextField("Borrower name", text: $borrower)
                        Toggle("Set due date", isOn: $hasDueDate)
                        if hasDueDate { DatePicker("Due date", selection: $dueDate, displayedComponents: .date) }
                        Button("Record loan") { Task { await save(borrower: name) } }
                            .disabled(busy || name.isEmpty || name.count > 120)
                    }
                } else {
                    Text("No active loan.")
                }
            }
            if let problem {
                Section {
                    Text(problem)
                    Button("Reload loan") { Task { await load() } }
                }
            }
            if busy { ProgressView() }
        }
        .navigationTitle("Loans and returns")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(busy && loaded) }
        }
        .interactiveDismissDisabled(busy && loaded)
        .task { await load() }
        .confirmationDialog("Record this return?", isPresented: $returning) {
            Button("Record return") { Task { await save(borrower: nil) } }
        }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            loan = try await client.loan(itemID: item.id)
            loaded = true
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func save(borrower: String?) async {
        guard !busy, allowsChanges else { return }
        busy = true
        defer { busy = false }
        do {
            loan = try await client.updateLoan(itemID: item.id, borrower: borrower,
                                                dueOn: borrower != nil && hasDueDate ? ItemLoan.localDay(dueDate) : nil)
            if borrower == nil, let scope = session.catalogScope {
                let loanScope = CatalogScope(account: scope.account, library: item.library?.id ?? scope.library)
                LoanReminders.shared.cancel(scope: loanScope, itemID: item.id)
            }
            self.borrower = ""
            problem = nil
            onChange()
        } catch {
            problem = error.localizedDescription
        }
    }
}
