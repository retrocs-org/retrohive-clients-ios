import SwiftUI

/// The sign-ins on this account.
///
/// What a phone is genuinely better at than a desk: somebody who has lost a
/// device wants to end its session now, wherever they are.
///
/// Read and revoke, not create. A new token is issued by signing in, which every
/// client already does - a screen that mints one would be offering a credential
/// with nowhere to type it.
struct TokensView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette

    @State private var tokens: [AppToken] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var confirming: AppToken?

    var body: some View {
        List {
            if loading {
                Section {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                }
                .listRowBackground(palette.surface)
            } else if tokens.isEmpty {
                Section {
                    Text("No app has signed in to this account.")
                        .font(.footnote).foregroundStyle(palette.faint)
                }
                .listRowBackground(palette.surface)
            }

            ForEach(tokens) { token in
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(token.name?.isEmpty == false ? token.name! : "Unnamed")
                            .foregroundStyle(palette.text)
                        HStack(spacing: 8) {
                            if let prefix = token.prefix { Text(prefix).font(.footnote.monospaced()) }
                            if let scope = token.scope {
                                // Worth showing: a token that can only browse is
                                // a different thing to leave on a lost phone from
                                // one that can edit.
                                Text(scope == "write" ? "can edit" : "read only")
                            }
                        }
                        .foregroundStyle(palette.dim)
                        .font(.footnote)
                        if let used = token.lastUsedAt {
                            Text("Last used \(String(used.prefix(10)))")
                                .font(.footnote).foregroundStyle(palette.faint)
                        }
                        if token.revoked {
                            Text("Ended").font(.footnote).foregroundStyle(palette.warn)
                        }
                    }
                    .padding(.vertical, 2)

                    if !token.revoked {
                        Button("End this session", role: .destructive) { confirming = token }
                    }
                }
                .listRowBackground(palette.surface)
            }

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
                .listRowBackground(palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("App access")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("End “\(confirming?.name ?? "this session")”?",
                            isPresented: .constant(confirming != nil),
                            titleVisibility: .visible) {
            Button("End it", role: .destructive) {
                if let token = confirming { revoke(token) }
                confirming = nil
            }
            Button("Cancel", role: .cancel) { confirming = nil }
        } message: {
            // Said plainly, because ending the session somebody is holding is a
            // real possibility and the app will sign itself out when it happens.
            Text("That device will be signed out. If it is this one, you will be signed out too.")
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        do {
            tokens = try await client.tokens()
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error { session.signedOutByServer(reason) }
            else { problem = error.errorDescription }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }

    private func revoke(_ token: AppToken) {
        guard let client = session.client else { return }
        Task {
            do {
                try await client.revokeToken(id: token.id)
                await load()
            } catch let error as APIClient.Failure {
                // Ending the current session is a success that looks like a
                // failure: the next call is refused because the credential this
                // app holds has just been thrown away.
                if case let .signedOut(reason) = error { session.signedOutByServer(reason) }
                else { problem = error.errorDescription }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// The libraries this account belongs to, is invited to, or could join.
///
/// Three tabs, as the web client divides them: what you have, what is waiting on
/// you, and what is open to anybody. They are different questions - the middle
/// one is the only one with a decision in it - and a single list would bury it.
///
/// Read-only. Accepting an invitation or joining a shelf has consequences for
/// other people, and those live where the whole picture is visible.
struct LibraryAccessView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette

    private enum Tab: String, CaseIterable, Identifiable {
        case mine, invitations, joinable
        var id: String { rawValue }
        var label: String {
            switch self {
            case .mine:        return "You have access"
            case .invitations: return "Invitations"
            case .joinable:    return "Open to join"
            }
        }
    }

    @State private var showing: Tab = .mine
    @State private var access: LibraryAccess?
    @State private var loading = true
    @State private var problem: String?
    /// The one being declined, which is the answer that needs asking twice.
    @State private var declining: LibraryMembership?
    /// Both buttons off while one is in flight, so a double tap cannot send
    /// accept and decline for the same invitation.
    @State private var answering = false

    var body: some View {
        List {
            Section {
                Picker("", selection: $showing) {
                    ForEach(Tab.allCases) { tab in
                        // The count on the tab that has a decision in it, so
                        // somebody knows before opening whether it is worth it.
                        if tab == .invitations, let n = access?.invitations.count, n > 0 {
                            Text("\(tab.label) (\(n))").tag(tab)
                        } else {
                            Text(tab.label).tag(tab)
                        }
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(palette.base)

            Section {
                if loading {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                } else if rows.isEmpty {
                    Text(emptyMessage)
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
                }
                ForEach(rows) { library in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(library.name).foregroundStyle(palette.text)
                        HStack(spacing: 8) {
                            if let label = library.accessLabel { Text(label) }
                            if let count = library.itemCount { Text("\(count) entries") }
                            if let who = library.invitedBy { Text("from \(who)") }
                        }
                        .font(.footnote)
                        .foregroundStyle(palette.dim)
                    }
                    .padding(.vertical, 2)

                    // Answered here, on the row that is asking.
                    //
                    // Accepting is one tap with no confirmation: it grants
                    // somebody read access to a shelf they were invited to, and
                    // a dialog asking "are you sure you want to accept?" is a
                    // question nobody has ever wanted. Declining gets one,
                    // because there is no undo - a declined invitation has to be
                    // sent again by the person who sent it.
                    if showing == .invitations {
                        HStack(spacing: 12) {
                            Button("Accept") { answer(library, accept: true) }
                                .buttonStyle(.borderless)
                            Button("Decline", role: .destructive) { declining = library }
                                .buttonStyle(.borderless)
                        }
                        .font(.footnote)
                        .disabled(answering)
                    }
                }
            } footer: {
                if showing == .joinable && !rows.isEmpty {
                    Text("Joining a library is done on the web client.")
                        .foregroundStyle(palette.faint)
                }
            }
            .listRowBackground(palette.surface)

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
                .listRowBackground(palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Library access")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Decline this invitation?",
                            isPresented: Binding(get: { declining != nil },
                                                 set: { if !$0 { declining = nil } }),
                            titleVisibility: .visible) {
            Button("Decline", role: .destructive) {
                if let library = declining { answer(library, accept: false) }
                declining = nil
            }
            Button("Cancel", role: .cancel) { declining = nil }
        } message: {
            Text("It cannot be undone from here — whoever invited you would have to send it again.")
        }
    }

    /// Answer, then re-read rather than moving the row by hand.
    ///
    /// Accepting moves a library out of `invites` and into `mine`, and declining
    /// removes it - both are the server's business, and a client that edits its
    /// own copy of the lists would be guessing at what happened.
    private func answer(_ library: LibraryMembership, accept: Bool) {
        guard let client = session.client else { return }
        answering = true
        Task {
            do {
                try await client.answerInvitation(libraryID: library.id, accept: accept)
                // The libraries in the bar change with this: a library just
                // accepted is one somebody can switch to.
                await session.loadLibraries(force: true)
                await load()
            } catch let error as APIClient.Failure {
                problem = error.errorDescription ?? "That did not work."
            } catch {
                problem = "That did not work."
            }
            answering = false
        }
    }

    private var rows: [LibraryMembership] {
        switch showing {
        case .mine:        return access?.mine ?? []
        case .invitations: return access?.invitations ?? []
        case .joinable:    return access?.joinable ?? []
        }
    }

    /// Three different kinds of nothing, and only one of them is a gap.
    private var emptyMessage: String {
        switch showing {
        case .mine:        return "You do not belong to a library yet."
        case .invitations: return "Nothing is waiting for an answer."
        case .joinable:    return "No library on this instance is open to join."
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            access = try await client.libraryAccess()
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error { session.signedOutByServer(reason) }
            else { problem = error.errorDescription }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }
}
