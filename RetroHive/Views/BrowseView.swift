import SwiftUI

/// One section of one library, read only.
///
/// A list, a search box and a library picker. The version before this had
/// facets, sorting, grid and list layouts, offline caching and an editor; this
/// asks the server for a page of entries and draws them.
struct BrowseView: View {
    @Environment(\.palette) private var palette
    let domain: Domain

    @EnvironmentObject private var session: Session
    @State private var items: [Item] = []
    @State private var search = ""
    @State private var page = 1
    @State private var pages = 1
    @State private var loading = false
    @State private var problem: String?
    @State private var adding = false
    @State private var scanning = false
    /// What a scan turned up: the entry to open, or a code that matched nothing.
    /// An entry to open directly, rather than by tapping a row.
    ///
    /// Named `scanned` while a scan was the only thing that did it; making a new
    /// entry opens one the same way, and a state called `scanned` holding
    /// something nobody scanned is a name that has to be read twice.
    @State private var opened: Item?
    @State private var notFound: String?
    /// Whether a search looks in every section or only this one.
    ///
    /// Everywhere by default, because that is what somebody typing a name wants:
    /// "Superfrog" is a question about a shelf rather than about the Software
    /// tab, and a search that silently excludes three quarters of a catalogue
    /// answers it wrongly without saying so.
    @State private var everywhere = true
    /// Showing what is wanted rather than what is owned.
    ///
    /// A filter rather than a fifth tab: the wishlist is the same four sections
    /// seen differently, and a tab would ask somebody to leave Software to find
    /// the Amiga game they are hunting for.
    /// Which list is showing: the shelf, what is wanted, or what has been sold.
    ///
    /// One control, not two toggles. The engine takes one status, so Wanted and
    /// Sold were already exclusive - and expressing that as two buttons that
    /// switch each other off meant the toolbar had to hold both, which is how a
    /// third filter turned the whole group into an overflow "..." menu. Three
    /// states in one menu is what they always were.
    enum ListFilter { case shelf, wanted, sold }
    @State private var listFilter: ListFilter = .shelf

    /// Read where the old flags were, so the rest of the view reads as before.
    private var wishlist: Bool { listFilter == .wanted }
    private var sold: Bool { listFilter == .sold }
    /// The platform being shown, by slug, or every one.
    ///
    /// Not kept on the session like the sort order: a platform belongs to a
    /// section - "Amiga" means nothing on the Video tab - so carrying it across
    /// tabs would filter one list by another's idea of a machine.
    @State private var platform: String?
    @State private var platforms: [Platform] = []

