import SwiftUI
import PhotosUI

/// Who is signed in, and where.
///
/// Read-only. Everything on it is editable on the web client, and a phone that
/// offers to change an email address needs the confirmation flow behind it -
/// which is a screen of its own rather than a field on this one.
///
/// What it is for is answering "which account is this, on which instance" -
/// a real question for somebody with a personal shelf and a club's, and one the
/// menu could only answer with a username.
struct ProfileView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var profile: Profile?
    @State private var loading = true
    @State private var editingName = false
    @State private var name = ""
    @State private var editingEmail = false
    @State private var email = ""
    @State private var changingPassword = false
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var picking = false
    @State private var takingPhoto = false
    @State private var working = false
    @State private var problem: String?
    @State private var note: String?
    @State private var chosen: PhotosPickerItem?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Avatar(url: profile?.avatar, initials: profile?.initials ?? "?", size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(profile?.name ?? session.accountName ?? "—")
                            .font(.headline)
                            .foregroundStyle(palette.text)
                        if let username = profile?.username, username != profile?.name {
                            Text("@\(username)").font(.footnote).foregroundStyle(palette.dim)
                        }
                        if let role = profile?.role, !role.isEmpty {
                            Text(role.capitalized).font(.footnote).foregroundStyle(palette.faint)
                        }
                    }
                }
                .padding(.vertical, 4)

                // The picture, changed from here.
                //
                // Camera and library both, because half the time somebody is
                // taking one now and half the time it is already on the phone -
                // and offering only the library means going out to the camera
                // and back for the other half.
                Menu {
                    Button {
                        takingPhoto = true
                    } label: {
                        Label("Take a photo", systemImage: "camera")
                    }
                    Button {
                        picking = true
                    } label: {
                        Label("Choose from library", systemImage: "photo")
                    }
                    if profile?.avatar != nil {
                        Button("Remove", role: .destructive) { removeAvatar() }
                    }
                } label: {
                    Text(profile?.avatar == nil ? "Add a picture" : "Change picture")
                }
                .disabled(working)
            }
            .listRowBackground(palette.surface)

            Section("Account") {
                // Editable now, one field at a time.
                //
                // The engine reads each key separately and a password wants the
                // current one beside it, so a form posting everything at once
                // would ask it to re-save what it already has - and would make
                // changing a display name a password prompt.
                Button {
                    name = profile?.displayName ?? ""
                    editingName = true
                } label: {
                    editable("Name", profile?.name ?? "—")
                }
                .disabled(working)

                Button {
                    email = profile?.email ?? ""
                    editingEmail = true
                } label: {
                    editable("Email", profile?.email ?? "Not set")
                }
                .disabled(working)

                // Worth saying, because an unverified address is why a
                // notification never arrived.
                if profile?.emailVerified == false, (profile?.email ?? "").isEmpty == false {
                    Text("Not confirmed yet.")
                        .font(.footnote)
                        .foregroundStyle(palette.warn)
                }

                Button {
                    currentPassword = ""
                    newPassword = ""
                    changingPassword = true
                } label: {
                    editable("Password", "••••••••")
                }
                .disabled(working)

                // The username is not among them. The engine says so - other
                // people's library memberships point at it by sight, and
                // renaming one quietly is a different job from editing a
                // profile.
                if let username = profile?.username { row("Username", "@\(username)") }
                if let joined = profile?.createdAt { row("Joined", shortDate(joined)) }
                if let seen = profile?.lastLoginAt { row("Last signed in", shortDate(seen)) }
            }
            .listRowBackground(palette.surface)

            if let note {
                Section {
                    Text(note).font(.footnote).foregroundStyle(palette.good)
                }
                .listRowBackground(palette.surface)
            }
            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
                .listRowBackground(palette.surface)
            }

            Section {
                if let address = session.address {
                    row("Address", address)
                }
                row("Libraries", String(session.libraries.count))
            } header: {
                Text("This instance")
            } footer: {
                // Was "your name, photograph and email are changed on the web
                // client" - on a screen that changes all three, and the password
                // besides. It sent people away from the thing they were already
                // holding.
                Text("Your account on this instance. Sign out from App access.")
                    .foregroundStyle(palette.faint)
            }
            .listRowBackground(palette.surface)

        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .alert("Your name", isPresented: $editingName) {
            TextField("Name", text: $name)
            Button("Save") { save(displayName: name) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("What other people see. Your username does not change.")
        }
        .alert("Your email", isPresented: $editingEmail) {
            TextField("Email", text: $email)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
            Button("Save") { save(email: email) }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Changing it means confirming the new address before mail is sent there.")
        }
        .alert("New password", isPresented: $changingPassword) {
            SecureField("Current password", text: $currentPassword)
            SecureField("New password", text: $newPassword)
            Button("Save") { save(password: newPassword, current: currentPassword) }
            Button("Cancel", role: .cancel) { }
        } message: {
            // Asked for because the engine asks for it, and saying so beforehand
            // is better than a refusal afterwards.
            Text("The current one is needed to set a new one.")
        }
        .fullScreenCover(isPresented: $takingPhoto) {
            // The same picker the photo screen uses - it dismisses itself and
            // hands back the data, so there is nothing to reset here.
            CameraPicker { data in uploadAvatar(data) }
                .ignoresSafeArea()
        }
        .photosPicker(isPresented: $picking, selection: $chosen, matching: .images)
        .onChange(of: chosen) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    uploadAvatar(data)
                }
                chosen = nil
            }
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task { await load() }
    }

    /// Read the profile.
    ///
    /// A function rather than three lines inside `.task`, because saving a
    /// field, uploading a picture and removing one all have to read it again -
    /// an email change leaves the address unconfirmed, and a page still showing
    /// what was typed would not say so.
    private func load() async {
        profile = try? await session.client?.profile()
        loading = false
    }

    /// A row that leads somewhere, as against one that only says something.
    @ViewBuilder
    private func editable(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(palette.dim)
            Spacer()
            Text(value).foregroundStyle(palette.text).lineLimit(1)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(palette.faint)
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(palette.dim)
            Spacer()
            Text(value).foregroundStyle(palette.text).multilineTextAlignment(.trailing)
        }
    }

    /// Save one field, and re-read what the server made of it.
    ///
    /// Re-read rather than assumed: an email change leaves the address
    /// unconfirmed, and a page still showing what was typed would not say so.
    private func save(displayName: String? = nil, email: String? = nil,
                      password: String? = nil, current: String? = nil) {
        guard let client = session.client else { return }
        working = true
        problem = nil
        note = nil
        Task {
            do {
                try await client.updateProfile(displayName: displayName, email: email,
                                               password: password, currentPassword: current)
                await load()
                note = password != nil ? "Password changed." : "Saved."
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
            working = false
        }
    }

    private func uploadAvatar(_ data: Data) {
        guard let client = session.client else { return }
        working = true
        problem = nil
        note = nil
        Task {
            do {
                try await client.uploadAvatar(data: data, filename: "avatar.jpg")
                await load()
                // Said, because an instance can hold new pictures for approval -
                // and somebody whose face has not changed should know why.
                note = "Picture sent."
            } catch let error as APIClient.Failure {
                problem = error.errorDescription
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }

    private func removeAvatar() {
        guard let client = session.client else { return }
        working = true
        Task {
            try? await client.deleteAvatar()
            await load()
            working = false
        }
    }

    /// The date part alone. A profile says when somebody joined, not at what
    /// minute.
    private func shortDate(_ iso: String) -> String {
        String(iso.prefix(10))
    }
}

/// Somebody's photograph, or their initials.
///
/// Initials rather than a silhouette: a shared shelf has several people on it,
/// and two grey outlines look like the same person.
struct Avatar: View {
    let url: String?
    let initials: String
    var size: CGFloat = 30

    @Environment(\.palette) private var palette

    var body: some View {
        Group {
            if let url, let link = URL(string: url) {
                // `AnimatedImage` rather than `AsyncImage`.
                //
                // AsyncImage shows the first frame of a GIF and stops. The engine
                // takes trouble to keep an avatar animated - it counts the frames
                // and resizes with Imagick rather than flattening - so a client
                // that shows a still is the only thing in the chain undoing that.
                //
                // Still pictures go through the same view and behave as before:
                // one frame is an animation of length one.
                AnimatedImage(url: link) { letters }
            } else {
                letters
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(palette.line, lineWidth: 1))
    }

    private var letters: some View {
        ZStack {
            palette.surfaceAlt
            Text(initials)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(palette.dim)
        }
    }
}
