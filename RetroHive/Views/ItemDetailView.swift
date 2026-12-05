import SwiftUI

/// One entry, read only.
///
/// The list already carries most of this, so the point of the screen is the
/// cover at a size worth looking at and the fields the row had no room for.
/// Nothing here can be changed: this app has a read-only token, and offering an
/// edit that the server would refuse is worse than not offering one.
struct ItemDetailView: View {
    @Environment(\.palette) private var palette
    let item: Item
    /// Handed the saved entry, so the list behind can replace its own copy.
    /// Without it the row keeps the values it was drawn with, and going back and
    /// in again rebuilds this screen from them.
    var onSaved: (Item) -> Void = { _ in }
    /// Told when the entry is gone, so the list can drop the row.
    var onRemoved: () -> Void = { }
    var onSetPartsSaved: () -> Void = { }
    var allowsChanges = true

    @EnvironmentObject private var session: Session
    @State private var full: Item?
    @State private var showingSetParts = false
    @State private var showingLabel = false
    @State private var showingLoan = false
    @State private var showingActivity = false
    @State private var supportsShelfActivity = false
    @State private var currentLoan: ItemLoan?
    @State private var supportsSetParts = false
    @State private var loadProblem: String?
    @State private var cachedAt: Date?
    @State private var offlineWithoutDetails = false
    private var readOnly: Bool { !allowsChanges || cachedAt != nil || offlineWithoutDetails || session.usingCachedLibraries }
    @State private var loading = false
    // The entry being edited, rather than a flag.
    //
    // `sheet(isPresented:)` keeps one view identity for the life of the screen,
    // so the editor's own @State survived being dismissed and reopened - and a
    // second entry got the first one's values. `sheet(item:)` gives each entry
    // its own sheet, which is the point of the item form.
    @State private var editingItem: Item?
    @State private var showingPhotos = false
    /// The pictures on this entry, for the strips below the facts.
    ///
    /// Fetched here rather than only inside the photo sheet: the web client
    /// shows both sections on the entry itself, and somebody moving between the
    /// two should not find the pictures only behind a button on one of them.
    @State private var images: [ItemImage] = []
    /// One tap's worth: which pictures, and which of them.
    @State private var viewing: ViewerSet?
    /// What this entry has been worth, per band. Empty until it is fetched, and
    /// on an entry nobody has priced it stays that way.
    @State private var history: [String: [PricePoint]] = [:]
    /// Which lookup is open, if any. One value rather than two flags, so the
    /// two cannot both think they are showing.
    ///
    /// Its own type because `.sheet(item:)` wants something identifiable and a
    /// `String` is not - and because two spellings of "prices" would be two
    /// sheets that look the same and ask different things.
    @State private var lookupKind: LookupKind?

    enum LookupKind: String, Identifiable {
        case details, prices
        var id: String { rawValue }
    }
    @State private var showingFitted = false
    @State private var links: ItemLinks?
    @Environment(\.dismiss) private var dismiss

    /// The fuller copy when it has arrived, the list's version until then - so
    /// the screen draws immediately rather than showing a spinner over detail
    /// that is already in hand.
    private var shown: Item { full ?? item }

    /// The sheet for recording a price somebody has just seen.
    @State private var addingPrice = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let cachedAt {
                    Label("Saved \(cachedAt.formatted(date: .abbreviated, time: .shortened))",
                          systemImage: "wifi.slash")
                }
                if let loadProblem {
                    Text(loadProblem).foregroundStyle(palette.bad)
                    Button("Retry loading details") { Task { await load() } }
                }
                cover