    var body: some View {
        VStack(spacing: 0) {
            // A field and the scanner on one row.
            //
            // `.searchable` is the system's bar and nothing can sit inside it,
            // so this is an ordinary field - which is what lets the barcode
            // button be where somebody's thumb already is when they are typing a
            // title they could have scanned instead.
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.faint)
                    TextField(everywhere ? "Search everything"
                                         : "Search \(domain.title.lowercased())",
                              text: $search)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await reload() } }
                        .foregroundStyle(palette.text)
                    if !search.isEmpty {
                        Button {
                            search = ""
                            Task { await reload() }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(palette.faint)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.surface, in: Capsule())

                // The four things that act on this list, left of the scanner.
                //
                // Sorting, the wishlist and the platform filter all change what
                // the list shows; the scanner changes what somebody is looking
                // at. Grouping them here rather than in the navigation bar puts
                // every control for this list on the row the list starts at.
                Button {
                    scanning = true
                } label: {
                    Image(systemName: "barcode.viewfinder")
                        .font(.title3)
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.borderless)

                // Beside the scanner rather than in the bar.
                //
                // Sorting changes the order of the list rather than what is in
                // it, which makes it the odd one out among the filters - and the
                // row the list starts at is where the controls that act on its
                // contents already are.
                Menu {
                    ForEach(SortOrder.allCases) { order in
                        Button {
                            session.sort = order
                        } label: {
                            if session.sort == order {
                                Label(order.label, systemImage: "checkmark")
                            } else {
                                Text(order.label)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.body)
                        .foregroundStyle(palette.dim)
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            list
        }
        .background(palette.base)
    }

    private var list: some View {
        List {
            if let problem {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(problem).font(.subheadline)
                        Button("Try again") { Task { await reload() } }
                            .font(.subheadline)
                    }
                    .padding(.vertical, 4)
                }
                .listRowBackground(palette.base)
            }

            if items.isEmpty && !loading && problem == nil {
                Section {
                    // Told apart on purpose: an empty shelf and a search that
                    // matched nothing are different situations, and "nothing
                    // here" against a full library reads as a broken app.
                    Text(emptyMessage)
                        .foregroundStyle(palette.dim)
                }
            }

            if searching {
                Section {
                    // The scope, and a way to narrow it. A search that quietly
                    // spanned everything would be as wrong as one that quietly
                    // did not - what matters is that the list says which.
                    Toggle("Search every section", isOn: $everywhere)
                        .font(.footnote)
                }
                .listRowBackground(palette.base)
            }

            ForEach(items) { item in
                NavigationLink(value: item) { ItemRow(item: item, showsDomain: searching && everywhere) }
                    // A row draws its own background too, so hiding the list's
                    // is only half of it - a themed page with system-grey rows
                    // is still not the flavour. `.plain` sits rows on the page
                    // rather than on cards, which is what this list wants.
                    .listRowBackground(palette.base)
            }

            if page < pages {
                Section {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack {
                            if loading { ProgressView().controlSize(.small) }
                            Text(loading ? "Loading…" : "Show more")
                        }
                    }
                    .disabled(loading)
                }
            }
        }
        .listStyle(.plain)
        // A List paints its own background and ignores whatever is behind it.
        //
        // The palette was being set at the root and then covered up here, which
        // is why every flavour looked the same: system black under a themed app.
        // `.scrollContentBackground(.hidden)` is what lets the page show
        // through, and it is needed per scrolling container rather than once.
        .scrollContentBackground(.hidden)
        .background(palette.base)
        // The heading says which list this is, because the whole screen changes
        // meaning and a heart in the bar is easy to miss.
        .navigationTitle(wishlist ? "\(domain.title) · Wanted"
                         : (sold ? "\(domain.title) · Sold" : domain.title))
        .navigationDestination(for: Item.self) { pushed in
            // The list's own copy is handed down, and the saved one handed back.
            //
            // Without this, editing an entry updated the detail screen and left
            // the row behind it as it was - and going back and in again rebuilt
            // the detail from that stale row, so the change appeared to have
            // been lost. Replacing the element is what makes it stick, because
            // `Item` compares by id and SwiftUI would not otherwise see a
            // difference.
            ItemDetailView(item: freshest(pushed)) { updated in
                if let i = items.firstIndex(where: { $0.id == updated.id }) {
                    items[i] = updated
                }
            } onRemoved: {
                // Dropped rather than refetched: the server has already agreed it
                // is gone, and asking again would be a request whose answer is
                // known - and a page of results reshuffling under somebody who
                // has just deleted one thing.
                items.removeAll { $0.id == pushed.id }
            }
        }
        .onSubmit(of: .search) { Task { await reload() } }
        .onChange(of: search) { _, new in
            // Clearing the box goes straight back, rather than waiting for
            // somebody to press return on an empty field.
            if new.isEmpty { Task { await reload() } }
        }
        .toolbar {
            // Platform and wanted: one group, because both answer "how much of
            // this list" - a machine, and owned against wanted.
            //
            // Sorting left for the search row: it changes the order rather than
            // the contents, which makes it the odd one out here.
            //
            // Adding is deliberately not among them either. It is the one verb
            // up here, and a verb inside a group of filters is the button
            // somebody presses by mistake.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    // Not `.disabled(platforms.isEmpty)`.
                    //
                    // A disabled toolbar button is a button that does nothing
                    // when pressed and cannot say why - and this one is empty
                    // exactly when something has gone wrong upstream: no
                    // machines came back for this section, or the request
                    // failed. Pressing it should tell somebody that rather than
                    // ignoring them.
                    if platforms.isEmpty {
                        Text("No machines on this shelf")
                    }
                    // "Every platform" first, because clearing a filter should
                    // not need somebody to remember what they picked.
                    Button {
                        platform = nil
                    } label: {
                        if platform == nil {
                            Label("Every platform", systemImage: "checkmark")
                        } else {
                            Text("Every platform")
                        }
                    }
                    ForEach(platforms) { p in
                        Button {
                            platform = p.slug
                        } label: {
                            if platform == p.slug {
                                Label(p.name, systemImage: "checkmark")
                            } else {
                                Text(p.name)
                            }
                        }
                    }
                } label: {
                    // Filled when a filter is on, because a list showing part of
                    // itself must say so.
                    Image(systemName: platform == nil
                          ? "line.3.horizontal.decrease.circle"
                          : "line.3.horizontal.decrease.circle.fill")
                        .foregroundStyle(platform == nil ? palette.dim : palette.accent)
                }

                // Two buttons, not a menu.
                //
                // A filter worth one tap should cost one tap. There was a menu
                // here for a build, because three filters plus the plus was one
                // item more than the bar had room for and SwiftUI folds an
                // over-full group into a "..." - but the answer to that is the
                // instance picker leaving the bar, not these going behind a
                // menu.
                //
                // "On the shelf" needs no entry of its own: it is what neither
                // of these being on means, and a third option to say "no filter"
                // is a control for undoing the other two.
                Button {
                    listFilter = listFilter == .wanted ? .shelf : .wanted
                } label: {
                    Image(systemName: wishlist ? "heart.fill" : "heart")
                        .foregroundStyle(wishlist ? palette.accent : palette.dim)
                }

                Button {
                    // One at a time. The engine takes one status, so choosing
                    // this one leaves the other rather than sending a query that
                    // cannot mean anything.
                    listFilter = listFilter == .sold ? .shelf : .sold
                } label: {
                    // A banknote, not a tag: a tag reads as a price on something
                    // for sale, and this is money that came back.
                    Image(systemName: sold ? "banknote.fill" : "banknote")
                        .foregroundStyle(sold ? palette.accent : palette.dim)
                }
            }

            // A gap, so adding gets a bubble of its own.
            //
            // iOS 26 draws adjacent toolbar items as one rounded group; being
            // separate `ToolbarItem`s is not enough, which is why the plus was
            // still sitting in with the filters. A spacer is what splits them.
            //
            // Guarded because the deployment target is 17: on older systems the
            // bar is a flat row with no bubbles to separate, and the spacer both
            // does not exist and is not needed.
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }

            ToolbarItem(placement: .topBarTrailing) {
                // Adding is only offered where the account may write.
                //
                // `can_edit` on an entry is per library, and this is a decision
                // about the library rather than any one entry - so it follows
                // whether anything in the list could be edited. An empty list
                // in a library somebody may write to still offers it, which is
                // the case where adding matters most.
                if session.libraryID != nil {
                    Button {
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .refreshable { await reload() }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScannerSheet(title: "Scan") { code in
                    Task { await lookUp(code) }
                }
            }
            .themedSheet()
        }
        // Opened by the scan rather than pushed by a tap, so the same detail
        // screen serves both and there is one place an entry is drawn.
        .navigationDestination(item: $opened) { entry in
            ItemDetailView(item: entry) { updated in
                if let i = items.firstIndex(where: { $0.id == updated.id }) {
                    items[i] = updated
                }
            } onRemoved: {
                items.removeAll { $0.id == entry.id }
                // Cleared as well, or the destination it names is still bound to
                // an entry that has gone.
                opened = nil
            }
        }
        .alert("Not on this shelf", isPresented: .constant(notFound != nil)) {
            Button("OK") { notFound = nil }
        } message: {
            // The code, because the next thing somebody does is check they
            // scanned the right box - and a scanner that says only "no" gives
            // them nothing to check against.
            Text(notFound.map { "Nothing here has the barcode \($0)." } ?? "")
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                // Owned, unless the wishlist is open.
                //
                // Adding to a wishlist and having the entry land on the shelf -
                // and vanish from the list that was open - is the kind of wrong
                // that looks like a failed save, so that one still follows the
                // list. **Sold does not**, and treating it as the same shape was
                // wrong: wanting something is a thing people add, and having
                // already sold something is not. Anybody adding while the sold
                // list happens to be open is cataloguing a copy they have.
                //
                // Owned is also what the engine defaults to, so the two agree.
                NewItemView(domain: domain,
                            initialStatus: wishlist ? .wishlist : .owned) { created in
                    // Straight onto the top of the list. The server answered
                    // with the whole entry; asking again would be a second
                    // request for something already in hand, and a list that
                    // does not show what was just added reads as a failure.
                    items.insert(created, at: 0)
                    // And opened, which is where somebody was going anyway: an
                    // entry made from a title and a platform has a dozen fields
                    // nobody has filled in yet, and the next thing they want is
                    // the page that shows them. The same destination a scan
                    // uses, so there is one place an entry is opened.
                    opened = created
                }
            }
            .themedSheet()
        }
        .task { await first() }
        .task(id: session.libraryID) { await loadPlatforms() }
        // A tab that is already drawn reloads when the library changes; one that
        // is not runs `first()` when it appears. Between them every tab shows the
        // shelf that was chosen, whichever was in front when it happened.
        .onChange(of: session.libraryID) { _, _ in
            // A platform belongs to a library as much as to a section, so a
            // filter set on one shelf would show an empty other one.
            platform = nil
            Task { await reload() }
        }
        .onChange(of: listFilter) { _, _ in Task { await reload() } }
        .onChange(of: platform) { _, _ in Task { await reload() } }
        .onChange(of: session.sort) { _, _ in Task { await reload() } }
        .onChange(of: everywhere) { _, _ in
            // Only when there is a search to rescope. Flipping it with an empty
            // box would refetch the same section list twice.
            if searching { Task { await reload() } }
        }
        .overlay {
            if loading && items.isEmpty { ProgressView() }
        }
    }

    /// What an empty list means, which is four different things.
    ///
    /// "Nothing here" against a wishlist is good news and against a shelf is a
    /// gap; a search that matched nothing is neither. Saying the wrong one makes
    /// a working list look broken.
    ///
    /// Sold is a fourth: nothing sold is a fact about the shelf rather than a
    /// gap in it, and the shelf message - "nothing here yet" - would read as the
    /// list being broken while a filter was on.
    private var emptyMessage: String {
        if searching { return "Nothing matches “\(search)”." }
        if wishlist {
            return "Nothing on the wishlist in \(domain.title.lowercased())."
        }
        if sold {
            return "Nothing in \(domain.title.lowercased()) has been sold."
        }
        return "Nothing in \(domain.title.lowercased()) on this shelf yet."
    }

    /// Whether there is something in the search box.
    private var searching: Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The list's current copy of an entry, which may have been edited since the
    /// row was pushed.
    private func freshest(_ item: Item) -> Item {
        items.first { $0.id == item.id } ?? item
    }

    /// What the shelf has with that code.
    ///
    /// One match opens it. More than one is a real case - two copies of the same
    /// release - and the list is filtered to the code rather than a choice being
    /// forced, because "which of these two" is a question the entries themselves
    /// answer better than a dialog.
    private func lookUp(_ code: String) async {
        guard let client = session.client else { return }
        do {
            let result = try await client.barcode(code)
            if result.items.count == 1 {
                opened = result.items[0]
            } else if result.items.count > 1 {
                // Two copies of one release is a real thing to own. The list
                // shows both rather than a dialog asking which - the entries
                // themselves answer that better, one being boxed and the other
                // not.
                //
                // `search` is deliberately not set to the code. It is the text
                // in the search box, and writing a barcode into it would show a
                // filter somebody did not type and reload it away on the next
                // change - the list is already what was asked for.
                items = result.items
                pages = 1
            } else {
                notFound = result.barcode
            }
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
            } else {
                problem = error.errorDescription
            }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// The machines this section has, for the filter.
    ///
    /// Scoped to the section and the library, so the Video tab is not offered the
    /// Amiga - the same call the new-entry form makes, and the same reason.
    private func loadPlatforms() async {
        guard let client = session.client else { return }
        // Only what this section actually holds. A filter offering a machine with
        // nothing on it is a filter that empties the page.
        platforms = (try? await client.platforms(domain: domain,
                                                 libraryID: session.libraryID,
                                                 nonEmpty: true)) ?? []
        // A filter naming a platform this section no longer has would show
        // nothing with no way to see why.
        if let platform, !platforms.contains(where: { $0.slug == platform }) {
            self.platform = nil
        }
    }

    private func first() async {
        guard items.isEmpty else { return }
        // Fetched once for the whole app, not once per tab.
        await session.loadLibraries()
        await reload()
    }

    private func reload() async {
        page = 1
        await fetch(replacing: true)
    }

    private func loadMore() async {
        page += 1
        await fetch(replacing: false)
    }

    private func fetch(replacing: Bool) async {
        guard let client = session.client else { return }
        loading = true
        problem = nil
        do {
            // Null domain means every section - but only while there is something
            // to search for. An empty box is the section somebody is standing
            // in, which is what the four tabs are for.
            let scope: Domain? = (searching && everywhere) ? nil : domain
            let answer = try await client.items(domain: scope, libraryID: session.libraryID,
                                                search: search, page: page,
                                                status: wishlist ? .wishlist : (sold ? .sold : nil),
                                                sort: session.sort,
                                                platform: platform)
            if replacing { items = answer.items } else { items += answer.items }
            pages = answer.pages
        } catch is CancellationError {
            // Not a failure. A `.task` is cancelled when its view goes away, and
            // reporting that as an error paints a red line across a screen
            // nobody is looking at any more - which is exactly what the Android
            // client did until the same catch was split there.
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                // The whole app goes back to the sign-in screen; there is nothing
                // for this list to display.
                session.signedOutByServer(reason)
            } else {
                problem = error.errorDescription
                if !replacing { page -= 1 }
            }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            // A failed page two leaves page one on screen and the counter where
            // it was, so pressing again retries rather than skipping a page.
            if !replacing { page -= 1 }
        }
        loading = false
    }
}

