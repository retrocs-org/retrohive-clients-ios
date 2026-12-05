import SwiftUI
import UserNotifications

/// The app itself.
///
/// Separate from the library, and outside the SwiftPM target on purpose: a Swift
/// package cannot produce an iOS app bundle - no Info.plist, no entitlements, no
/// simulator target - so `@main` living in the library made something that
/// compiles and cannot be run. This file belongs to the Xcode app target; the rest
/// is a library it depends on.
@main
struct RetroHiveApp: App {
    @UIApplicationDelegateAdaptor(LoanNotificationDelegate.self) private var notifications
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(session)
                .task(id: "\(scenePhase)-\(session.currentServerID?.uuidString ?? "")") {
                    if scenePhase == .active { await session.refreshLoanReminders() }
                }
        }
    }
}

final class LoanNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        LoanReminders.shared.register()
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                             didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == LoanReminders.snooze else { return }
        let id = response.notification.request.identifier
        try? await LoanReminders.shared.snooze(id: id)
    }
}
