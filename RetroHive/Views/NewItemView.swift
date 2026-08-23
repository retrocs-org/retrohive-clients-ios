import SwiftUI

/// Adding an entry from a phone.
///
/// Four things are required - a title, a library, a machine and a branch of the
/// tree - and the second and third are answered without being asked. The library
/// is the one being browsed; the machine comes with the branch, because a
/// category carries its own `platform_id` and "PC › Software › Games › Action"
/// has already said which machine it is about.
///
/// That is the whole reason this fits on a phone. The web form asks platform,
/// category and title separately because it can afford three pickers side by
/// side; here one picker answers two of them and cannot give an inconsistent
/// pair.
///
/// Everything else is optional and left out when it was not filled in, rather
/// than sent empty - an entry made standing in a shop is a title and a shelf,
/// and the rest is desk work.
struct NewItemView: View {
    let domain: Domain
    /// What the list somebody came from was showing - owned, or wanted.
    var initialStatus: Status = .owned
    /// Handed the created entry, so the list can show it without re-fetching.
    let onCreated: (Item) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var barcode = ""
    @State private var scanning = false
    @State private var platform: Platform?
    @State private var category: Category?
    @State private var condition: Condition = .unknown
    @State private var status: Status = .owned
    @State private var statusFilled = false
    @State private var locationID: Int?
    @State private var notes = ""

    @State private var platforms: [Platform] = []
    @State private var categories: [Category] = []
    /// The headings a new category can hang under. Fetched with the tree, since
    /// it is the same request with the opposite filter.
    @State private var categoryBranches: [Category] = []
    @State private var makingCategory = false
    @State private var locations: [Location] = []
    @State private var loading = true
    @State private var saving = false
    @State private var problem: String?

    /// The branches that belong to the chosen machine.
    ///
    /// A category carries its own `platformId`, so this is a filter rather than a
    /// second request - and it is what makes the two pickers agree: an Amiga
    /// entry cannot be filed under a PC branch because the PC branches are not
    /// offered.
    private var branches: [Category] {
        guard let platform else { return [] }
        return categories.filter { $0.platformId == platform.id }
    }

    private var canSave: Bool {
        !saving
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && platform != nil
            && category != nil
            && session.libraryID != nil
    }

