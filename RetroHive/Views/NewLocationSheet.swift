import SwiftUI

/// Making a place to put something, from the screen that needed one.
///
/// A shelf is the thing somebody is most likely to be standing in front of when
/// they notice it is missing from the catalogue, and this screen used to say
/// places "are made on the web client".
///
/// **A parent is optional here, unlike a category.** The engine allows a
/// top-level location because a room is a thing in its own right; a top-level
/// *category* would be a machine and belongs to /platforms. So "Loft" with
/// nothing above it is as valid as "Blue crate" inside it, and the picker offers
/// "Nowhere in particular" as a real answer rather than an empty state.
struct NewLocationSheet: View {
    /// Everything already in this library, offered as possible parents.
    let places: [Location]
    /// Required by the engine: a place belongs to one library's arrangement.
    let libraryID: Int?
    let client: APIClient?
    var onMade: (Location) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    @State private var name = ""
    @State private var parentID: Int?
    @State private var saving = false
    @State private var problem: String?

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && libraryID != nil && !saving
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.words)

                Picker("Inside", selection: $parentID) {
                    Text("Nowhere in particular").tag(Int?.none)
                    ForEach(places) { place in
                        Text(place.label).tag(Int?.some(place.id))
                    }
                }
            } footer: {
                Text("A room, a shelf, or a box inside one. Leave it outside everything and it stands on its own.")
            }

            if libraryID == nil {
                // The engine refuses without one, so saying so beats a save that
                // fails for a reason nobody on this screen can see.
                Section {
                    Text("No library is in front. Choose one from the bar first.")
                        .font(.footnote)
                        .foregroundStyle(palette.dim)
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
        .navigationTitle("New location")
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
        guard let client, let libraryID else { return }
        saving = true
        problem = nil
        do {
            let made = try await client.createLocation(
                name: name.trimmingCharacters(in: .whitespaces),
                libraryID: libraryID,
                parentID: parentID)
            onMade(made)
            dismiss()
        } catch let error as APIClient.Failure {
            // The engine's own words - it knows whether the name is taken, or
            // whether this account may arrange that library at all.
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "That did not work."
        }
        saving = false
    }
}
