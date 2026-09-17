import SwiftUI

/// Making a category, from the screen that needed one.
///
/// The reason this exists: adding an entry away from a desk is the thing this app
/// is for, and until now a missing category was a dead end - "they are made on
/// the web client", which is not somewhere a person standing at a fair can go.
/// They filed the box under the nearest wrong thing and meant to come back to it.
///
/// **Under a heading, never at the top.** The engine refuses a top-level
/// category and says why: a top-level branch is a machine, and machines are made
/// through /platforms. So this asks for a parent and offers only headings -
/// `categoryBranches(domain:libraryID:)` is the same request the picker makes
/// with the opposite filter.
struct NewCategorySheet: View {
    let branches: [Category]
    let client: APIClient?
    /// Handed the made category, so the caller can select it without refetching.
    var onMade: (Category) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    @State private var name = ""
    @State private var parent: Category?
    @State private var saving = false
    @State private var problem: String?

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && parent != nil && !saving
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.words)
                    .disableAutocorrection(false)

                Picker("Under", selection: $parent) {
                    Text("Choose a heading").tag(Category?.none)
                    ForEach(branches) { branch in
                        Text(branch.label).tag(Category?.some(branch))
                    }
                }
            } footer: {
                if branches.isEmpty {
                    // Nothing to hang it on, and saying so beats an empty picker
                    // that looks broken.
                    Text("This machine has no headings to file under yet. Its tree is made on a desk, once.")
                } else {
                    Text("A category lives under a heading — \"Games\", \"Applications\". "
                         + "A new heading is a machine, and those are made elsewhere.")
                }
            }

            if let problem {
                Section {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(palette.bad)
                }
            }
        }
        .navigationTitle("New category")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { Task { await save() } }
                    .disabled(!canSave)
            }
        }
    }

    private func save() async {
        guard let client, let parent else { return }
        saving = true
        problem = nil
        do {
            let made = try await client.createCategory(
                name: name.trimmingCharacters(in: .whitespaces),
                parentID: parent.id)
            onMade(made)
            dismiss()
        } catch let error as APIClient.Failure {
            // `errorDescription`, not a `.message` property - Failure is a
            // LocalizedError and has no such member. It already prefers the
            // server's own words where there are any, which is what matters
            // here: the engine knows the name is taken under that heading, or
            // that this account may not write to that library, and a friendlier
            // sentence invented on this side would lose which.
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "That did not work."
        }
        saving = false
    }
}
