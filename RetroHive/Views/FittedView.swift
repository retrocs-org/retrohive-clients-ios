import SwiftUI

/// What is fitted to a machine, and what could be.
///
/// The engine has already applied the fitting rules - a candidate it returns is
/// one it would accept - so this offers a list rather than deciding what a Zorro
/// slot will take. A client second-guessing that would be a second opinion
/// nobody asked for and the wrong one.
struct FittedView: View {
    let item: Item
    /// Told when something changed, so the entry behind reloads its list.
    let onChanged: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var links: ItemLinks?
    @State private var candidates: [Item] = []
    @State private var loading = true
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                if loading {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                } else if (links?.contains ?? []).isEmpty {
                    Text("Nothing is fitted to this yet.")
                        .font(.footnote).foregroundStyle(palette.faint)
                }
                ForEach(links?.contains ?? []) { link in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(link.title).foregroundStyle(palette.text)
                            if let note = link.note, !note.isEmpty {
                                Text(note).font(.footnote).foregroundStyle(palette.faint)
                            }
                        }
                        Spacer()
                        Button("Remove", role: .destructive) { remove(link) }
                            .font(.footnote)
                            .disabled(working)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Fitted")
            }
            .listRowBackground(palette.surface)

            Section {
                if !loading && candidates.isEmpty {
                    // Two different situations, and the difference matters: a
                    // shelf with no cards on it is not the same as a machine
                    // nothing fits.
                    Text("Nothing on this shelf fits this machine. A peripheral has to be "
                         + "catalogued before it can be installed.")
                        .font(.footnote).foregroundStyle(palette.faint)
                }
                ForEach(candidates) { candidate in
                    Button {
                        add(candidate)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.title).foregroundStyle(palette.text)
                                if let platform = candidate.platform?.name {
                                    Text(platform).font(.footnote).foregroundStyle(palette.dim)
                                }
                            }
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .disabled(working)
                }
            } header: {
                Text("Could be fitted")
            } footer: {
                Text("Only what the catalogue says will fit is offered.")
                    .foregroundStyle(palette.faint)
            }
            .listRowBackground(palette.surface)

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
                .listRowBackground(palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Installed peripherals")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        // Both, because fitting one changes the other - a card that has just
        // gone in is no longer a candidate, and one taken out becomes one again.
        async let fitted = client.links(itemID: item.id)
        async let could = client.linkCandidates(itemID: item.id)
        links = try? await fitted
        candidates = (try? await could) ?? []
        loading = false
    }

    private func add(_ candidate: Item) {
        act { try await $0.addLink(itemID: item.id, otherID: candidate.id) }
    }

    private func remove(_ link: ItemLink) {
        act { try await $0.removeLink(itemID: item.id, linkID: link.linkId) }
    }

    /// One path for both, since they differ only in the call.
    private func act(_ body: @escaping (APIClient) async throws -> Void) {
        guard let client = session.client else { return }
        working = true
        problem = nil
        Task {
            do {
                try await body(client)
                await load()
                onChanged()
            } catch let error as APIClient.Failure {
                if case let .signedOut(reason) = error {
                    session.signedOutByServer(reason)
                    dismiss()
                } else {
                    // The engine refuses a fitting it does not like with a
                    // reason - "that card does not fit this machine" - which is
                    // worth showing rather than replacing with a generic failure.
                    problem = error.errorDescription
                }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}
