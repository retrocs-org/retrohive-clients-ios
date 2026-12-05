import SwiftUI
import UIKit

/// The first screen: the mark, an address, a username and a password.
///
/// Kept from the version before this, because it was the one screen that was
/// right. What changed is behind it - the sign-in now asks the current API for a
/// read-only token and stores one session rather than a list of them.
struct SignInView: View {
    @Environment(\.palette) private var palette
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?

    @FocusState private var focus: Field?
    private enum Field { case address, username, password }

    private var canSubmit: Bool {
        !busy && !address.trimmingCharacters(in: .whitespaces).isEmpty
             && !username.trimmingCharacters(in: .whitespaces).isEmpty
             && !password.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Wordmark(size: 44)
                    .padding(.top, 48)

                Text("Sign in to your instance")
                    .font(.subheadline)
                    .foregroundStyle(palette.dim)

                // Why the last session ended, when it ended by itself.
                //
                // Without this, a revoked token drops somebody back at a sign-in
                // screen with no explanation - which reads as the app having
                // forgotten them rather than as a decision somebody made on the
                // web.
                if let ended = session.endedReason {
                    Text(ended)
                        .font(.footnote)
                        .foregroundStyle(palette.dim)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }

                VStack(spacing: 12) {
                    field("Address", text: $address, focus: .address,
                          hint: "retrohive.example.com")
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    field("Username", text: $username, focus: .username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    secureField("Password", text: $password)
                }

                if let problem {
                    // The server's own words, not a translation of them. It knows
                    // whether the password was wrong, the address unreachable or
                    // the address unconfirmed, and each has a different fix.
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(palette.bad)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: submit) {
                    HStack {
                        if busy { ProgressView().controlSize(.small) }
                        Text(busy ? "Signing in…" : "Sign in")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)

                // What this device will be able to do, which is what somebody
                // signing a phone in wants to know. Not "it cannot change
                // anything" - that was true while this was a browser and stopped
                // being true when editing arrived, and a sign-in screen making a
                // promise the app no longer keeps is worse than saying nothing.
                Text("Browse your catalogue, and edit what your account may.")
                    .font(.caption)
                    .foregroundStyle(palette.faint)
                    .multilineTextAlignment(.center)

                Spacer(minLength: 40)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        // As a sheet - adding a second instance - this is the whole screen and
        // painted nothing, so it fell through to system black. As the root it
        // sat on the background RootView paints and looked right by accident.
        .background(palette.base.ignoresSafeArea())
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>,
                       focus f: Field, hint: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2).tracking(1.2)
                .foregroundStyle(palette.dim)
            TextField(hint.isEmpty ? label : hint, text: text)
                .focused($focus, equals: f)
                .padding(10)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder
    private func secureField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2).tracking(1.2)
                .foregroundStyle(palette.dim)
            SecureField(label, text: text)
                .textContentType(.password)
                .focused($focus, equals: .password)
                .onSubmit(submit)
                .padding(10)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func submit() {
        guard canSubmit else { return }
        guard let root = APIClient.apiRoot(from: address) else {
            // Two different refusals, because they need two different answers.
            //
            // "That does not look like a web address" is wrong for
            // `http://retrohive.example`: the address is fine and the scheme is
            // the problem. iOS will not make the request at all, so saying so
            // here is the only chance to explain it - at connect time it arrives
            // as an ordinary network failure and reads as a server that is down.
            problem = address.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("http://")
                ? "This app can only reach an instance over https. Ask whoever runs it for the https address."
                : "That does not look like a web address."
            return
        }
        busy = true
        problem = nil
        Task {
            do {
                // Read on the main actor, which is where this Task already
                // runs - `await` on a main-actor property from inside a
                // main-actor context is a warning about an await that does
                // nothing, not a hop.
                let device = UIDevice.current.name
                let answer = try await APIClient.signIn(
                    root: root,
                    username: username.trimmingCharacters(in: .whitespaces),
                    password: password,
                    device: device)
                try session.signIn(address: address, token: answer.token,
                                   accountName: answer.user.name, userID: answer.user.id)
                // Only after it is stored. Clearing the field first and then
                // failing to store would leave somebody looking at an empty
                // form with no idea whether it worked.
                password = ""
                // After the store succeeded, not deferred from before it: a
                // `defer` here would fire on the way out of a failed sign-in too,
                // closing the sheet on somebody who still needs to see why it
                // did not work.
                //
                // Matters only when this is a sheet - adding a second instance
                // presents this screen over a signed-in app. As the root screen
                // there is nothing to dismiss and the call is harmless.
                dismiss()
            } catch is CancellationError {
                // Nothing to say. The screen is going away.
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            busy = false
        }
    }
}
