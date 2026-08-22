import SwiftUI

/// What has happened, addressed to this account.
///
/// The web client's notification centre, which is a different thing from the
/// notification *settings* that used to be under this name - one is a list of
/// events and the other is a form about which events to raise. Somebody opening
/// "Notifications" wants to know what happened, not to configure it.
///
/// The settings are under this app, with the other things about this copy.
struct NoticesView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette

    @State private var notices: [Notice] = []
    @State private var unread = 0
    @State private var loading = true
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        List {
            if loading {
                Section {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                }
                .listRowBackground(palette.surface)
            } else if notices.isEmpty {
                Section {
                    Text("Nothing has happened yet.")
                        .font(.footnote)
                        .foregroundStyle(palette.faint)
                }
                .listRowBackground(palette.surface)
            }

            ForEach(notices) { notice in
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 8) {
                            // A dot rather than bold text: an unread notice and a
                            // read one differ by one fact, and restyling the
                            // whole row to say so makes a list of them look like
                            // two kinds of thing.
                            Circle()
                                .fill(notice.read ? .clear : palette.accent)
                                .frame(width: 7, height: 7)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(notice.subject)
                                    .foregroundStyle(palette.text)
                                if let body = notice.body, !body.isEmpty {
                                    Text(body)
                                        .font(.footnote)
                                        .foregroundStyle(palette.dim)
                                }
                                if let when = notice.createdAt {
                                    Text(String(when.prefix(10)))
                                        .font(.caption2)
                                        .foregroundStyle(palette.faint)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Reading one is the only thing a phone can do with it.
                        // The link a notice carries is a web route, and guessing
                        // which screen it corresponds to would be this app
                        // inventing a map the engine never gave it.
                        if !notice.read { markRead([notice.id]) }
                    }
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
            if unread > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(working ? "…" : "Mark all read") { markRead(nil) }
                        .disabled(working)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = session.client else { return }
        do {
            let answer = try await client.notices()
            notices = answer.notices
            // Counted here rather than trusted from the meta alone, because the
            // list is what is on screen and the two disagreeing is worse than
            // either being wrong.
            unread = answer.notices.filter { !$0.read }.count
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error { session.signedOutByServer(reason) }
            else { problem = error.errorDescription }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }

    private func markRead(_ ids: [Int]?) {
        guard let client = session.client else { return }
        working = true
        Task {
            do {
                try await client.markNoticesRead(ids)
                await load()
            } catch let error as APIClient.Failure {
                if case let .signedOut(reason) = error { session.signedOutByServer(reason) }
                else { problem = error.errorDescription }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}
