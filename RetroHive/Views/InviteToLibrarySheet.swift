import SwiftUI

/// Inviting somebody to a library.
///
/// An invitation, not a grant: the engine adds them as `pending` and it is
/// theirs to accept or decline. Both phones can answer one already; this is the
/// other half.
///
/// **The levels come from the library, not from a list written here.** A
/// personal library hands out `viewer` and nothing else, and inviting somebody
/// as a contributor to one is refused with "That is not a level this library
/// hands out". Offering a choice that fails on save is worse than not offering
/// it.
struct InviteToLibrarySheet: View {
    let libraryID: Int
    let levels: [String]
    /// Who is already on it, so they are not offered twice - the engine would
    /// refuse, and a name that does nothing when tapped reads as a broken list.
    let already: Set<Int>
    let client: APIClient?
    let accessLabel: (String) -> String
    var onInvited: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    @State private var people: [DirectoryPerson] = []
    @State private var chosen: Int?
    @State private var level = ""
    @State private var loading = true
    @State private var saving = false
    @State private var problem: String?

    private var offerable: [DirectoryPerson] {
        people.filter { !already.contains($0.id) }
    }

    var body: some View {
        Form {
            Section {
                if loading {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                } else if offerable.isEmpty {
                    Text("Everybody on this instance is already on this library.")
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
                } else {
                    Picker("Person", selection: $chosen) {
                        Text("Choose somebody").tag(Int?.none)
                        ForEach(offerable) { person in
                            Text(person.name).tag(Int?.some(person.id))
                        }
                    }
                }
            } header: {
                Text("Who")
            }

            if !offerable.isEmpty {
                Section {
                    Picker("Access", selection: $level) {
                        ForEach(levels, id: \.self) { slug in
                            Text(accessLabel(slug)).tag(slug)
                        }
                    }
                } header: {
                    Text("What they may do")
                } footer: {
                    Text("They are invited, not added: it is theirs to accept.")
                }
            }

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
            }
        }
        .navigationTitle("Invite")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Invite") { Task { await send() } }
                    .disabled(chosen == nil || level.isEmpty || saving)
            }
        }
        .task {
            people = (try? await client?.directory()) ?? []
            // The first level the library offers, so the picker is never empty
            // and an invitation never goes out with no access at all.
            if level.isEmpty { level = levels.first ?? "" }
            loading = false
        }
    }

    private func send() async {
        guard let client, let userID = chosen else { return }
        saving = true
        problem = nil
        do {
            try await client.inviteToLibrary(libraryID: libraryID, userID: userID, access: level)
            onInvited()
            dismiss()
        } catch let error as APIClient.Failure {
            // The engine's own words: it knows whether the level is one this
            // library hands out, or whether that person is already on it.
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "That did not work."
        }
        saving = false
    }
}
