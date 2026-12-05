import SwiftUI

struct LibraryLoansView: View {
    private enum Action: Identifiable {
        case extend(ItemLoan), returned(ItemLoan)
        var id: String {
            switch self {
            case let .extend(loan): return "extend-\(loan.id)"
            case let .returned(loan): return "return-\(loan.id)"
            }
        }
        var loan: ItemLoan {
            switch self { case let .extend(loan), let .returned(loan): return loan }
        }
        var isReturn: Bool {
            if case .returned = self { return true }
            return false
        }
    }

    let scope: CatalogScope
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var loans: [ItemLoan] = []
    @State private var action: Action?
    @State private var due = Date.now
    @State private var loaded = false
    @State private var busy = false
    @State private var problem: String?
    @State private var reminderRevision = 0

    private var soon: String {
        ItemLoan.localDay(Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now)
    }
    private var overdue: [ItemLoan] { loans.filter(\.overdue) }
    private var dueSoon: [ItemLoan] {
        loans.filter { !$0.overdue && ($0.dueOn.map { $0 <= soon } ?? false) }
    }
    private var other: [ItemLoan] {
        loans.filter { !$0.overdue && ($0.dueOn.map { $0 > soon } ?? true) }
    }

    var body: some View {
        List {
            if let problem {
                Section {
                    Text(problem)
                    Button("Reload loans") { Task { await load() } }
                }
            }
            if loaded && loans.isEmpty { Text("No active loans.") }
            loanSection("Overdue", overdue)
            loanSection("Due in the next 7 days", dueSoon)
            loanSection("Other active loans", other)
            if busy { ProgressView() }
        }
        .navigationTitle("Library loans")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.disabled(busy) }
        }
        .interactiveDismissDisabled(busy)
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
        .sheet(item: $action) { selected in
            NavigationStack {
                Form {
                    Text(selected.loan.itemTitle ?? "Item #\(selected.loan.id)")
                    if selected.isReturn {
                        Text("The copy will be removed from active loans.")
                    } else {
                        if let current = selected.loan.dueOn { LabeledContent("Current due date", value: current) }
                        DatePicker("New due date", selection: $due,
                                   in: minimumDate(for: selected.loan)..., displayedComponents: .date)
                    }
                }
                .navigationTitle(selected.isReturn ? "Record return" : "Extend due date")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { action = nil } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(selected.isReturn ? "Record return" : "Save") {
                            action = nil
                            Task { await apply(selected) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func loanSection(_ title: String, _ rows: [ItemLoan]) -> some View {
        if !rows.isEmpty {
            Section("\(title) (\(rows.count))") {
                ForEach(rows) { loan in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(loan.itemTitle ?? "Item #\(loan.id)")
                            Text([loan.borrower, loan.dueOn.map { "Due \($0)" }].compactMap { $0 }
                                .joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if loan.canEdit == true || loan.dueOn != nil {
                            Menu {
                                if loan.canEdit == true {
                                    Button("Record return") { action = .returned(loan) }
                                    Button("Extend due date") {
                                        due = minimumDate(for: loan)
                                        action = .extend(loan)
                                    }
                                }
                                if loan.dueOn != nil {
                                    if LoanReminders.shared.rule(scope: scope, loan: loan) != nil {
                                        Button("Snooze reminder 1 day") { Task { await updateReminder(loan, days: nil) } }
                                        Button("Remove reminder", role: .destructive) {
                                            LoanReminders.shared.cancel(scope: scope, itemID: loan.id)
                                            reminderRevision += 1
                                        }
                                    } else {
                                        Button("Remind me 1 day before") { Task { await updateReminder(loan, days: 1) } }
                                        Button("Remind me 3 days before") { Task { await updateReminder(loan, days: 3) } }
                                    }
                                }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .accessibilityLabel("Loan actions")
                            .id(reminderRevision)
                        }
                    }
                }
            }
            .disabled(busy)
        }
    }

    private func minimumDate(for loan: ItemLoan) -> Date {
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: .now)
        guard let text = loan.dueOn else { return today }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let previous = calendar.date(from: .init(year: parts[0], month: parts[1], day: parts[2])),
              let next = calendar.date(byAdding: .day, value: 1, to: previous) else { return today }
        return max(today, next)
    }

    private func updateReminder(_ loan: ItemLoan, days: Int?) async {
        guard scope == session.catalogScope else { return }
        do {
            if let days { try await LoanReminders.shared.enable(scope: scope, loan: loan, daysBefore: days) }
            else if let rule = LoanReminders.shared.rule(scope: scope, loan: loan) {
                try await LoanReminders.shared.snooze(id: rule.id)
            }
            reminderRevision += 1
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func load() async {
        guard let client = session.client, scope == session.catalogScope, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            loans = try await client.loans(libraryID: scope.library).sorted {
                ($0.dueOn ?? "9999", $0.id) < ($1.dueOn ?? "9999", $1.id)
            }
            await LoanReminders.shared.reconcile(scope: scope, loans: loans)
            reminderRevision += 1
            loaded = true
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func apply(_ action: Action) async {
        guard let client = session.client, scope == session.catalogScope, !busy else { return }
        busy = true
        do {
            try await client.updateReviewedLoan(action.loan, dueOn: action.isReturn ? nil : ItemLoan.localDay(due),
                                                returning: action.isReturn)
            if action.isReturn { LoanReminders.shared.cancel(scope: scope, itemID: action.loan.id) }
            busy = false
            await load()
        } catch {
            busy = false
            problem = error.localizedDescription
        }
    }
}
