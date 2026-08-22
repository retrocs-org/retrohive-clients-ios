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
                     : "A shared library can have members. Approval holds new photographs until somebody looks at them.")
            }

            if let problem {
                Section { Text(problem).font(.footnote).foregroundStyle(palette.bad) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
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