/// One entry in the list.
struct ItemRow: View {
    @Environment(\.palette) private var palette
    let item: Item
    /// Told rather than worked out: a row cannot know whether the list it is in
    /// crosses sections, and a section badge on every row of the Software tab
    /// would be repeating the heading above it.
    var showsDomain = false

    var body: some View {
        HStack(spacing: 12) {
            CoverThumb(cover: item.cover)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(palette.dim)
                }
                Text(secondLine).font(.caption).foregroundStyle(palette.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    /// Platform, year and condition, skipping whatever is missing.
    private var secondLine: String {
        var bits: [String] = []
        if showsDomain, let d = item.domain,
           let known = Domain(rawValue: d) { bits.append(known.title) }
        if let p = item.platform?.name { bits.append(p) }
        if let y = item.releaseYear { bits.append(String(y)) }
        if let c = item.conditionLabel { bits.append(c) }
        return bits.joined(separator: " · ")
    }
}

/// The cover, at list size.
struct CoverThumb: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    private var isLight: Bool { colorScheme == .light }
    let cover: Cover?
    var size: CGFloat = 46

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.surfaceAlt)
            if let url = cover?.thumb, let real = URL(string: url) {
                AsyncImage(url: real) { image in
                    // Sized to the frame *before* it is clipped.
                    //
                    // `scaledToFill` grows the image to cover its box and lets
                    // the overflow hang outside - and `clipShape` on the
                    // AsyncImage clips the shape, not the oversized content
                    // inside it. A wide picture in a 46pt row therefore spilled
                    // across the title beside it: an Amiga 2000 photograph laid
                    // over its own name.
                    //
                    // The frame here bounds the content, and `.clipped()`
                    // removes what is still outside it. The rounding is applied
                    // after both.
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipped()
                } placeholder: {
                    ProgressView().controlSize(.mini)
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .font(.caption)
                    .foregroundStyle(palette.faint)
            }
        }
        .frame(width: size, height: size)
        // A stock picture is dimmed, so a shelf of them does not read as a shelf
        // of photographs. The web client says the same thing in words; there is
        // no room for words here.
        // A stock picture is set back from a photograph of the real thing.
        //
        // Dimming does that on a dark page and does the opposite on a light one:
        // lowering opacity against near-white makes a picture paler, which reads
        // as washed out rather than as secondary. On Latte it is desaturated
        // instead, which recedes either way.
        .opacity(cover?.isStock == true && !isLight ? 0.55 : 1)
        .saturation(cover?.isStock == true && isLight ? 0.35 : 1)
    }
}
