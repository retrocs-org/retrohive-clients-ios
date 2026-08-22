import SwiftUI

/// How somebody wants to be told things.
///
/// Two switches per kind, because in-app and by mail are separate channels -
/// wanting a badge without an email is the ordinary case, and one setting for
/// both would force a choice nobody meant to make.
struct NotificationsView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var prefs: [NotificationPref] = []
    /// What was there when the page loaded, so only real changes are sent.
    @State private var original: [String: String] = [:]
    /// Mail that is not configured cannot be sent. Reported by the engine rather
    /// than guessed at, and the column is disabled rather than hidden - hiding it
    /// would leave somebody wondering where their email setting went.
    @State private var mailEnabled = true
    @State private var loading = true
    @State private var saving = false
    @State private var problem: String?

    var body: some View {
        List {
            if loading {
                Section {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                }
                .listRowBackground(palette.surface)
            }

            ForEach($prefs) { $pref in
                Section {
                    Toggle("In the app", isOn: $pref.inApp)
                    Toggle("By email", isOn: $pref.byMail)
                        .disabled(!mailEnabled)
                } header: {
                    Text(pref.label)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let description = pref.description, !description.isEmpty {
                            Text(description)
                        }
                        if !mailEnabled {
                            Text("This instance does not send mail.")
                        }
                    }
                    .foregroundStyle(palette.faint)
                }
                .listRowBackground(palette.surface)
            }

            if !loading && prefs.isEmpty {
                Section {
                    Text("There is nothing to be notified about yet.")
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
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
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save") { save() }
                    .disabled(saving || changed().isEmpty)
            }
        }
        .task { await load() }
    }

    /// A pair of switches, in the one shape a comparison can use.
    private func snapshot(_ pref: NotificationPref) -> String {
        "\(pref.inApp ? 1 : 0)\(pref.byMail ? 1 : 0)"
    }

    /// Only the kinds somebody touched.
    ///
    /// The engine lays what arrives over the current set, so sending one kind
    /// changes that kind - unlike the web form, which posts checkboxes and means
    /// "everything not here is off".
    private func changed() -> [String: [String: Bool]] {
        var out: [String: [String: Bool]] = [:]
        for pref in prefs where snapshot(pref) != original[pref.kind] {
            out[pref.kind] = ["in_app": pref.inApp, "by_mail": pref.byMail]
        }
        return out
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        do {
            let answer = try await client.notificationPrefs()
            prefs = answer.prefs
            mailEnabled = answer.mailEnabled
            original = [:]
            for pref in prefs { original[pref.kind] = snapshot(pref) }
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
        loading = false
    }

    private func save() {
        let payload = changed()
        guard !payload.isEmpty, let client = session.client else { return }
        saving = true
        problem = nil
        Task {
            do {
                try await client.updateNotificationPrefs(payload)
                // Re-read, so the page agrees with what was stored. A kind that
                // was inheriting a default is explicit afterwards, which is a
                // real change the answer carries and this would otherwise miss.
                await load()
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
