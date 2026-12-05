import SwiftUI
import PhotosUI

/// The photographs on an entry: what is there, and adding one.
///
/// Taking and choosing are both offered. A box on a shelf is photographed there
/// and then; a scan already on the phone was made at a desk with better light,
/// and refusing it would mean retaking a picture that already exists.
struct PhotosView: View {
    let item: Item
    /// Told when the pictures changed, so the entry behind reloads.
    ///
    /// A photograph becomes the cover, and the cover is on the entry and on the
    /// row in the list - neither of which is looking at this screen. Without
    /// this somebody adds a picture, goes back, and sees the placeholder they
    /// were trying to replace.
    var onChanged: () -> Void = { }

    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var images: [ItemImage] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var loadProblem: String?

    /// The picked or captured image, held while its kind and caption are chosen.
    /// Uploading straight from the picker would file every photograph as "Other"
    /// with no caption, which is the state somebody then has to correct one at a
    /// time.
    @State private var pending: (data: Data, name: String)?
    @State private var kind: ImageKind = .box_front

    /// The first kind this entry has no photograph of.
    ///
    /// Somebody photographing a boxed release works through it in order - front,
    /// back, spine, then what is inside - and the picker defaulted to Box front
    /// every time. Two photographs in one sitting both arrived as Box front,
    /// which is a correction somebody then makes one at a time.
    ///
    /// Falls back to `.other` when every kind is taken, rather than to
    /// `.box_front`: a shelf that has all nine is one where the next picture is
    /// genuinely something else.
    private var firstUnused: ImageKind {
        let taken = Set(images.compactMap { $0.kind })
        return ImageKind.allCases.first { !taken.contains($0.rawValue) } ?? .other
    }
    @State private var caption = ""
    @State private var uploading = false

    @State private var photoItem: PhotosPickerItem?
    /// Whether the library is open. Raised by a menu row rather than by the
    /// picker itself - see the menu below.
    @State private var picking = false
    @State private var takingPhoto = false

