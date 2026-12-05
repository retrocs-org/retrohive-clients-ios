import SwiftUI

/// Signed in or not, and the four sections when signed in.
/// What the account menu can open.
///
/// One type rather than a flag per screen: `sheet(item:)` takes a value, two of
/// these cannot be true at once, and adding a destination is a case rather than
/// another boolean somebody has to remember to reset.
enum AccountDestination: String, Identifiable {
    case profile, notices, notifications, libraryAccess, tokens
    case appearance, settings, instanceLibraries, instanceUsers, instanceStatistics
    case instanceLogs

    var id: String { rawValue }
}

struct RootView: View {
    @EnvironmentObject private var session: Session

    /// Follows the flavour, not the system.
    ///
    /// This was fixed to `.dark` while every flavour was, and Latte makes that
    /// wrong: the scheme is what a keyboard, a date picker and a context menu
    /// read, none of which take their colours from the palette. White system
    /// text on a near-white page is the result of getting it wrong, and none of
    /// those controls is one this app draws itself.
    private var scheme: ColorScheme { session.flavour.scheme }
    @State private var selected: Domain = .software
    /// What the menu has open, if anything.
    ///
    /// One value rather than a flag per destination: eight booleans, seven of
    /// them false, is a state somebody has to read carefully to know what is on
    /// screen - and two being true at once is a bug this shape cannot have.
    @State private var open: AccountDestination?
    /// The library whose settings are being changed, if any. `sheet(item:)`
    /// rather than a flag, so the sheet is built for the library it was opened
    /// for rather than for whichever one was current when it first appeared.
    @State private var editingLibrary: Library?
    /// Signing in to another instance without leaving this one.
    @State private var addingServer = false
    /// Fetched once, for the avatar in the bar. The menu had a username and no
    /// face, which on a shelf several people write to is the wrong half of the
    /// answer.
    @State private var profile: Profile?

    var body: some View {
        content
            // Injected once, at the root: every screen reads it from the
            // environment rather than being handed a palette it would have to
            // pass on to whatever it draws.
            .environment(\.palette, session.flavour.palette)
            // Fixed rather than following the system - see `scheme` above.
            .preferredColorScheme(scheme)
            // The page behind everything, so a sheet dismissing or a list
            // bouncing past its end shows the flavour rather than system grey.
            .background(session.flavour.palette.base.ignoresSafeArea())
            .tint(session.flavour.palette.accent)
            .task(id: session.accountName) {
                if session.isSignedIn { await loadProfile() } else { profile = nil }
            }
    }

    /// Read once per signed-in account.
    ///
    /// Keyed on the account rather than run on appear: signing out and back in as
    /// somebody else would otherwise leave the previous person's face in the bar,
    /// which on a shared instance is worse than no face at all.
    private func loadProfile() async {
        profile = try? await session.client?.profile()
    }

