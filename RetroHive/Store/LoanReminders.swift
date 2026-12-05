import Foundation
import UserNotifications

@MainActor
final class LoanReminders {
    static let shared = LoanReminders()
    static let category = "RETROHIVE_LOAN"
    nonisolated static let snooze = "RETROHIVE_LOAN_SNOOZE"
    private let center = UNUserNotificationCenter.current()
    private let storageKey = "retrohive.loan-reminders"

    struct Rule: Codable {
        let account: UUID
        let library: Int
        let item: Int
        let lentAt: String
        var dueOn: String
        var daysBefore: Int
        var snoozedUntil: Date?

        var id: String { "retrohive-loan-\(account.uuidString)-\(library)-\(item)" }
    }

    private var rules: [Rule] {
        get {
            guard let data = UserDefaults.standard.data(forKey: storageKey) else { return [] }
            return (try? JSONDecoder().decode([Rule].self, from: data)) ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: storageKey) }
    }

    func register() {
        let action = UNNotificationAction(identifier: Self.snooze, title: "Snooze 1 day")
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [action],
                                                                  intentIdentifiers: [])])
    }

    func rule(scope: CatalogScope, loan: ItemLoan) -> Rule? {
        rules.first { $0.account == scope.account && $0.library == scope.library && $0.item == loan.id && $0.lentAt == loan.lentAt }
    }

    func enable(scope: CatalogScope, loan: ItemLoan, daysBefore: Int) async throws {
        guard let due = loan.dueOn else { return }
        guard try await center.requestAuthorization(options: [.alert, .sound]) else {
            throw APIClient.Failure.transport("Allow RetroHive notifications in Settings to use loan reminders.")
        }
        let rule = Rule(account: scope.account, library: scope.library, item: loan.id, lentAt: loan.lentAt,
                        dueOn: due, daysBefore: daysBefore)
        try await schedule(rule)
    }

    func snooze(id: String) async throws {
        guard var rule = rules.first(where: { $0.id == id }) else { return }
        rule.snoozedUntil = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now.addingTimeInterval(86400)
        try await schedule(rule)
    }

    func cancel(scope: CatalogScope, itemID: Int) {
        remove(rules.filter { $0.account == scope.account && $0.library == scope.library && $0.item == itemID })
    }

    func cancel(account: UUID) {
        remove(rules.filter { $0.account == account })
    }

    func refresh(account: UUID, client: APIClient, isCurrent: () -> Bool) async {
        let libraries = Set(rules.filter { $0.account == account }.map(\.library))
        for library in libraries {
            guard isCurrent(), !Task.isCancelled else { return }
            let scope = CatalogScope(account: account, library: library)
            do {
                let loans = try await client.loans(libraryID: library)
                guard isCurrent(), !Task.isCancelled else { return }
                await reconcile(scope: scope, loans: loans)
            } catch let failure as APIClient.Failure {
                if case let .http(code, _) = failure, [403, 404].contains(code), isCurrent() {
                    remove(rules.filter { $0.account == account && $0.library == library })
                }
            } catch {}
        }
    }

    func reconcile(scope: CatalogScope, loans: [ItemLoan]) async {
        let byID = Dictionary(loans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for var rule in rules where rule.account == scope.account && rule.library == scope.library {
            guard let loan = byID[rule.item], loan.lentAt == rule.lentAt, let due = loan.dueOn else {
                remove([rule])
                continue
            }
            if due != rule.dueOn {
                rule.dueOn = due
                rule.snoozedUntil = nil
                do { try await schedule(rule) }
                catch { remove([rule]) }
            }
        }
    }

    private func remove(_ targets: [Rule]) {
        let ids = Set(targets.map(\.id))
        center.removePendingNotificationRequests(withIdentifiers: Array(ids))
        center.removeDeliveredNotifications(withIdentifiers: Array(ids))
        rules = rules.filter { !ids.contains($0.id) }
    }

    static func fireDate(dueOn: String, daysBefore: Int, now: Date, calendar: Calendar) -> Date? {
        let parts = dueOn.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let due = calendar.date(from: .init(year: parts[0], month: parts[1], day: parts[2], hour: 9)),
              let fire = calendar.date(byAdding: .day, value: -daysBefore, to: due) else { return nil }
        return max(fire, now.addingTimeInterval(5))
    }

    private func schedule(_ rule: Rule) async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let scheduled = rule.snoozedUntil ?? Self.fireDate(dueOn: rule.dueOn, daysBefore: rule.daysBefore,
                                                                  now: .now, calendar: calendar) else { return }
        let content = UNMutableNotificationContent()
        content.title = "RetroHive loan reminder"
        content.body = "A loan is due \(rule.dueOn). Open Library loans to review it."
        content.sound = .default
        content.categoryIdentifier = Self.category
        let trigger = UNCalendarNotificationTrigger(dateMatching: calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: scheduled), repeats: false)
        try await center.add(UNNotificationRequest(identifier: rule.id, content: content, trigger: trigger))
        center.removeDeliveredNotifications(withIdentifiers: [rule.id])
        rules = rules.filter { $0.id != rule.id } + [rule]
    }
}
