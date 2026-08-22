import SwiftUI

/// Asking the instance's metadata sources about an entry.
///
/// Three steps, because that is what the decision is: which release this is,
/// then which of its fields to take, then take them. Collapsing the middle step
/// would mean a lookup that silently overwrote a year somebody had typed by
/// hand.
struct LookupView: View {
    let item: Item
    /// Which question this is: `details` or `prices`.
    ///
    /// The screen is the same either way - a list of candidates and what each
    /// would give - and the difference is which sources are asked. Carried
    /// rather than inferred so the two buttons on the entry can lead to the same
    /// screen asking different things.
    var kind: String = "details"
    /// Handed the refreshed entry, so the screens behind show what changed.
    let onApplied: (Item) -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var candidates: [MetadataCandidate] = []
    /// How many sources were asked. Zero is a different answer from "asked and
    /// found nothing" - the engine reports it separately for that reason, and a
    /// client that conflates them tells somebody their film does not exist when
    /// nobody looked.
    @State private var consulted: Int?
    @State private var searching = true

    @State private var chosen: MetadataCandidate?
    @State private var fields: [MetadataField] = []
    @State private var take: Set<String> = []
    @State private var images: [MetadataImage] = []
    @State private var takeArt: Set<Int> = []
    /// Whether to keep the prices. On by default: somebody who opened a
    /// valuation lookup and chose a result has already said what they want.
    @State private var takePrices = true
    /// Why a source that ran found nothing, keyed on its name.
    ///
    /// Shown only when there is nothing else to show: a list of results is the
    /// answer, and what the sources that missed were looking for is noise beside
    /// it.
    @State private var notes: [String: String] = [:]
    /// What each chosen picture is, when somebody has said.
    ///
    /// Only the ones changed: a source's own guess is right more often than not -
    /// TMDB knows a poster is a poster - and overriding every one by default
    /// would replace a good guess with this app's.
    @State private var artKind: [Int: String] = [:]
    @State private var loadingFields = false
    @State private var applying = false
    @State private var problem: String?