    var body: some View {
        Form {
            Section("What it is") {
                TextField("Title", text: $title)
                    .foregroundStyle(palette.text)

                // Scanned rather than typed, which is the point of doing this on
                // a phone: thirteen digits read off a box by hand is where the
                // mistakes come from.
                HStack {
                    TextField("Barcode", text: $barcode)
                        .keyboardType(.numbersAndPunctuation)
                        .foregroundStyle(palette.text)
                    Button {
                        scanning = true
                    } label: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .buttonStyle(.borderless)
                }

                if loading {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("Loading the tree…").foregroundStyle(palette.dim)
                    }
                } else if platforms.isEmpty {
                    Text("No \(domain.title.lowercased()) platforms in this library. They are made on the web client.")
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
                } else {
                    Picker("Platform", selection: $platform) {
                        Text("Choose one").tag(Platform?.none)
                        ForEach(platforms) { p in
                            Text(p.name).tag(Platform?.some(p))
                        }
                    }
                }

                if platform != nil && branches.isEmpty && !loading {
                    // A machine with no branches is a real state - somebody has
                    // added the platform and not yet given it a tree.
                    Text("That platform has no categories yet.")
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
                } else if platform != nil {
                    Picker("Category", selection: $category) {
                        Text("Choose one").tag(Category?.none)
                        ForEach(branches) { branch in
                            Text(branch.label).tag(Category?.some(branch))
                        }
                    }
                }

                // A way out of the dead end.
                //
                // This screen used to say the categories "are made on the web
                // client", which is where somebody standing at a fair with a box
                // in their hand cannot go. They filed it under the nearest wrong
                // thing and meant to fix it later.
                //
                // Offered whenever a platform is chosen, not only when the tree
                // is empty: the category that is missing is usually missing from
                // a tree with plenty of others in it.
                if platform != nil && !loading {
                    Button("New category…") { makingCategory = true }
                        .font(.footnote)
                }
            }

            Section("Condition") {
                Picker("Overall", selection: $condition) {
                    ForEach(Condition.allCases) { Text($0.label).tag($0) }
                }
                Picker("Status", selection: $status) {
                    ForEach(Status.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section("Where it is") {
                Picker("Location", selection: $locationID) {
                    Text("Not set").tag(Int?.none)
                    ForEach(locations) { place in
                        Text(place.label).tag(Int?.some(place.id))
                    }
                }
            }

            Section("Notes") {
                TextEditor(text: $notes).frame(minHeight: 80)
            }

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        // The section cards, which are what a person actually sees on a Form.
        // Hiding the Form's own background leaves them system-coloured on a
        // themed page, which is worse than not theming it at all.
        .listRowBackground(palette.surface)
        .navigationTitle("New \(domain.title.lowercased())")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Adding…" : "Add") { save() }
                    .disabled(!canSave)
            }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScannerSheet(title: "Scan a barcode") { code in
                    barcode = code
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $makingCategory) {
            NavigationStack {
                NewCategorySheet(branches: categoryBranches.filter { $0.platformId == platform?.id },
                                 client: session.client) { made in
                    // Straight into the picker, selected. Somebody who has just
                    // said what the category is called should not then have to
                    // find it in a list.
                    // The new one is a leaf under an existing heading, so the
                    // headings list is unchanged and only the pickable set grows.
                    categories.append(made)
                    category = made
                }
            }
            .themedSheet()
        }
        // A different machine means different branches, so a category chosen
        // under the old one has to go. Left in place it would be filed against a
        // platform it does not belong to - which the engine refuses, at save
        // time, with an error about a field the form no longer shows.
        .onChange(of: platform) { _, _ in category = nil }
        .onAppear {
            // Once, and not on every redraw - somebody who has changed it should
            // keep their change.
            if !statusFilled { status = initialStatus; statusFilled = true }
        }
        .task {
            guard let client = session.client else { return }
            platforms  = (try? await client.platforms(domain: domain, libraryID: session.libraryID)) ?? []
            categories = (try? await client.categories(domain: domain, libraryID: session.libraryID)) ?? []
            categoryBranches = (try? await client.categoryBranches(domain: domain,
                                                                   libraryID: session.libraryID)) ?? []
            locations  = (try? await client.locations(libraryID: session.libraryID)) ?? []
            // One machine means no choice to make. Chosen for somebody rather
            // than asked, which is most instances: a shelf of Amiga software has
            // one platform and a picker with one row in it is a question with
            // one answer.
            if platforms.count == 1 { platform = platforms[0] }
            loading = false
        }
    }

    private func save() {
        guard canSave,
              let client = session.client,
              let libraryID = session.libraryID,
              let chosen = platform,
              let branch = category else { return }
        // From the picker rather than from the branch. They agree - the branches
        // offered are the ones on this machine - but the picker is what somebody
        // chose, and taking it from the branch would mean a mismatch could only
        // be found by the server.
        let platformID = chosen.id

        // Only what was filled in. An empty note and no note are the same thing
        // to a person and would be two different values in the database.
        var fields: [String: Any] = [
            "title":       title.trimmingCharacters(in: .whitespacesAndNewlines),
            "library_id":  libraryID,
            "platform_id": platformID,
            "category_id": branch.id,
            "condition":   condition.rawValue,
            "status":      status.rawValue,
        ]
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !code.isEmpty { fields["barcode"] = code }
        if let locationID { fields["location_id"] = locationID }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { fields["notes"] = trimmed }

        saving = true
        problem = nil
        Task {
            do {
                let created = try await client.createItem(fields)
                onCreated(created)
                dismiss()
            } catch let error as APIClient.Failure {
                if case let .signedOut(reason) = error {
                    session.signedOutByServer(reason)
                    dismiss()
                } else {
                    problem = error.errorDescription
                }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            saving = false
        }
    }
}