                VStack(alignment: .leading, spacing: 4) {
                    Text(shown.title).font(.title2).bold()
                    if let subtitle = shown.subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.headline).foregroundStyle(palette.dim)
                    }
                    if let makers = makers {
                        Text(makers).font(.subheadline).foregroundStyle(palette.dim)
                    }
                }

                details

                HStack {
                    if supportsSetParts {
                        Button("Set completeness", systemImage: "checklist") { showingSetParts = true }
                    }
                    if session.root != nil {
                        Button("QR label", systemImage: "qrcode") { showingLabel = true }
                    }
                }
                .buttonStyle(.bordered)

                if supportsShelfActivity {
                    if let currentLoan {
                        Label(currentLoan.overdue ? "Loan overdue" : "On loan", systemImage: "person.crop.circle")
                            .font(.subheadline)
                    }
                    HStack {
                        Button("Loans and returns", systemImage: "shippingbox") { showingLoan = true }
                        Button("Activity history", systemImage: "clock.arrow.circlepath") { showingActivity = true }
                    }
                    .buttonStyle(.bordered)
                }

                // What is in this machine, and what this card is in.
                //
                // Both directions, because they are the same fact read two ways
                // and a machine's page that lists its cards while a card's page
                // says nothing is half a feature. The engine answers both in one
                // call, so this costs one request rather than two.
                if let links {
                    // "Installed peripherals" when that is what these are, which
                    // on a machine it almost always is - a card in a slot, and
                    // the word somebody uses for it.
                    //
                    // Not unconditionally: this list carries four relations, and
                    // a bundled manual or a spare is contained without being
                    // installed. So the heading follows the rows.
                    let allInstalled = !links.contains.isEmpty
                        && links.contains.allSatisfy { $0.relation == "installed_in" }
                    fitted(allInstalled ? "Installed peripherals" : "Contains", links.contains)
                    fitted("Installed in", links.inside)
                }

                // What a copy in this state fetches, when anybody has said.
                //
                // The band the engine matched to this entry's own completeness,
                // not six numbers: a loose disc and a boxed copy are worth very
                // different money and the one that matters is the one on the
                // shelf.
                if let v = shown.valuation {
                    VStack(alignment: .leading, spacing: 3) {
                        // "Price", as the web calls it. The old label read as
                        // a question about the market rather than as the
                        // heading of what this copy is worth.
                        Text("PRICE AND VALUATION")
                            .font(.caption2)
                            .foregroundStyle(palette.faint)
                        Text(v.display)
                            .font(.title3)
                            .foregroundStyle(palette.text)
                        // What the source published, when it is not what is
                        // being shown.
                        //
                        // Kept rather than replaced: it is the number the market
                        // actually quoted, and a converted figure with no
                        // original beside it cannot be checked against anything.
                        if let published = v.published {
                            Text("\(published) as published")
                                .font(.caption2)
                                .foregroundStyle(palette.faint)
                        }
                        // How much the number is worth believing. A price with
                        // no volume beside it is a guess wearing a decimal
                        // point.
                        Text(valuationNote(v))
                            .font(.caption2)
                            .foregroundStyle(palette.faint)

                        // What it has been doing, when there are two points to
                        // draw a line between.
                        //
                        // One observation is not a trend, and a flat line
                        // implies a steadiness nobody measured - but a purchase
                        // with a date *is* a second point, and "paid 100 then,
                        // worth 1039 now" is the answer somebody is looking for.
                        // Requiring two market observations refused to draw the
                        // commonest case there is: a copy bought once, valued
                        // once.
                        //
                        // The web has drawn it this way for a while. This is the
                        // same rule, not a second version of it.
                        // The purchase as a point on the line, when it has a day
                        // to sit on. `PricePoint` parses its own `observedOn`,
                        // so this is built from the string the entry carries
                        // rather than from a Date this view would have to format
                        // back - one parser, the one that already exists.
                        let paidPoint = paidAlongside(v)
                        let paidDay = shown.acquiredOn ?? ""
                        let purchasePoint: PricePoint? = paidPoint == nil || paidDay.isEmpty
                            ? nil
                            : PricePoint(amount: paidPoint!, observedOn: paidDay)
                        let hasPurchasePoint = purchasePoint?.date != nil
                        if let series = history[v.band],
                           series.count > 1 || (series.count == 1 && hasPurchasePoint) {
                            // What was paid and what it sold for, on the same
                            // axis - the comparison the numbers exist to
                            // support.
                            let paid = paidPoint
                            let sold = soldAlongside(v)
                            // The purchase joins the line as a dated point when
                            // it is the only thing keeping the line from being
                            // one dot; otherwise it stays the flat reference it
                            // has always been.
                            let drawn = series.count > 1 || purchasePoint == nil
                                ? series
                                : ([purchasePoint!] + series)
                                    .sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
                            ValueHistoryChart(series: drawn,
                                              paid: paid,
                                              sold: sold,
                                              soldOn: soldDate,
                                              axisLabel: { axisAmount($0, v) })
                                .padding(.top, 4)
                            ValueHistoryKey(showsPaid: paid != nil,
                                            showsSold: sold != nil && soldDate != nil)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 2)
                            // Which way it has gone, and by how much.
                            //
                            // This was the low, the high, the count and the
                            // purchase joined by middots - four facts wrapping
                            // mid-phrase in a column this narrow. The direction
                            // is the one somebody is looking for and the reason
                            // two lines are drawn.
                            if let movement = movementNote(series, paid: paid, sold: sold) {
                                Text(movement.text)
                                    .font(.caption)
                                    .foregroundStyle(movement.up ? palette.good : palette.bad)
                                    .padding(.top, 2)
                            } else if sold != nil {
                                // Sold with no purchase price recorded. There is
                                // no profit to state, and taking the market's own
                                // quote as the other half would report a guess as
                                // a result.
                                Text("Sold")
                                    .font(.caption)
                                    .foregroundStyle(palette.dim)
                                    .padding(.top, 2)
                            }
                            // The figures with the dates they belong to, which
                            // the line above has no room for - the same three
                            // rows the web client's table shows.
                            ValueHistoryRows(rows: valuationRows(series, v,
                                                                 paid: paid, sold: sold))
                                .padding(.top, 2)
                        }

                        // Recording one, which is the thing a phone is for.
                        //
                        // Both apps have drawn this chart for months and neither
                        // could add a point to it. A price seen at a fair is
                        // worthless an hour later when it has been forgotten -
                        // and the engine has taken manual observations since the
                        // day the chart was built.
                        Button("Add a price…") { addingPrice = true }.disabled(readOnly)
                            .font(.footnote)
                            .padding(.top, 6)
                    }
                }

                // The publisher's, and yours - the same two sections the web
                // client shows on an entry, with the same names. A strip is
                // tappable and opens full screen at the picture tapped, and
                // paging stays inside the set it came from.
                ForEach(strips, id: \.title) { strip in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(strip.title.uppercased())
                            .font(.caption2)
                            .foregroundStyle(palette.faint)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(strip.images.enumerated()), id: \.offset) { at, image in
                                    Button {
                                        viewing = ViewerSet(images: strip.images, at: at)
                                    } label: {
                                        thumbnail(image)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                if let text = shown.description, !text.isEmpty {
                    section("About", text)
                }
                if let text = shown.notes, !text.isEmpty {
                    section("Notes", text)
                }
            }
            .padding(20)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        // The flavour, on a screen that had none.
        //
        // A pushed screen inherits the environment but paints nothing of its
        // own, so this fell through to system black - which on every theme but
        // the darkest is a page that does not match the list it came from.
        //
        // `ignoresSafeArea` because the scroll view runs under the bar, and a
        // background stopping at the safe area leaves a stripe at the top.
        .background(palette.base.ignoresSafeArea())
        .navigationTitle(shown.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Only where the server said this account may.
            //
            // `can_edit` comes down with the entry and is the library's own
            // answer - offering an Edit button that the save then refuses is
            // worse than not offering one, and a client that works it out from a
            // role will disagree the moment membership does something it did not
            // model.
            if shown.canEdit == true && !readOnly {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingPhotos = true
                    } label: {
                        Image(systemName: "photo.on.rectangle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Edit") { editingItem = shown }
                        // Two questions, two entries.
                        //
                        // "What is this release" and "what is a copy worth" are
                        // answered by different sources and their answers do not
                        // mix - one offers fields to copy onto the entry, the
                        // other offers numbers that are not fields at all.
                        //
                        // The second only when a source can answer it. The
                        // engine says so on the entry, so a price source added
                        // later shows this without the app being touched.
                        //
                        // And the first only when somebody would answer: sources
                        // are switched on per branch, so an entry filed where
                        // none is asked led to a screen that could only come
                        // back empty. `canLookUp` is the engine asking about
                        // this entry's own branch.
                        //
                        // `!= false` rather than `== true`: nil is an older
                        // engine that does not send it, and not knowing should
                        // offer the button rather than hide it.
                        if shown.canLookUp != false {
                            Button("Look up details") { lookupKind = .details }
                        }
                        if shown.canValue == true {
                            Button("Look up valuation") { lookupKind = .prices }
                        }
                        // Only for a machine. A card is fitted *into* something,
                        // which is the other side of the same table and a
                        // different screen's question.
                        if shown.kind == "machine" {
                            Button("Installed peripherals") { showingFitted = true }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(isPresented: $showingSetParts) {
            NavigationStack {
                if let client = session.client {
                    SetPartsView(item: shown, client: client, canEdit: shown.canEdit == true && !readOnly,
                                 onSave: onSetPartsSaved)
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $showingLabel) {
            NavigationStack {
                if let root = session.root {
                    CatalogueLabelView(artwork: .init(code: CatalogueLabel.item(item.id).code(for: root),
                                                     title: shown.title,
                                                     subtitle: shown.library?.name ?? "Item #\(item.id)"))
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $showingLoan) {
            NavigationStack {
                if let client = session.client {
                    ItemLoanView(item: shown, client: client, allowsChanges: shown.canEdit == true && !readOnly) {
                        Task { await refreshLoan() }
                    }
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $showingActivity) {
            NavigationStack {
                if let client = session.client {
                    ItemActivityView(item: shown, client: client, allowsChanges: shown.canEdit == true && !readOnly) { updated in
                        full = updated
                        onSaved(updated)
                        onSetPartsSaved()
                    }
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $addingPrice) {
            NavigationStack {
                AddPriceSheet(itemID: item.id,
                              defaultCurrency: shown.valuation?.shown?.currency
                                            ?? shown.valuation?.currency,
                              client: session.client) {
                    // Re-read the chart so the new point is on it straight away,
                    // which is the whole reason for typing one in.
                    Task {
                        history = (try? await session.client?.priceHistory(itemID: item.id).bands) ?? history
                        full = (try? await session.client?.item(id: item.id)) ?? full
                    }
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $showingFitted) {
            NavigationStack {
                FittedView(item: shown) {
                    Task { links = try? await session.client?.links(itemID: item.id) }
                }
            }
            .themedSheet()
        }
        .sheet(item: $lookupKind) { kind in
            NavigationStack {
                LookupView(item: shown, kind: kind.rawValue) { refreshed in
                    // Onto this screen and up to the list, the same path a save
                    // takes - a lookup that filled in four fields and left the
                    // page showing the old ones would read as having done
                    // nothing.
                    full = refreshed
                    onSaved(refreshed)
                    // And the pictures, which a lookup can add too.
                    //
                    // Taking artwork writes images against the entry, and this
                    // refreshed only the entry - so the Release artwork strip
                    // stayed missing until something else reloaded the page,
                    // which is the same "did that work?" the line above exists
                    // to prevent.
                    Task {
                        guard let client = session.client else { return }
                        images = (try? await client.images(itemID: item.id)) ?? []
                    }
                }
            }
            .themedSheet()
        }
        .fullScreenCover(item: $viewing) { set in
            ImageViewer(images: set.images, title: shown.title, index: set.at)
        }
        .sheet(isPresented: $showingPhotos) {
            NavigationStack {
                PhotosView(item: shown) {
                    // The entry, the strips, and the row behind it. A cover is
                    // on all three, and none of them is looking at the photo
                    // screen.
                    Task {
                        guard let client = session.client else { return }
                        if let refreshed = try? await client.item(id: item.id) {
                            full = refreshed
                            onSaved(refreshed)
                        }
                        images = (try? await client.images(itemID: item.id)) ?? []
                    }
                }
            }
            .themedSheet()
        }
        .sheet(item: $editingItem) { entry in
            NavigationStack {
                EditItemView(item: entry) { updated in
                    // The saved entry, straight onto this screen and up to the
                    // list. The server has just told us what it now is; asking
                    // again would be a second request for an answer already in
                    // hand.
                    full = updated
                    onSaved(updated)
                } onRemoved: {
                    // Up to the list, and then off this screen - which is showing
                    // an entry that no longer exists.
                    onRemoved()
                    dismiss()
                }
            }
            .themedSheet()
        }
        .task { await load() }
        .task(id: session.currentServerID) {
            supportsShelfActivity = false
            guard let client = session.client else { return }
            let supports = (try? await client.supportsShelfActivity()) ?? false
            guard !Task.isCancelled else { return }
            supportsShelfActivity = supports
            if supports { await refreshLoan() }
        }
        .task(id: session.currentServerID) {
            supportsSetParts = false
            guard let client = session.client else { return }
            let supports = (try? await client.supportsSetCompleteness()) ?? false
            if !Task.isCancelled { supportsSetParts = supports }
        }
    }

    /// One tap's worth, as something `.fullScreenCover(item:)` can carry.
    ///
    /// A struct rather than two loose pieces of state, which would let the strip
    /// and the index disagree.
    struct ViewerSet: Identifiable {
        let images: [ItemImage]
        let at: Int
        var id: String { String(images.first?.id ?? 0) + "-" + String(at) }
    }

    /// The band, how often one sells, and when the price was true.
    ///
    /// A count of zero is said rather than hidden: it means the figure came from
    /// something other than sales of this exact thing, which is the difference
    /// between a number nobody should trust and one nobody has tested.
    private func valuationNote(_ v: Valuation) -> String {
        var parts = [v.bandLabel]
        if let note = v.volumeNote, !note.isEmpty { parts.append(note) }
        if let count = v.salesCount {
            parts.append("\(count) sale\(count == 1 ? "" : "s") seen")
        }
        // No "as of" here.
        //
        // The date the figure was true is beside the figure itself in the rows
        // under the chart, which is where somebody comparing it with the
        // purchase date is already looking. On the end of this line it was the
        // same date a second time, in a sentence about something else.
        return parts.joined(separator: " · ")
    }

    /// What was paid, when it is in the same money as the line.
    ///
    /// A flat rule at a number in a different currency is worse than no rule: it
    /// is the right shape and the wrong scale, and nothing about it looks wrong.
    private func paidAlongside(_ v: Valuation) -> Double? {
        guard let price = shown.acquiredPrice else { return nil }
        let paidCurrency = shown.acquiredShown?.currency ?? shown.currency ?? ""
        let lineCurrency = v.shown?.currency ?? v.currency
        guard paidCurrency == lineCurrency else { return nil }
        return shown.acquiredShown?.amount ?? price
    }

    /// What it sold for, when the sale is in the same money as the line.
    ///
    /// Same rule as the purchase: a sale in euros drawn on a line in kronor is
    /// the right shape at the wrong scale, and nothing about it looks wrong.
    /// Left out rather than converted at today's rate, which would be a third
    /// number nobody recorded.
    private func soldAlongside(_ v: Valuation) -> Double? {
        guard shown.status == "sold", let price = shown.soldPrice else { return nil }
        let soldCurrency = shown.soldCurrency ?? shown.currency ?? ""
        let lineCurrency = v.shown?.currency ?? v.currency
        guard soldCurrency == lineCurrency else { return nil }
        return price
    }

    /// The day it sold, parsed the same fixed way the observations are.
    private var soldDate: Date? {
        guard let on = shown.soldOn else { return nil }
        return PricePoint.day.date(from: on)
    }

    /// Which way it has gone, and by how much.
    ///
    /// Against what was paid, always - the market's own first-to-last drift is a
    /// different question, and it would put a different number under the same
    /// words depending on what happened to have been recorded.
    ///
    /// Nil when nothing was paid: without that half there is no movement to
    /// report, only a quote.
    private func movementNote(_ series: [PricePoint], paid: Double?, sold: Double?)
        -> (text: String, up: Bool)? {
        guard let paid else { return nil }
        let closing = sold ?? (series.last?.amount ?? paid)
        let change  = closing - paid
        let up      = change >= 0
        // A sale is settled; a valuation is not. "Profit" on something still on
        // the shelf reports a quote as a result.
        let word = sold != nil
            ? (up ? "Profit" : "Loss")
            : (up ? "Value increase" : "Value depreciation")
        let percent = paid > 0
            ? String(format: " (%+.0f%%)", (change / paid) * 100)
            : ""
        let amount = money(abs(change))
        return (sold != nil
                ? "Sold · \(word) \(amount)\(percent)"
                : "\(word) \(amount)\(percent)", up)
    }

    /// The figures with the dates they belong to.
    private func valuationRows(_ series: [PricePoint], _ v: Valuation,
                               paid: Double?, sold: Double?) -> [ValueHistoryRows.Row] {
        var rows: [ValueHistoryRows.Row] = []
        if let paid {
            rows.append(.init(label: "Paid", amount: money(paid),
                              when: shown.acquiredOn ?? "", colour: .good))
        }
        if let last = series.last {
            rows.append(.init(label: "Worth", amount: money(last.amount),
                              when: last.observedOn, colour: .accent))
        }
        if let sold {
            rows.append(.init(label: "Sold", amount: money(sold),
                              when: shown.soldOn ?? "", colour: .good))
        }
        return rows
    }

    /// The money the line is drawn in, as the panel above already writes it.
    private func money(_ amount: Double) -> String {
        let currency = shown.valuation?.shown?.currency ?? shown.valuation?.currency ?? ""
        let figure = String(format: "%.2f", amount)
        return currency == "USD" ? "$" + figure : currency + " " + figure
    }

    /// The same amount for a gridline: no decimals, because five of them stacked
    /// up the side of a phone is five times the width of the digits after the
    /// point.
    private func axisAmount(_ amount: Double, _ v: Valuation) -> String {
        let currency = v.shown?.currency ?? v.currency
        let figure = String(format: "%.0f", amount)
        return currency == "USD" ? "$" + figure : figure
    }

    /// The two sets, each drawn only when it has something.
    private var strips: [(title: String, images: [ItemImage])] {
        let official = images.filter { $0.provenance == "official" }
        let personal = images.filter { $0.provenance != "official" }
        return [(officialLabel, official), (personalLabel, personal)]
            .filter { !$0.1.isEmpty }
            .map { (title: $0.0, images: $0.1) }
    }

    /// The same four names the web client and the photo screen use.
    private var officialLabel: String {
        switch shown.domain {
        case "hardware": return "Stock photos"
        case "video":    return "Cover art"
        case "audio":    return "Sleeve art"
        default:         return "Release artwork"
        }
    }

    private var personalLabel: String {
        shown.domain == "hardware" ? "User photos" : "User photos and scans"
    }

    @ViewBuilder
    private func thumbnail(_ image: ItemImage) -> some View {
        AsyncImage(url: (image.urls?.thumb).flatMap(URL.init(string:))) { picture in
            // Bounded before it is clipped, as everywhere else: `scaledToFill`
            // lets the overflow hang outside its box, and a wide picture in a
            // strip pushes the ones beside it out of line.
            picture
                .resizable()
                .scaledToFill()
                .frame(width: 84, height: 84)
                .clipped()
        } placeholder: {
            ZStack { palette.surfaceAlt; ProgressView().controlSize(.mini) }
        }
        .frame(width: 84, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private var cover: some View {
        if let url = shown.cover?.display ?? shown.cover?.thumb, let real = URL(string: url) {
            VStack(spacing: 6) {
                AsyncImage(url: real) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    ProgressView()
                }
                .frame(maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if shown.cover?.isStock == true {
                    // Said out loud here, where there is room: a blank mock-up of
                    // a case is convincing enough at a glance to be taken for a
                    // photograph of this copy.
                    Text("Standard picture")
                        .font(.caption2)
                        .foregroundStyle(palette.faint)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var details: some View {
        VStack(spacing: 0) {
            row("Platform", shown.platform?.name)
            row("Category", shown.category?.name)
            row("Kind", shown.kindLabel)
            row("Year", shown.releaseYear.map(String.init))
            row("Condition", shown.conditionLabel)
            row("Where", shown.location?.path ?? shown.location?.name)
            // Joined rather than drawn as chips: it would be the only row of
            // pills on the screen, and the labels read perfectly well as a list.
            // `row` skips a nil, so an entry with no tags shows no row.
            row("Tags", (shown.tags?.isEmpty ?? true) ? nil : shown.tags?.joined(separator: ", "))
        }
    }

    /// One side of the fitting, drawn only when there is something in it.
    ///
    /// A machine with no cards and a card in nothing are the ordinary cases, and
    /// a heading over an empty list is a gap that looks like a failure to load.
    @ViewBuilder
    private func fitted(_ heading: String, _ rows: [ItemLink]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(heading.uppercased())
                    .font(.caption2).tracking(1.2)
                    .foregroundStyle(palette.dim)
                ForEach(rows) { link in
                    HStack(alignment: .top) {
                        Text(link.title).font(.subheadline).foregroundStyle(palette.text)
                        Spacer(minLength: 12)
                        if let note = link.note, !note.isEmpty {
                            Text(note).font(.footnote).foregroundStyle(palette.faint)
                        }
                    }
                    .padding(.vertical, 3)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        // Nothing drawn for a field with no answer. A screen of labels against
        // dashes is a form somebody has not filled in, not a description.
        if let value, !value.isEmpty {
            HStack(alignment: .top) {
                Text(label).foregroundStyle(palette.dim)
                Spacer(minLength: 16)
                Text(value).multilineTextAlignment(.trailing)
            }
            .font(.subheadline)
            .padding(.vertical, 7)
            Divider()
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2).tracking(1.2)
                .foregroundStyle(palette.dim)
            Text(body).font(.subheadline)
        }
    }

    private var makers: String? {
        var bits: [String] = []
        if let d = shown.developer?.name { bits.append(d) }
        if let p = shown.publisher?.name, p != shown.developer?.name { bits.append(p) }
        return bits.isEmpty ? nil : bits.joined(separator: " / ")
    }

    private func refreshLoan() async {
        guard let client = session.client else { return }
        let account = session.currentServerID
        do {
            let loan = try await client.loan(itemID: item.id)
            if account == session.currentServerID && !Task.isCancelled { currentLoan = loan }
        } catch {
            // The loan sheet reports the request error and offers a retry.
        }
    }

    private func load() async {
        guard !loading, let client = session.client else { return }
        let scope = session.catalogScope
        let cacheScope = scope.map { CatalogScope(account: $0.account, library: item.library?.id ?? $0.library) }
        let key = "entry-\(item.id)"
        loading = true
        loadProblem = nil
        defer { loading = false }
        async let fetched = client.item(id: item.id)
        async let fitting = client.links(itemID: item.id)
        async let pictures = client.images(itemID: item.id)

        do {
            let entry = try await fetched
            guard scope == session.catalogScope, !Task.isCancelled else { return }
            full = entry
            cachedAt = nil
            try? cacheScope?.write(CatalogSnapshot(value: entry, refreshed: Date()), key, cache: true)
        } catch {
            guard scope == session.catalogScope, !Task.isCancelled else { return }
            if case let .signedOut(reason) = error as? APIClient.Failure {
                session.signedOutByServer(reason)
                return
            }
            loadProblem = error.localizedDescription
            if (error as? APIClient.Failure)?.allowsCachedRead == true {
                if let saved = cacheScope?.read(CatalogSnapshot<Item>.self, key, cache: true) {
                    full = saved.value
                    cachedAt = saved.refreshed
                } else {
                    offlineWithoutDetails = true
                }
            }
            return
        }
        offlineWithoutDetails = false
        do {
            let result = try await (fitting, pictures)
            guard scope == session.catalogScope, !Task.isCancelled else { return }
            (links, images) = result
        } catch {
            guard !Task.isCancelled else { return }
            loadProblem = error.localizedDescription
        }

        // The history, once there is a price to have a history of - and **after**
        // the entry has arrived, which is the whole of this fix.
        //
        // This test ran before `full` was awaited, so `shown` was still the
        // list's copy of the entry. The list payload has no `valuation` at all:
        // `item_to_api()` only builds it on the full shape, because it is a query
        // per entry and a list of two hundred would run two hundred of them. So
        // the test was against a field that is never there, the history was never
        // fetched, and the chart never drew - on every entry, however many prices
        // it had.
        //
        // The figure appeared regardless, which is what made it look like a chart
        // problem rather than a fetch that never happened: the headline is drawn
        // from `full`, which had arrived by the time anybody looked.
        if shown.valuation != nil, history.isEmpty {
            history = (try? await client.priceHistory(itemID: item.id).bands) ?? [:]
        }
    }
}