    @ViewBuilder
    private var content: some View {
        if session.isSignedIn {
            TabView(selection: $selected) {
                ForEach(Domain.allCases) { domain in
                    NavigationStack {
                        BrowseView(domain: domain)
                            .toolbar {
                                ToolbarItemGroup(placement: .topBarLeading) {
                                    // The sections the web client uses, in the
                                    // menu itself rather than behind another
                                    // screen. A pull-down that opens a page of
                                    // links is two taps to reach anything and a
                                    // list nobody sees on the way.
                                    //
                                    // The sort order moved out of here entirely:
                                    // it acts on the list behind this bar, so it
                                    // sits beside the other controls that do.
                                    Menu {
                                        Section {
                                            // "Profile", not the username. The
                                            // name is already on the page it
                                            // opens, and a menu item labelled
                                            // with a person's own name reads as
                                            // a status line rather than a way
                                            // to somewhere.
                                            Button { open = .profile } label: {
                                                Label("Profile", systemImage: "person.crop.circle")
                                            }
                                            Button { open = .notices } label: {
                                                Label("Notifications", systemImage: "bell")
                                            }
                                            Button { open = .libraryAccess } label: {
                                                Label("Library access", systemImage: "books.vertical")
                                            }
                                            Button { open = .tokens } label: {
                                                Label("App access", systemImage: "key")
                                            }
                                        } header: {
                                            Text("You")
                                        }

                                        Section {
                                            // One entry rather than two.
                                            //
                                            // Appearance and the app icon are
                                            // both "how this copy looks", and a
                                            // menu that lists every leaf is a
                                            // menu that grows a line each time
                                            // one is added.
                                            Button { open = .appearance } label: {
                                                Label("Appearance", systemImage: "paintpalette")
                                            }
                                            // The settings for the notices, with
                                            // the other things about this copy of
                                            // the app - not under the list they
                                            // configure, which is a fact about
                                            // the account.
                                            Button { open = .notifications } label: {
                                                Label("Notification settings", systemImage: "bell.badge")
                                            }
                                        } header: {
                                            Text("This app")
                                        }

                                        // Only for an administrator.
                                        //
                                        // The engine refuses anybody else with a
                                        // 403, so this is not the guard - it is
                                        // not offering somebody a door that will
                                        // be shut in their face.
                                        if profile?.role == "admin" {
                                            Section {
                                                Button { open = .settings } label: {
                                                    Label("Instance settings", systemImage: "gearshape")
                                                }
                                                Button { open = .instanceLibraries } label: {
                                                    Label("Instance libraries", systemImage: "books.vertical")
                                                }
                                                Button { open = .instanceUsers } label: {
                                                    Label("Instance users", systemImage: "person.2")
                                                }
                                                Button { open = .instanceStatistics } label: {
                                                    Label("Instance statistics", systemImage: "chart.bar")
                                                }
                                                Button { open = .instanceLogs } label: {
                                                    Label("Instance logs", systemImage: "doc.plaintext")
                                                }
                                            } header: {
                                                Text("Administrator")
                                            }
                                        }

                                        // The instance, where the account is.
                                        //
                                        // This was a server rack of its own in
                                        // the bar, which put "where am I signed
                                        // in" beside "how much of this list" -
                                        // two questions that have nothing to do
                                        // with each other. It is a fact about
                                        // the account, so it sits with the rest
                                        // of them, and the bar it left gets to
                                        // hold a filter instead.
                                        Section {
                                            ForEach(session.servers) { server in
                                                Button {
                                                    session.use(server)
                                                } label: {
                                                    if server.id == session.currentServerID {
                                                        Label(server.label, systemImage: "checkmark")
                                                    } else {
                                                        Text(server.label)
                                                    }
                                                }
                                            }
                                            Button {
                                                addingServer = true
                                            } label: {
                                                Label("Add an instance", systemImage: "plus")
                                            }
                                            if session.servers.count > 1 {
                                                // Only with somewhere to land.
                                                // Removing the only instance is
                                                // signing out, which is below
                                                // and says so.
                                                Menu("Remove") {
                                                    ForEach(session.servers) { server in
                                                        Button(server.label, role: .destructive) {
                                                            session.forget(server)
                                                        }
                                                    }
                                                }
                                            }
                                        } header: {
                                            Text("Instance")
                                        }

                                        Section {
                                            Button("Sign out", role: .destructive) {
                                                session.signOut()
                                            }
                                        } footer: {
                                            // Which build is on the phone.
                                            //
                                            // Nothing in this app said, and the
                                            // cost of that is real: a change
                                            // made, packaged and reported as
                                            // done looks identical to one that
                                            // was never installed, and the only
                                            // way to tell them apart was to hunt
                                            // for a control that should have
                                            // moved.
                                            //
                                            // From the bundle rather than a
                                            // constant here: the Makefile writes
                                            // CURRENT_PROJECT_VERSION from the
                                            // BUILD file, so this cannot drift
                                            // from what was actually built.
                                            Text(RetroHive.buildLabel)
                                        }
                                    } label: {
                                        // The avatar, which is what a person
                                        // recognises their own account by -
                                        // the wordmark said which application
                                        // this is, which nobody holding it needs
                                        // told.
                                        Avatar(url: profile?.avatar,
                                               initials: profile?.initials ?? "?",
                                               size: 28)
                                    }

                                    // Which shelf, beside who you are - both
                                    // are where you are rather than what you are
                                    // looking at, which is what the group on the
                                    // other side is for.
                                    //
                                    // Always, not only with two or more.
                                    //
                                    // Hiding it on one shelf hid its settings
                                    // from anybody who owns exactly one, which
                                    // is most people - and it made the bar
                                    // change shape as a second library appeared,
                                    // so the control somebody had learned to
                                    // reach for was not where they left it. With
                                    // one library the menu still answers "which
                                    // shelf am I on", which is a fair question
                                    // to have.
                                    Menu {
                                        ForEach(session.libraries) { lib in
                                            Button {
                                                // On the session, so the
                                                // other three tabs are looking
                                                // at the same shelf when they
                                                // are next drawn.
                                                session.libraryID = lib.id
                                            } label: {
                                                if session.libraryID == lib.id {
                                                    Label(lib.name, systemImage: "checkmark")
                                                } else {
                                                    Text(lib.name)
                                                }
                                            }
                                        }

                                        // Settings for the one being looked
                                        // at, and only where they can be
                                        // changed: a library's own settings
                                        // are the owner's, and the engine
                                        // answers 403 to anybody else. An
                                        // entry that leads to a refusal is
                                        // worse than no entry.
                                        if let current = session.libraries.first(where: {
                                            $0.id == session.libraryID
                                        }), current.mayEditSettings {
                                            Divider()
                                            Button {
                                                editingLibrary = current
                                            } label: {
                                                Label("Library settings", systemImage: "slider.horizontal.3")
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "books.vertical")
                                    }
                                }
                            }
                    }
                    .id(session.currentServerID)
                    .tabItem { Label(domain.title, systemImage: domain.symbol) }
                    .tag(domain)
                }
            }
            // On the TabView, not inside the ForEach.
            //
            // Inside, all four tabs bind the same flag and all four try to
            // present - which SwiftUI resolves by presenting one and logging
            // about the rest. One flag, one sheet.
            .sheet(isPresented: $addingServer) {
                NavigationStack {
                    // The ordinary sign-in screen. Signing in adds the instance
                    // and switches to it, which is what somebody adding one
                    // wants - and means there is one path into an account rather
                    // than two that can disagree.
                    SignInView()
                }
                .themedSheet()
            }
            .sheet(item: $editingLibrary) { lib in
                NavigationStack {
                    LibrarySettingsView(library: lib)
                }
                .themedSheet()
                .environmentObject(session)
            }
            .sheet(item: $open) { destination in
                NavigationStack {
                    switch destination {
                    case .profile:       ProfileView()
                    case .notices:       NoticesView()
                    case .notifications: NotificationsView()
                    case .libraryAccess: LibraryAccessView()
                    case .tokens:        TokensView()
                    case .appearance:    AppearanceView()
                    case .settings:      SettingsView()
                    case .instanceLibraries: InstanceLibrariesView()
                    case .instanceUsers:     InstanceUsersView()
                    case .instanceStatistics: InstanceStatisticsView()
                    case .instanceLogs:  InstanceLogsView()
                    }
                }
                // Injected again, here.
                //
                // A sheet is its own presentation context: it does not inherit
                // the environment of the view that presented it, so the palette
                // set at the root reached every tab and none of the sheets.
                // Changing theme and coming back to General showed the old
                // colours because the screen had never had the new ones.
                //
                // The session is an `EnvironmentObject`, which SwiftUI does pass
                // through - so `session.flavour` was right all along and only the
                // palette derived from it was missing.
                .themedSheet()
            }
        } else {
            SignInView()
        }
    }
}