    var body: some View {
        List {
            if let pending {
                Section("Ready to add") {
                    if let ui = UIImage(data: pending.data) {
                        Image(uiImage: ui)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Picker("What it is", selection: $kind) {
                        ForEach(ImageKind.allCases) { Text($0.label).tag($0) }
                    }
                    TextField("Caption", text: $caption)
                        .foregroundStyle(palette.text)
                }
                .listRowBackground(palette.surface)

                // Filled buttons, at the end, in the order the decision is made.
                //
                // These were two rows of tinted text among the fields above -
                // which in a List reads as more settings rather than as the two
                // things that end this screen. A confirmation should look like a
                // button and sit after what it is confirming.
                Section {
                    Button {
                        upload()
                    } label: {
                        Text(uploading ? "Adding…" : "Add this photo")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.accent, in: Capsule())
                            .foregroundStyle(palette.crust)
                    }
                    .buttonStyle(.plain)
                    .disabled(uploading)

                    Button {
                        clearPending()
                    } label: {
                        Text("Discard")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.surfaceAlt, in: Capsule())
                            .foregroundStyle(palette.bad)
                    }
                    .buttonStyle(.plain)
                    .disabled(uploading)
                }
                .listRowBackground(palette.base)
                .listRowSeparator(.hidden)
            }

            if loading || images.isEmpty {
                Section {
                    if loading {
                        HStack { ProgressView().controlSize(.small); Text("Loading…") }
                    } else {
                        Text("No photographs yet.")
                            .foregroundStyle(palette.faint)
                    }
                }
                .listRowBackground(palette.surface)
            }

            // The publisher's, and yours, told apart - as the web client tells
            // them apart and as the engine has recorded them all along. A scan
            // of a box and a photograph of a worn copy in one strip look equally
            // authoritative and are not.
            //
            // Each drawn only when it has something. A heading over an empty
            // list reads as a failure to load - and the first version of this
            // showed the publisher's heading on an entry whose only pictures
            // were somebody's own, which is worse: it said the photographs were
            // stock when they were not.
            ForEach(sections, id: \.title) { section in
                Section {
                    ForEach(section.images) { image in
                        row(image)
                    }
                } header: {
                    Text(section.title)
                } footer: {
                    if section.images.contains(where: \.waiting) {
                        // The engine decides this from the instance's setting,
                        // so the app reports what came back rather than
                        // predicting it.
                        Text("A photograph marked waiting is not visible to others until a curator approves it.")
                            .foregroundStyle(palette.faint)
                    }
                }
                .listRowBackground(palette.surface)
            }

            if let loadProblem {
                Section {
                    Text(loadProblem).font(.footnote).foregroundStyle(palette.bad)
                    Button("Retry loading photos") { Task { await load() } }
                }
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
        .navigationTitle("Photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                // Hidden while a photograph is waiting, not shown greyed.
                //
                // A disabled + on a screen that is asking somebody to accept or
                // discard reads as a control that has stopped working. The way
                // to add another is to finish with this one, which the buttons
                // below already say.
                if pending == nil {
                    Menu {
                        Button {
                            takingPhoto = true
                        } label: {
                            Label("Take a photo", systemImage: "camera")
                        }
                        // A plain button that raises a flag, not a PhotosPicker.
                        //
                        // A `PhotosPicker` inside a `Menu` draws its label as a
                        // row and then does nothing when tapped: the menu closes
                        // and takes the picker's presentation with it. This is
                        // what "Choose from photos does nothing" was.
                        //
                        // `.photosPicker(isPresented:)` on the view instead,
                        // which is what ProfileView already does and where the
                        // avatar picker works.
                        Button {
                            picking = true
                        } label: {
                            Label("Choose from photos", systemImage: "photo.on.rectangle")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraPicker { data in
                pending = (data, "photo-\(Int(Date().timeIntervalSince1970)).jpg")
                kind = firstUnused
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $picking, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, new in
            guard let new else { return }
            Task {
                if let data = try? await new.loadTransferable(type: Data.self) {
                    pending = (data, "photo-\(Int(Date().timeIntervalSince1970)).jpg")
                    // Chosen when the picture arrives rather than when the screen
                    // opens: the list has loaded by then, and it is what the
                    // answer depends on.
                    kind = firstUnused
                }
                // Cleared so the same picture can be picked twice - two
                // photographs of one box back is a thing somebody does.
                photoItem = nil
            }
        }
        .task { await load() }
    }

    /// The publisher's own pictures, and what to call them here.
    ///
    /// The same four names the web client uses, from the same domain - somebody
    /// moving between the two should meet one vocabulary, not two.
    private var official: [ItemImage] { images.filter { $0.provenance == "official" } }
    private var personal: [ItemImage] { images.filter { $0.provenance != "official" } }

    /// The two strips, in order, and only the ones with something in them.
    ///
    /// Built as a list rather than written out twice: the empty check, the
    /// heading and the waiting footer are the same in both, and the version that
    /// wrote them out separately put one of the two inside the wrong block - so
    /// somebody's own photographs only appeared while a new one was waiting to
    /// be added.
    private var sections: [(title: String, images: [ItemImage])] {
        [(officialLabel, official), (personalLabel, personal)]
            .filter { !$0.1.isEmpty }
            .map { (title: $0.0, images: $0.1) }
    }

    private var officialLabel: String {
        switch item.domain {
        case "hardware": return "Stock photos"
        case "video":    return "Cover art"
        case "audio":    return "Sleeve art"
        default:         return "Release artwork"
        }
    }

    private var personalLabel: String {
        item.domain == "hardware" ? "User photos" : "User photos and scans"
    }

    /// A picture was added, moved or removed.
    ///
    /// What is on disk for these addresses is no longer what is at them: a cover
    /// set or removed changes which file an entry points at, and the address of
    /// a file shown before is one the cache already holds. So the browse row and
    /// the entry kept drawing the old picture until the app was restarted, which
    /// is when the memory cache went with it.
    ///
    /// `AsyncImage` has no cache of its own to clear - it uses the shared
    /// `URLCache`, which is the one to empty.
    private func picturesChanged() {
        URLCache.shared.removeAllCachedResponses()
        onChanged()
    }

    @ViewBuilder
    private func row(_ image: ItemImage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // The picture itself, at the width it has.
            //
            // This was a 52pt square beside the text, which on a photograph of a
            // box is a thumbnail of a corner - somebody looking for "which one is
            // the spine" could not tell from it. A list of photographs should
            // mostly be photographs.
            //
            // `display` rather than `thumb`: the thumbnail is cropped square by
            // the engine, and a box is not square.
            if let url = (image.display ?? image.thumb).flatMap(URL.init(string:)) {
                AsyncImage(url: url) { picture in
                    picture.resizable().scaledToFit()
                } placeholder: {
                    ZStack {
                        palette.surfaceAlt
                        ProgressView().controlSize(.small)
                    }
                    .frame(height: 140)
                }
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 220)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ImageKind(rawValue: image.kind ?? "other")?.label ?? "Other")
                    .foregroundStyle(palette.text)
                if let caption = image.caption, !caption.isEmpty {
                    Text(caption).font(.footnote).foregroundStyle(palette.dim)
                }
                if image.waiting {
                    Text("Waiting for approval")
                        .font(.footnote)
                        .foregroundStyle(palette.warn)
                }
            }
                Spacer()
                if image.isPrimary == true {
                    Image(systemName: "star.fill").foregroundStyle(palette.accent)
                }
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            Button("Delete", role: .destructive) { remove(image) }
        }
        .swipeActions(edge: .leading) {
            // A photograph waiting for approval cannot be the cover: it is not
            // visible to anybody else yet, so making it the cover would show a
            // gap where the picture is.
            if image.isPrimary != true && !image.waiting {
                Button("Cover") { makeCover(image) }.tint(palette.accent)
            }
        }
    }

    private func clearPending() {
        pending = nil
        caption = ""
        // Not `.box_front`: after an upload the list has one more picture in it,
        // so the next unused kind is the useful guess and the old default would
        // be the one just used.
        kind = firstUnused
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        defer { loading = false }
        do {
            images = try await client.images(itemID: item.id)
            loadProblem = nil
        } catch {
            if !Task.isCancelled { loadProblem = error.localizedDescription }
        }
    }

    private func upload() {
        guard let pending, let client = session.client else { return }
        uploading = true
        problem = nil
        Task {
            do {
                _ = try await client.uploadImage(itemID: item.id, data: pending.data,
                                                 filename: pending.name,
                                                 kind: kind, caption: caption)
                // Reloaded first, then cleared. `clearPending()` guesses the
                // next kind from what the entry has, and doing it before the
                // list has caught up would guess from a list missing the picture
                // just added - offering the kind that was used a moment ago.
                await load()
                clearPending()
                picturesChanged()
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
            uploading = false
        }
    }

    /// Adding, covering and deleting all change what the entry shows - a cover
    /// most obviously, but a deleted cover changes it too.
    private func makeCover(_ image: ItemImage) {
        changePhotos { client in
            _ = try await client.updateImage(id: image.id, changes: ["is_primary": true])
        }
    }

    private func remove(_ image: ItemImage) {
        changePhotos { client in
            try await client.deleteImage(id: image.id)
        }
    }

    private func changePhotos(_ change: @escaping (APIClient) async throws -> Void) {
        guard let client = session.client else { return }
        problem = nil
        Task {
            await Self.applyPhotoChange({
                try await change(client)
            }, onSuccess: {
                await load()
                picturesChanged()
            }, onFailure: { problem = $0 })
        }
    }

    @MainActor
    static func applyPhotoChange(_ change: () async throws -> Void,
                                 onSuccess: () async -> Void,
                                 onFailure: (String) -> Void) async {
        do {
            try await change()
            await onSuccess()
        } catch {
            if !Task.isCancelled { onFailure(error.localizedDescription) }
        }
    }
}

/// The system camera.
///
/// `UIImagePickerController` rather than a capture session of our own: this
/// wants one photograph with the usual controls - flash, the shutter, retake -
/// and rebuilding that is work with nothing to show for it.
struct CameraPicker: UIViewControllerRepresentable {
    let onTaken: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            // JPEG at full quality, which is as close to the original as this
            // path offers: the picker hands back a UIImage rather than the file,
            // so there is no untouched original to forward.
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 1.0) {
                parent.onTaken(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
