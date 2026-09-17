import SwiftUI

/// A library's own settings, for the person who owns it.
///
/// **Owner, not "somebody with edit rights".** A curator can reshape what is
/// filed in a library and an editor can change the entries; the library *itself*
/// - its name, whether it is shared, whether photographs wait for a decision -
/// is the owner's, and `api_libraries_update()` answers 403 to anybody else. So
/// this screen is offered where it will work rather than offered everywhere and
/// refused, which is the rule the rest of this app follows.
///
/// Membership is not here. Inviting somebody, changing what a member may do and
/// handing a library over are each a decision with a person on the other end of
/// it, and they belong on a screen with room to show who is already there.
struct LibrarySettingsView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    let library: Library
    /// Handed the saved library, so the switcher and the bar can show the new
    /// name without asking again.
    var onSaved: (Library) -> Void = { _ in }

    @State private var name = ""
    @State private var description = ""
    @State private var shared = false
    @State private var photoApproval = false
    @State private var saving = false
    @State private var problem: String?

    @State private var members: [LibraryMember] = []
    @State private var loadingMembers = false
    @State private var inviting = false
    @State private var working = false

    /// The levels this library will hand out, from the engine rather than a list
    /// written here: a personal library offers only `viewer`, and offering more
    /// would mean offering a refusal.
    private var invitableLevels: [String] { library.invitableLevels ?? [] }

    /// The engine's slugs as somebody reads them.
    private func loadMembers() async {
        guard library.isPersonal != true, let client = session.client else { return }
        loadingMembers = true
        members = (try? await client.libraryMembers(libraryID: library.id)) ?? []
        loadingMembers = false
    }

    /// Change what somebody may do, then re-read.
    ///
    /// Re-read rather than edited in place: the engine decides whether the
    /// change was allowed at all, and a list edited here would show a level the
    /// server may have refused.
    private func changeAccess(_ member: LibraryMember, to level: String) {
        guard let client = session.client else { return }
        working = true
        Task {
            do {
                try await client.setLibraryAccess(libraryID: library.id,
                                                  userID: member.userId, access: level)
                await loadMembers()
            } catch let error as APIClient.Failure {
                problem = error.errorDescription ?? "That did not work."
            } catch {
                problem = "That did not work."
            }
            working = false
        }
    }

    private func removeMember(_ member: LibraryMember) {
        guard let client = session.client else { return }
        working = true
        Task {
            do {
                try await client.removeFromLibrary(libraryID: library.id, userID: member.userId)
                await loadMembers()
            } catch let error as APIClient.Failure {
                problem = error.errorDescription ?? "That did not work."
            } catch {
                problem = "That did not work."
            }
            working = false
        }
    }

    private func accessLabel(_ slug: String) -> String {
        switch slug {
        case "viewer":      return "Viewer"
        case "contributor": return "Contributor"
        case "editor":      return "Editor"
        case "curator":     return "Curator"
        case "owner":       return "Owner"
        default:            return slug.capitalized
        }
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("What this shelf is called", text: $name)
                    .foregroundStyle(palette.text)
                TextField("A line about it, if you want one", text: $description,
                          axis: .vertical)
                    .lineLimit(2...4)
                    .foregroundStyle(palette.text)
            }

            Section {
                // A personal library cannot be shared - it is the one place its
                // owner always has, and the engine refuses the change. The
                // toggle is absent rather than present and refused.
                if library.isPersonal != true {
                    Toggle("Shared with other people", isOn: $shared)
                }
                Toggle("Photographs wait for approval", isOn: $photoApproval)
            } footer: {
                Text(library.isPersonal == true
                     ? "This is your personal library, so it cannot be shared."
                     : "A shared library can have members. Approval holds new "
                     + "photographs until somebody looks at them.")
            }

            // Who is on it.
            //
            // Only for a library that can have members: a personal one cannot be
            // shared, so a members list on it would be a heading over the owner
            // and nothing else, with an invite button the engine would refuse.
            if library.isPersonal != true {
                Section {
                    if loadingMembers {
                        HStack { ProgressView().controlSize(.small); Text("Loading…") }
                    }
                    ForEach(members) { member in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.name).foregroundStyle(palette.text)
                                Text(member.isOwner ? "Owner"
                                     : member.hasAccepted ? accessLabel(member.access)
                                     : "Invited as \(accessLabel(member.access)) — not answered yet")
                                    .font(.footnote)
                                    .foregroundStyle(palette.dim)
                            }
                            Spacer()
                            // The owner is not removable and their access is not
                            // changeable: the engine refuses both, and a control
                            // that is refused is worse than none.
                            if !member.isOwner {
                                Menu {
                                    // Only once they have accepted. Before that
                                    // the engine answers "that person has not
                                    // accepted yet, so there is nothing to
                                    // change".
                                    if member.hasAccepted {
                                        ForEach(invitableLevels, id: \.self) { level in
                                            Button(accessLabel(level)) {
                                                changeAccess(member, to: level)
                                            }
                                        }
                                    }
                                    Button(member.hasAccepted ? "Remove" : "Withdraw invitation",
                                           role: .destructive) {
                                        removeMember(member)
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(palette.dim)
                                }
                                .disabled(working)
                            }
                        }
                    }

                    if !invitableLevels.isEmpty {
                        Button("Invite somebody…") { inviting = true }
                    }
                } header: {
                    Text("Members")
                } footer: {
                    if invitableLevels.isEmpty {
                        Text("This library hands out no levels, so nobody can be invited to it.")
                    }
                }
            }

            if let problem {
                Section { Text(problem).font(.footnote).foregroundStyle(palette.bad) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .task { await loadMembers() }
        .sheet(isPresented: $inviting) {
            NavigationStack {
                InviteToLibrarySheet(libraryID: library.id,
                                     levels: invitableLevels,
                                     already: Set(members.map(\.userId)),
                                     client: session.client,
                                     accessLabel: accessLabel) {
                    Task { await loadMembers() }
                }
            }
            .themedSheet()
        }
        .navigationTitle("Library settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(saving ? "Saving…" : "Save") { Task { await save() } }
                    .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .task {
            name = library.name
            description = library.description ?? ""
            shared = library.kind == "public"
            photoApproval = library.photoApproval ?? false
        }
    }

    private func save() async {
        guard let client = session.client else { return }
        saving = true
        defer { saving = false }

        // Only what changed. The engine leaves a field it was not sent alone,
        // which is what stops a rename from switching approval off on a shelf
        // that had asked for it.
        var fields: [String: Any] = ["name": name.trimmingCharacters(in: .whitespaces)]
        if description != (library.description ?? "") { fields["description"] = description }
        if library.isPersonal != true && shared != (library.kind == "public") {
            fields["kind"] = shared ? "public" : "private"
        }
        if photoApproval != (library.photoApproval ?? false) {
            fields["photo_approval"] = photoApproval
        }

        do {
            let saved = try await client.updateLibrary(id: library.id, fields: fields)
            onSaved(saved)
            // The switcher holds its own copy of the list, and a renamed shelf
            // that still reads as the old name in the bar looks like a save that
            // did not happen.
            await session.loadLibraries(force: true)
            dismiss()
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
                return
            }
            problem = error.errorDescription ?? "That did not save."
        } catch {
            problem = "The server did not answer."
        }
    }
}
