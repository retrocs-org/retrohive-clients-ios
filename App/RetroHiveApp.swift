import SwiftUI

/// The app itself.
///
/// Separate from the library, and outside the SwiftPM target on purpose: a Swift
/// package cannot produce an iOS app bundle - no Info.plist, no entitlements, no
/// simulator target - so `@main` living in the library made something that
/// compiles and cannot be run. This file belongs to the Xcode app target; the rest
/// is a library it depends on.
@main
struct RetroHiveApp: App {
    @StateObject private var session = Session()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(session)
        }
    }
}
