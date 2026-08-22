import SwiftUI

/// Every library on the instance, for an administrator.
///
/// Not the switcher in the bar, which lists the ones *you* are a member of and
/// exists to change which shelf you are looking at. This answers a different
/// question - what exists here, who owns it, how much is in it - and includes
/// libraries the administrator has no access to, which the switcher must never
/// show because tapping one would take them somewhere they cannot read.
///
/// **Reading and switching off, and nothing else.** The web client offers
/// reassigning an owner, purging and creating the example library; those need a
/// user picker, a typed confirmation and a set of choices respectively, and a
/// half of each on a phone is worse than sending somebody to the desk. Switching
/// a library off is the one that is genuinely urgent - it keeps everything and
/// stops it appearing - and it is one press.
struct InstanceLibrariesView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var libraries: [AdminLibrary] = []
    @State private var loading = true
    @State private var problem: String?
    /// Which row is mid-request, so its own button can say so rather than the
    /// whole list going grey.
    @State private var working: Int?
    /// The library being deleted, if one is - `confirmationDialog(item:)` in
    /// spirit: a destructive act asks, and asks about a named thing rather than
    /// about whichever row was last touched.
    @State private var deleting: AdminLibrary?
    /// The library being handed over, and the accounts to hand it to.
    @State private var reassigning: AdminLibrary?
    @State private var accounts: [AdminUser] = []

    var body: some View {
        List {
            if let problem {
                Section {
                    Text(problem).font(.subheadline).foregroundStyle(palette.bad)
                }
            }

            if loading && libraries.isEmpty {
                Section { Text("Reading…").foregroundStyle(palette.dim) }
            }

            ForEach(libraries) { library in
                Section {
                    row(library)
                }
            }

            if !loading && libraries.isEmpty && problem == nil {
                Section {
                    Text("No libraries on this instance.").foregroundStyle(palette.dim)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Instance libraries")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
        .task { await load() }
        .confirmationDialog("Delete this library?",
                            isPresented: Binding(get: { deleting != nil },
                                                 set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete \(deleting?.name ?? "")", role: .destructive) {
                if let target = deleting { Task { await remove(target) } }
            }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: {
            Text("Its platforms, categories and places go with it. The server refuses while it still holds entries.")
        }
        .sheet(item: $reassigning) { library in
            NavigationStack {
                List {
                    Section {
                        ForEach(accounts) { account in
                            Button {
                                Task { await handOver(library, to: account) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.shownName)
                                    if account.shownName != account.username {
                                        Text(account.username).font(.caption)
                                            .foregroundStyle(palette.dim)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Hand \(library.name) to")
                    } footer: {
                        Text("They become the owner at once, without being asked.")
                    }
                }
                .scrollContentBackground(.hidden)
                .background(palette.base)
                .navigationTitle("New owner")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cancel") { reassigning = nil }
                    }
                }
            }
            .themedSheet()
        }
    }

    private func loadAccounts() async {
        guard let client = session.client, accounts.isEmpty else { return }
        accounts = (try? await client.adminUsers()) ?? []
    }

    private func remove(_ library: AdminLibrary) async {
        guard let client = session.client else { return }
        deleting = nil
        working = library.id
        defer { working = nil }
        do {
            try await client.deleteLibrary(id: library.id)
            await load()
            await session.loadLibraries(force: true)
        } catch let error as APIClient.Failure {
            problem = error.errorDescription ?? "That did not go through."
        } catch {
            problem = "That did not go through."
        }
    }

    private func handOver(_ library: AdminLibrary, to account: AdminUser) async {
        guard let client = session.client else { return }
        reassigning = nil
        working = library.id
        defer { working = nil }
        do {
            try await client.forceLibraryOwner(id: library.id, userID: account.id)
            await load()
        } catch let error as APIClient.Failure {
            problem = error.errorDescription ?? "That did not go through."
        } catch {
            problem = "That did not go through."
        }
    }

    @ViewBuilder
    private func row(_ library: AdminLibrary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // No colour dot.
                //
                // The web client spines its rows with a library's colour and
                // this app does not, anywhere - `Color(hex:)` here takes a
                // UInt32 and the engine sends "#cba6f7", so a dot would have
                // meant writing a string parser for one screen. Colour is worth
                // carrying across the app or not at all; this is not the place
                // to start.
                Text(library.name).font(.headline)
                Spacer()
                if library.isActive == false {
                    Text("Off")
                        .font(.caption)
                        .foregroundStyle(palette.bad)
                }
            }

            Text(detail(library))
                .font(.caption)
                .foregroundStyle(palette.dim)

            if let pending = library.pendingImages, pending > 0 {
                // Worth a line of its own: photographs waiting on approval are
                // somebody else's work sitting unanswered.
                Text("\(pending) photograph\(pending == 1 ? "" : "s") awaiting approval")
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }

            // A personal library is the one place its owner always has, so it
            // cannot be switched off - the engine refuses, and offering the
            // button would be offering a refusal.
            if library.isPersonal != true {
                HStack(spacing: 16) {
                    Button(library.isActive == false ? "Switch on" : "Switch off") {
                        Task { await setActive(library, to: library.isActive == false) }
                    }
                    .foregroundStyle(library.isActive == false ? palette.accent : palette.bad)

                    // Handing it to somebody else, over the current owner's
                    // head. The owner's own transfer asks and waits to be
                    // accepted; this does not, which is the point - an account
                    // that has left is exactly the case where nobody can accept.
                    Button("Owner") {
                        reassigning = library
                        Task { await loadAccounts() }
                    }
                    .foregroundStyle(palette.accent)

                    // The engine refuses this while the library still holds
                    // entries, and refuses a personal one outright. Offered
                    // without second-guessing either: what comes back says which
                    // applied, which is more use than a button that is missing
                    // for a reason nobody can see.
                    Button("Delete") { deleting = library }
                        .foregroundStyle(palette.bad)
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
                .disabled(working == library.id)
            }
        }
        .padding(.vertical, 2)
    }

    /// Owner, kind and size on one line, in that order: whose it is comes before
    /// what it is, which comes before how big.
    private func detail(_ library: AdminLibrary) -> String {
        var parts: [String] = []
        if let owner = library.owner?.name, !owner.isEmpty { parts.append(owner) }
        parts.append(library.kindLabel)
        let n = library.itemCount ?? 0
        parts.append("\(n) entr\(n == 1 ? "y" : "ies")")
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        defer { loading = false }
        do {
            libraries = try await client.adminLibraries()
            problem = nil
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
                return
            }
            problem = error.errorDescription ?? "That did not go through."
        } catch {
            problem = "The server did not answer."
        }
    }

    private func setActive(_ library: AdminLibrary, to active: Bool) async {
        guard let client = session.client else { return }
        working = library.id
        defer { working = nil }
        do {
            try await client.setLibraryActive(id: library.id, active: active)
            // The switcher too.
            //
            // `/libraries` already leaves out anything switched off - the engine
            // enforces that in accessible_library_ids(), for every screen at
            // once - but this app reads that list once and keeps it. So a
            // library taken out of circulation stayed in the bar, and picking it
            // showed an empty shelf: the engine was right and the phone was
            // showing an answer from before the question changed.
            //
            // Switching one back on has the same problem in reverse, which is
            // why this runs either way rather than only on disable.
            await session.loadLibraries(force: true)
            // Re-read rather than flipping the flag here: switching one off can
            // change more than the flag - a default library moves - and a list
            // that guesses at the rest would show something the engine did not
            // say.
            await load()
        } catch let error as APIClient.Failure {
            problem = error.errorDescription ?? "That did not go through."
        } catch {
            problem = "That did not go through."
        }
    }
}