    var body: some View {
        List {
            if let chosen {
                Section {
                    Text(chosen.title).foregroundStyle(palette.text)
                    if let label = chosen.providerLabel {
                        Text(label).font(.footnote).foregroundStyle(palette.faint)
                    }
                    Button("Choose a different one") { reset() }
                        .disabled(applying)
                } header: {
                    Text("From")
                }
                .listRowBackground(palette.surface)

                // Prices, which are not fields and never go on the entry.
                //
                // A valuation candidate has no fields at all, so without this it
                // fell through to "nothing this entry does not already have" -
                // true, and useless.
                //
                // One decision for the set: "loose $99" is a fact about a market
                // and half a market is not half a fact.
                if !prices.isEmpty {
                    Section {
                        ForEach(Array(prices.enumerated()), id: \.offset) { _, price in
                            HStack {
                                Text(bandLabel(price["band"] as? String ?? ""))
                                    .foregroundStyle(palette.text)
                                Spacer()
                                Text(money(price))
                                    .foregroundStyle(palette.text)
                            }
                            // How much the number is worth believing, in the
                            // source's own words.
                            if let note = volume(price) {
                                Text(note)
                                    .font(.caption2)
                                    .foregroundStyle(palette.faint)
                            }
                        }
                        Toggle("Record these", isOn: $takePrices)
                    } header: {
                        // As published, and said so: these are what the source
                        // quoted before anything is recorded, so they are not
                        // converted. The entry converts them once they are kept.
                        Text("What it fetches, as published")
                    } footer: {
                        Text("Kept as a dated observation rather than written onto the entry.")
                            .foregroundStyle(palette.faint)
                    }
                    .listRowBackground(palette.surface)
                }

                Section {
                    if loadingFields {
                        HStack { ProgressView().controlSize(.small); Text("Reading…") }
                    } else if fields.isEmpty && prices.isEmpty {
                        Text("That result has nothing this entry does not already have.")
                            .font(.footnote)
                            .foregroundStyle(palette.faint)
                    } else {
                        ForEach(fields) { field in
                            Button {
                                toggle(field.field)
                            } label: {
                                fieldRow(field)
                            }
                        }
                    }
                } header: {
                    Text("What to take")
                } footer: {
                    if fields.contains(where: \.wouldReplace) {
                        // Named rather than blocked. Overwriting a year somebody
                        // typed is sometimes exactly right - what matters is that
                        // it is not done quietly.
                        Text("A field marked “replaces” has something in it already.")
                            .foregroundStyle(palette.faint)
                    }
                }
                .listRowBackground(palette.surface)
                if !images.isEmpty {
                    Section {
                        // The pictures, seen rather than counted.
                        //
                        // A lookup that says "3 images" is asking somebody to
                        // trust a source they have not looked at - and the whole
                        // reason to take artwork from TMDB rather than photograph
                        // a box is that the artwork is better, which is a thing
                        // you can only tell by looking.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(images) { image in
                                    VStack(spacing: 5) {
                                        Button {
                                            if image.alreadyHere { return }
                                            if takeArt.contains(image.index) {
                                                takeArt.remove(image.index)
                                            } else {
                                                takeArt.insert(image.index)
                                            }
                                        } label: {
                                            artwork(image)
                                        }
                                        .buttonStyle(.plain)

                                        // Only under the ones being taken. A
                                        // picker on a picture nobody is
                                        // importing is a question about nothing.
                                        if takeArt.contains(image.index) {
                                            Menu {
                                                ForEach(ImageKind.allCases) { k in
                                                    Button {
                                                        artKind[image.index] = k.rawValue
                                                    } label: {
                                                        if kindFor(image) == k.rawValue {
                                                            Label(k.label, systemImage: "checkmark")
                                                        } else {
                                                            Text(k.label)
                                                        }
                                                    }
                                                }
                                            } label: {
                                                HStack(spacing: 2) {
                                                    Text(ImageKind(rawValue: kindFor(image))?.label ?? "Other")
                                                        .lineLimit(1)
                                                    Image(systemName: "chevron.down")
                                                }
                                                .font(.caption2)
                                                .foregroundStyle(palette.accent)
                                            }
                                            .frame(width: 92)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    } header: {
                        Text("Pictures")
                    } footer: {
                        if images.contains(where: \.alreadyHere) {
                            // Shown rather than hidden: knowing the front is
                            // already covered is the answer to "why is nothing
                            // ticked".
                            Text("A picture marked as here is already on this entry.")
                                .foregroundStyle(palette.faint)
                        }
                    }
                    .listRowBackground(palette.surface)
                }
            } else {
                Section {
                    if searching {
                        HStack { ProgressView().controlSize(.small); Text("Asking…") }
                    } else if candidates.isEmpty {
                        Text(emptyMessage).font(.footnote).foregroundStyle(palette.faint)
                    } else {
                        ForEach(candidates) { candidate in
                            Button {
                                pick(candidate)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(candidate.title).foregroundStyle(palette.text)
                                    HStack(spacing: 6) {
                                        if let year = candidate.year {
                                            Text(year).foregroundStyle(palette.dim)
                                        }
                                        if let label = candidate.providerLabel {
                                            Text(label).foregroundStyle(palette.faint)
                                        }
                                    }
                                    .font(.footnote)

                                    // What this result is carrying, before
                                    // opening it.
                                    //
                                    // Two sources can name the same film and one
                                    // have a poster and eight facts while the
                                    // other has a title and a year - and without
                                    // this the only way to tell is to open each
                                    // in turn.
                                    HStack(spacing: 10) {
                                        Label("\(candidate.factCount)", systemImage: "list.bullet")
                                        if candidate.imageCount > 0 {
                                            Label("\(candidate.imageCount)", systemImage: "photo")
                                        }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(candidate.imageCount > 0 ? palette.accent : palette.faint)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Results for “\(item.title)”")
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
        // Which question this screen is answering, since the two look alike.
        .navigationTitle(kind == "prices" ? "Valuation" : "Look up details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            if chosen != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(applying ? "Taking…" : "Take") { apply() }
                        // A picture with no fields is a real thing to want: the
                        // entry is right and only its artwork is missing.
                        .disabled(applying || nothingChosen)
                }
            }
        }
        .task { await search() }
    }

    /// Nothing found means several things, and they are not the same.
    ///
    /// Nobody was asked; somebody was asked and had nothing; or somebody looked
    /// in particular places and they were empty. Only the last says the title is
    /// not in that catalogue under that name, and only the source knows which it
    /// was - so where one has said, it says it in its own words.
    private var emptyMessage: String {
        if consulted == 0 {
            return "No metadata source is switched on for this kind of entry. "
                 + "They are set up on the web client."
        }
        var lines = ["Nothing found for “\(item.title)”."]
        for source in notes.keys.sorted() {
            lines.append("\(source): \(notes[source] ?? "")")
        }
        return lines.joined(separator: "\n\n")
    }

    /// What a picture will be filed as: what somebody chose, or what the source
    /// called it.
    private func kindFor(_ image: MetadataImage) -> String {
        artKind[image.index] ?? image.kind ?? "other"
    }

    /// Whether anything at all has been ticked.
    ///
    /// Counted in one place because two guards ask it - the button's enabled
    /// state and the action itself - and a valuation ticks neither a field nor a
    /// picture. Without the prices in here, Take stayed dead on the one kind of
    /// candidate that has nothing else to offer.
    private var nothingChosen: Bool {
        take.isEmpty && takeArt.isEmpty && !(takePrices && !prices.isEmpty)
    }

    /// The prices on the chosen candidate, if it carries any.
    private var prices: [[String: Any]] { chosen?.prices ?? [] }

    /// A band in words. `cib` is the only one whose slug is not the word.
    private func bandLabel(_ band: String) -> String {
        band == "cib" ? "complete" : band.replacingOccurrences(of: "_", with: " ")
    }

    private func money(_ price: [String: Any]) -> String {
        let amount = (price["amount"] as? Double)
            ?? Double(price["amount"] as? Int ?? 0)
        let currency = price["currency"] as? String ?? "USD"
        let figure = String(format: "%.2f", amount)
        return currency == "USD" ? "$" + figure : currency + " " + figure
    }

    /// How often one changes hands, and how many sales the figure was drawn
    /// from. Nothing when the source said neither.
    private func volume(_ price: [String: Any]) -> String? {
        var parts: [String] = []
        if let note = price["volume_note"] as? String, !note.isEmpty { parts.append(note) }
        if let count = price["sales_count"] as? Int {
            parts.append("\(count) sale\(count == 1 ? "" : "s") seen")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// One offered picture, and whether it is being taken.
    @ViewBuilder
    private func artwork(_ image: MetadataImage) -> some View {
        VStack(spacing: 4) {
            AsyncImage(url: URL(string: image.url)) { picture in
                // Bounded before it is clipped: `scaledToFill` lets the overflow
                // hang outside the box, and a `clipShape` on the AsyncImage
                // clips the shape rather than the oversized content in it. A
                // wide cover therefore spilled over the tile beside it.
                picture
                    .resizable()
                    .scaledToFill()
                    .frame(width: 92, height: 128)
                    .clipped()
            } placeholder: {
                ZStack { palette.surfaceAlt; ProgressView().controlSize(.mini) }
            }
            .frame(width: 92, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(takeArt.contains(image.index) ? palette.accent : palette.line,
                            lineWidth: takeArt.contains(image.index) ? 2 : 1)
            )
            .opacity(image.alreadyHere ? 0.45 : 1)

            // The kind is on the picker below when this one is being taken, so
            // repeating it here would be the same word twice.
            if image.alreadyHere {
                Text("Here").font(.caption2).foregroundStyle(palette.faint)
            } else if !takeArt.contains(image.index) {
                Text(ImageKind(rawValue: image.kind ?? "other")?.label ?? "Other")
                    .font(.caption2)
                    .foregroundStyle(palette.dim)
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: MetadataField) -> some View {
        HStack(alignment: .top) {
            Image(systemName: take.contains(field.field) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(take.contains(field.field) ? palette.accent : palette.faint)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(field.label).foregroundStyle(palette.text)
                    if field.wouldReplace {
                        Text("replaces").font(.caption2).foregroundStyle(palette.warn)
                    }
                }
                Text(field.value ?? "—")
                    .font(.footnote)
                    .foregroundStyle(palette.dim)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }

    private func toggle(_ name: String) {
        if take.contains(name) { take.remove(name) } else { take.insert(name) }
    }

    private func reset() {
        chosen = nil
        fields = []
        take = []
        images = []
        takeArt = []
        artKind = [:]
    }

    private func search() async {
        guard let client = session.client else { return }
        searching = true
        do {
            let answer = try await client.metadataSearch(itemID: item.id, kind: kind)
            candidates = answer.results
            consulted = answer.consulted
            notes = answer.notes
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
        searching = false
    }

    private func pick(_ candidate: MetadataCandidate) {
        chosen = candidate
        loadingFields = true
        problem = nil
        Task {
            guard let client = session.client else { return }
            do {
                let answer = try await client.metadataPreview(itemID: item.id, candidate: candidate)
                fields = answer.fields
                images = answer.images
                // Everything not already here, because somebody looking up a
                // release wants its artwork - that is most of why they are here.
                // A picture the entry has is left alone rather than fetched
                // twice.
                takeArt = Set(answer.images.filter { !$0.alreadyHere }.map(\.index))
                // Everything that fills a blank, and nothing that overwrites.
                // The common case is an entry typed in a hurry, and the fields
                // worth taking are the ones nobody got to - while replacing what
                // somebody wrote should be a thing they asked for.
                take = Set(fields.filter { !$0.wouldReplace && ($0.value ?? "") != "" }
                                 .map(\.field))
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
            loadingFields = false
        }
    }

    private func apply() {
        guard let chosen, let client = session.client,
              !nothingChosen else { return }
        applying = true
        problem = nil
        Task {
            do {
                try await client.metadataApply(itemID: item.id, candidate: chosen,
                                               fields: Array(take), artwork: Array(takeArt),
                                               kinds: artKind,
                                               prices: takePrices && !prices.isEmpty)
                // Re-read rather than guessed at. The engine decides what a field
                // becomes - a year is parsed, a company is matched to one that
                // exists - so what it stored is not always what was sent.
                if let refreshed = try? await client.item(id: item.id) {
                    onApplied(refreshed)
                }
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
            applying = false
        }
    }
}
