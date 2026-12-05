import SwiftUI
import PhotosUI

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
    var queuedBarcode: String?
    var batchDefaults: BatchDefaults?
    var suggestedTitle: String?
    let onCreated: (Item) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var draft = CatalogDraft()
    @State private var scope: CatalogScope?
    @State private var scanning = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var restored = false
    @State private var resumedDraft = false
    @State private var loadProblem: String?
    @State private var matches: [Item]?
    @State private var newPhotoCount: Int?
    @State private var confirmingAnotherCopy = false
    @State private var savingPhoto = false
    @State private var discarding = false

    private var draftKey: String { CatalogDraft.key(domain: domain, barcode: queuedBarcode) }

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
        categories.filter { $0.platformId == draft.platformID }
    }

    private var formLocked: Bool { saving || draft.creationUnconfirmed || draft.created != nil }

    private var canSave: Bool {
        guard restored, !saving, !savingPhoto, scope == session.catalogScope, scope != nil else { return false }
        if draft.created != nil { return draft.unconfirmedPhoto == nil || draft.keyedPhoto != nil }
        if draft.creationUnconfirmed { return draft.creationKey != nil }
        return loadProblem == nil && !loading && draft.hasRequiredFields &&
            platforms.contains { $0.id == draft.platformID } &&
            branches.contains { $0.id == draft.categoryID }
    }

    var body: some View {
        Form {
            if resumedDraft {
                Label("Draft restored", systemImage: "doc.badge.clock")
                    .font(.footnote)
            }
            Group {
                Section("What it is") {
                    TextField("Title", text: $draft.title)
                        .foregroundStyle(palette.text)

                    // Scanned rather than typed, which is the point of doing this on
                    // a phone: thirteen digits read off a box by hand is where the
                    // mistakes come from.
                    HStack {
                        TextField("Barcode", text: $draft.barcode)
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
                    } else if loadProblem == nil && platforms.isEmpty {
                        Text("No \(domain.title.lowercased()) platforms in this library. They are made on the web client.")
                            .font(.footnote)
                            .foregroundStyle(palette.faint)
                    } else {
                        Picker("Platform", selection: Binding(
                            get: { draft.platformID },
                            set: { chosen in
                                guard chosen != draft.platformID else { return }
                                draft.platformID = chosen
                                draft.categoryID = nil
                            }
                        )) {
                            Text("Choose one").tag(Int?.none)
                            ForEach(platforms) { p in
                                Text(p.name).tag(Int?.some(p.id))
                            }
                        }
                    }

                    if draft.platformID != nil && branches.isEmpty && !loading && loadProblem == nil {
                        // A machine with no branches is a real state - somebody has
                        // added the platform and not yet given it a tree.
                        Text("That platform has no categories yet.")
                            .font(.footnote)
                            .foregroundStyle(palette.faint)
                    } else if draft.platformID != nil {
                        Picker("Category", selection: $draft.categoryID) {
                            Text("Choose one").tag(Int?.none)
                            ForEach(branches) { branch in
                                Text(branch.label).tag(Int?.some(branch.id))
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
                    if draft.platformID != nil && !loading {
                        Button("New category…") { makingCategory = true }
                            .font(.footnote)
                    }
                }

                Section("Condition") {
                    Picker("Overall", selection: $draft.condition) {
                        ForEach(Condition.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Status", selection: $draft.status) {
                        ForEach(Status.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Where it is") {
                    Picker("Location", selection: $draft.locationID) {
                        Text("Not set").tag(Int?.none)
                        ForEach(locations) { place in
                            Text(place.label).tag(Int?.some(place.id))
                        }
                    }
                }

                Section("Notes") {
                    TextEditor(text: $draft.notes).frame(minHeight: 80)
                }

            }
            .disabled(formLocked)

            if let batchDefaults, !formLocked {
                Section {
                    Button("Apply batch defaults") { batchDefaults.apply(to: &draft) }
                }
            }

            Section("Photos") {
                ForEach(draft.photos) { photo in
                    HStack {
                        if let image = UIImage(data: photo.data) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .frame(width: 56, height: 48)
                                .accessibilityHidden(true)
                        }
                        Button("Remove photo", role: .destructive) {
                            draft.photos.removeAll { $0.id == photo.id }
                        }
                        .disabled(saving || draft.unconfirmedPhoto == photo.id)
                    }
                }
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label("Choose a photo", systemImage: "photo")
                }
                .disabled(saving || savingPhoto || draft.photos.count >= 10)
                if savingPhoto { ProgressView() }
            }

            if let loadProblem {
                Section {
                    Text(loadProblem).foregroundStyle(palette.bad)
                    Button("Retry loading choices") { Task { await loadChoices() } }
                }
            }

            if draft.creationUnconfirmed && draft.creationKey != nil {
                Section {
                    Text("The last save was interrupted. Retry Save will resume the same operation.")
                }
            } else if draft.creationUnconfirmed {
                Section("Check the previous save") {
                    Text("The server may have received this entry. Check before sending it again.")
                    Button("Check library") { Task { await checkLibrary() } }
                        .disabled(saving)
                    if let matches {
                        if matches.isEmpty {
                            Button("I checked. Try adding again.") {
                                draft.creationUnconfirmed = false
                                self.matches = nil
                                if persist() { save() }
                            }
                            .disabled(saving)
                        } else {
                            ForEach(matches) { item in
                                Button("Use #\(item.id) · \(item.title)") {
                                    draft.created = item
                                    draft.creationUnconfirmed = false
                                    if persist() { save() }
                                }
                                .disabled(saving)
                            }
                            Text("Choose an entry only if it is the one you just added.")
                            Button("Those are different copies…") { confirmingAnotherCopy = true }
                        }
                    }
                }
            } else if let created = draft.created {
                Section {
                    Text("\(created.title) is saved. Finish uploads the remaining photos.")
                    if draft.keyedPhoto != nil {
                        Text("The last photo upload was interrupted. Finish will resume that upload.")
                    } else if draft.unconfirmedPhoto != nil {
                        Button("Check whether the photo uploaded") { Task { await checkPhotos(created) } }
                            .disabled(saving)
                        if let newPhotoCount {
                            if newPhotoCount > 0 {
                                Text("\(newPhotoCount) new photos appeared on the server. Check the entry before choosing.")
                                Button("The photo is already attached") { resolvePhoto(keep: false) }
                            } else {
                                Text("No new photos appeared on the server.")
                            }
                            Button("The photo is missing. Retry upload.") { resolvePhoto(keep: true) }
                        }
                    }
                }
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
                Button("Close") { dismiss() }.disabled(saving || savingPhoto)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button("Discard Draft", role: .destructive) { discarding = true }
                    .disabled(saving || savingPhoto || draft.creationUnconfirmed || draft.created != nil)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : (draft.created != nil ? "Finish" : (draft.creationUnconfirmed ? "Retry Save" : "Add"))) { save() }
                    .disabled(!canSave)
            }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScannerSheet(title: "Scan a barcode") { code in
                    draft.barcode = code
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $makingCategory) {
            NavigationStack {
                NewCategorySheet(branches: categoryBranches.filter { $0.platformId == draft.platformID },
                                 client: session.client) { made in
                    // Straight into the picker, selected. Somebody who has just
                    // said what the category is called should not then have to
                    // find it in a list.
                    // The new one is a leaf under an existing heading, so the
                    // headings list is unchanged and only the pickable set grows.
                    categories.append(made)
                    draft.categoryID = made.id
                }
            }
            .themedSheet()
        }
        .interactiveDismissDisabled(saving || savingPhoto)
        .onDisappear {
            if restored && !saving { _ = persist() }
        }
        .onChange(of: draft) { _, _ in
            if restored && !saving { _ = persist() }
        }
        .onChange(of: selectedPhoto) { _, photo in
            guard let photo else { return }
            savingPhoto = true
            Task {
                defer { savingPhoto = false; selectedPhoto = nil }
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self),
                          let image = UIImage(data: data),
                          let jpeg = image.jpegData(compressionQuality: 0.8),
                          jpeg.count <= 12_000_000 else {
                        problem = "Choose a photo that can be saved as a JPEG under 12 MB."
                        return
                    }
                    draft.photos.append(.init(id: UUID(), data: jpeg))
                    _ = persist()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
        .task {
            guard !restored, let active = session.catalogScope else { return }
            scope = active
            if let saved = active.read(CatalogDraft.self, draftKey) {
                draft = saved
                resumedDraft = true
            } else {
                draft.status = initialStatus
                draft.barcode = queuedBarcode ?? ""
                draft.title = suggestedTitle ?? ""
                batchDefaults?.apply(to: &draft)
            }
            restored = true
            await loadChoices()
        }
        .confirmationDialog("Add another copy?", isPresented: $confirmingAnotherCopy) {
            Button("Add Another Copy") {
                draft.creationUnconfirmed = false
                matches = nil
                if persist() { save() }
            }
        }
        .confirmationDialog("Discard this draft?", isPresented: $discarding) {
            Button("Discard Draft", role: .destructive) {
                do {
                    try scope?.remove(draftKey)
                    restored = false
                    dismiss()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }

    @discardableResult
    private func persist() -> Bool {
        guard let scope else { return false }
        do {
            try scope.write(draft, draftKey)
            return true
        } catch {
            problem = "Could not save your draft. \(error.localizedDescription)"
            return false
        }
    }

    private func loadChoices() async {
        guard let client = session.client, let scope, scope == session.catalogScope else { return }
        loading = true
        loadProblem = nil
        defer { loading = false }
        do {
            async let machines = client.platforms(domain: domain, libraryID: scope.library)
            async let leaves = client.categories(domain: domain, libraryID: scope.library)
            async let headings = client.categoryBranches(domain: domain, libraryID: scope.library)
            async let places = client.locations(libraryID: scope.library)
            let result = try await (machines, leaves, headings, places)
            guard scope == session.catalogScope, !Task.isCancelled else { return }
            (platforms, categories, categoryBranches, locations) = result
            if draft.platformID == nil, platforms.count == 1 { draft.platformID = platforms[0].id }
        } catch {
            guard !Task.isCancelled else { return }
            loadProblem = error.localizedDescription
        }
    }

    private func checkLibrary() async {
        guard let client = session.client, let scope, scope == session.catalogScope, !saving else { return }
        saving = true
        defer { saving = false }
        problem = nil
        matches = nil
        do {
            var candidates: [Item] = []
            var page = 1
            while true {
                let result = try await client.items(domain: domain, libraryID: scope.library,
                                                    search: draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                                                    page: page, status: draft.status)
                candidates += result.items.filter { draft.matches($0) }
                if page >= result.pages { break }
                page += 1
            }
            guard scope == session.catalogScope else { return }
            matches = candidates
        } catch {
            problem = "Could not check the library. \(error.localizedDescription)"
        }
    }

    private func checkPhotos(_ item: Item) async {
        guard let client = session.client, scope == session.catalogScope, !saving else { return }
        saving = true
        defer { saving = false }
        newPhotoCount = nil
        do {
            let photos = try await client.images(itemID: item.id)
            guard scope == session.catalogScope else { return }
            newPhotoCount = photos.filter { draft.photoIDsBeforeUpload?.contains($0.id) != true }.count
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }

    private func resolvePhoto(keep: Bool) {
        if !keep { draft.photos.removeAll { $0.id == draft.unconfirmedPhoto } }
        draft.unconfirmedPhoto = nil
        draft.photoIDsBeforeUpload = nil
        newPhotoCount = nil
        if persist() { save() }
    }

    private func save() {
        guard canSave, let client = session.client, let scope else { return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do {
                let keyedWrites = try await client.supportsIdempotentWrites()
                guard scope == session.catalogScope else { return }
                if !keyedWrites && (draft.creationKey != nil || draft.keyedPhoto != nil) {
                    problem = "The server no longer advertises safe retries. Restore the server's retry support to resume this save."
                    return
                }
                let created: Item
                if let existing = draft.created {
                    created = existing
                } else {
                    guard let platformID = draft.platformID, let categoryID = draft.categoryID else { return }
                    var fields: [String: Any] = [
                        "title": draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
                        "library_id": scope.library,
                        "platform_id": platformID,
                        "category_id": categoryID,
                        "condition": draft.condition.rawValue,
                        "status": draft.status.rawValue,
                    ]
                    let code = draft.barcode.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !code.isEmpty { fields["barcode"] = code }
                    if let locationID = draft.locationID { fields["location_id"] = locationID }
                    let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !notes.isEmpty { fields["notes"] = notes }
                    let alreadyPending = draft.creationUnconfirmed
                    draft.creationUnconfirmed = true
                    if keyedWrites && draft.creationKey == nil { draft.creationKey = UUID() }
                    guard persist() else {
                        if !alreadyPending {
                            draft.creationUnconfirmed = false
                            draft.creationKey = nil
                        }
                        return
                    }
                    do {
                        created = try await client.createItem(fields, operationID: draft.creationKey)
                    } catch let failure as APIClient.Failure {
                        if failure.writeWasRejected && !alreadyPending {
                            draft.creationUnconfirmed = false
                            draft.creationKey = nil
                            _ = persist()
                        }
                        throw failure
                    }
                    draft.created = created
                    draft.creationKey = nil
                    draft.creationUnconfirmed = false
                    guard persist() else { return }
                }

                let pendingPhoto = draft.keyedPhoto
                let orderedPhotos = draft.photos.sorted { lhs, rhs in
                    lhs.id == pendingPhoto && rhs.id != pendingPhoto
                }
                for photo in orderedPhotos {
                    guard scope == session.catalogScope else { return }
                    if !keyedWrites {
                        let previous = try await client.images(itemID: created.id)
                        guard scope == session.catalogScope else { return }
                        draft.photoIDsBeforeUpload = Set(previous.map(\.id))
                    }
                    draft.unconfirmedPhoto = photo.id
                    draft.keyedPhoto = keyedWrites ? photo.id : nil
                    guard persist() else { return }
                    do {
                        _ = try await client.uploadImage(itemID: created.id, data: photo.data,
                                                         filename: photo.filename, kind: .other, caption: "",
                                                         operationID: draft.keyedPhoto)
                    } catch let failure as APIClient.Failure {
                        if failure.writeWasRejected && photo.id != pendingPhoto {
                            draft.unconfirmedPhoto = nil
                            draft.keyedPhoto = nil
                            draft.photoIDsBeforeUpload = nil
                            _ = persist()
                        }
                        throw failure
                    }
                    draft.photos.removeAll { $0.id == photo.id }
                    draft.unconfirmedPhoto = nil
                    draft.keyedPhoto = nil
                    draft.photoIDsBeforeUpload = nil
                    guard persist() else { return }
                }

                try scope.remove(draftKey)
                restored = false
                guard scope == session.catalogScope else { return }
                onCreated(created)
                dismiss()
            } catch {
                problem = error.localizedDescription
                if scope == session.catalogScope,
                   case let .signedOut(reason) = error as? APIClient.Failure {
                    session.signedOutByServer(reason)
                    dismiss()
                }
            }
        }
    }
}
