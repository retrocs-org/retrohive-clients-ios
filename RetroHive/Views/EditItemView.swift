import SwiftUI

/// The four things somebody changes standing in front of a shelf.
///
/// Condition, where it is, what they think of it, and whether they still have
/// it. Not platform, category, title or artwork - those are desk work with
/// pickers behind them, and belong on the web client until these apps are full
/// clients rather than being half-built here.
///
/// Only what was touched is sent. Posting the whole entry back would mean this
/// app deciding the value of every field it does not show, and the first time
/// the server grew one, a save from a phone would quietly clear it.
struct EditItemView: View {
    @Environment(\.palette) private var palette
    let item: Item
    /// Handed the updated entry, so the screen behind can redraw without
    /// re-fetching what this call already answered with.
    let onSaved: (Item) -> Void
    /// Told when the entry is gone, so the screens behind can stop showing it.
    /// Without this the detail view stays open on something that no longer
    /// exists and the list keeps a row that leads nowhere.
    var onRemoved: () -> Void = { }

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    // Filled from the entry in `.task`, and refilled whenever the entry changes.
    //
    // Two things had to be true here and only one was. `State(initialValue:)` is
    // read once, so filling in `init` showed the first entry ever edited - that
    // much was fixed. But a `loaded` flag has the same problem one level up:
    // @State survives a sheet being dismissed and reopened, so the flag stayed
    // true and the second entry kept the first one's values.
    //
    // Filled in `.onAppear`, which runs every time the sheet is presented -
    // unlike `init`, which runs once, and unlike a `loaded` flag, which is
    // itself @State and survives the dismissal that should have reset it.
    //
    // Nothing guards it, deliberately. The form is filled when it appears and
    // not again, so typing is safe; and every appearance is a fresh look at
    // whatever entry is being handed in, which is what makes reopening correct.
    @State private var condition: Condition = .unknown
    @State private var status: Status = .owned
    @State private var locationID: Int?
    @State private var notes = ""
    /// Tags as one comma-separated line - the engine takes names and makes any
    /// that are new, so a picker would add a step the server does not.
    @State private var tags = ""
    @State private var barcode = ""
    /// What was paid, and in what money.
    ///
    /// A string rather than a number: an empty box is "not recorded", and a
    /// Double has no way to say that without a second flag beside it.
    @State private var acquiredPrice = ""
    @State private var acquiredCurrency = "SEK"
    /// What it went for, and when.
    ///
    /// Strings for the same reason as the purchase: an empty box is "not
    /// recorded", which a Double cannot say without a flag beside it. The date
    /// is a string too - the engine takes plain `YYYY-MM-DD` - and an empty one
    /// means the sale has no date rather than today's.
    @State private var soldPrice = ""
    @State private var soldOn = ""
    /// When it was bought.
    ///
    /// The price has been here since this sheet existed and the *day* had
    /// nowhere to go, so a purchase could be recorded and never dated - and an
    /// undated purchase is the one thing the price chart cannot place, which is
    /// why entries showed a figure and no line.
    @State private var acquiredOn = ""
    @State private var soldCurrency = "SEK"
    /// The money this instance can convert to, from the engine. Empty until it
    /// answers, and the entry's own value is always in the list.
    @State private var currencies: [(code: String, label: String)] = []
    @State private var scanning = false
    @State private var locations: [Location] = []
    @State private var locationsLoaded = false
    @State private var locationsProblem: String?
    @State private var currenciesProblem: String?
    @State private var makingLocation = false
    @State private var saving = false
    @State private var problem: String?
    @State private var confirmingDelete = false
    @State private var deleting = false

    /// Nothing to send means nothing to do.
    private var changes: [String: Any] {
        var out: [String: Any] = [:]
        if condition.rawValue != (item.condition ?? "unknown") { out["condition"] = condition.rawValue }
        if status.rawValue != (item.status ?? "owned") { out["status"] = status.rawValue }
        if locationID != item.location?.id {
            // NSNull, not nil: a Swift dictionary drops a nil value, and
            // "location removed" would arrive as a request that mentions no
            // location at all - which the server reads as "leave it alone".
            out["location_id"] = locationID ?? NSNull()
        }
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != (item.notes ?? "") { out["notes"] = trimmed }

        // Compared as parsed lists, not as two strings, so "a, b" and "a,b" are
        // the same edit and neither is a reason to write.
        let wantedTags = tags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if wantedTags != (item.tags ?? []) { out["tags"] = wantedTags }
        // Cleared as an empty string rather than omitted, for the same reason
        // the location is sent as null: omitting means "leave it alone", which
        // is not what somebody who emptied the box meant.
        let code = barcode.trimmingCharacters(in: .whitespacesAndNewlines)
        if code != (item.barcode ?? "") { out["barcode"] = code }

        // What was paid. Empty is "not recorded", which is null rather than
        // zero - zero is a real price somebody may have paid.
        let typed = acquiredPrice.trimmingCharacters(in: .whitespacesAndNewlines)
        let asked = typed.isEmpty ? nil : Double(typed.replacingOccurrences(of: ",", with: "."))
        if asked != item.acquiredPrice {
            out["acquired_price"] = asked ?? NSNull()
        }
        if acquiredCurrency != (item.currency ?? "") && !acquiredCurrency.isEmpty {
            out["currency"] = acquiredCurrency
        }

        // And what it sold for.
        //
        // The status is not sent with it. The engine settles that from either
        // half of a sale - a price or a date - so a client that also decided it
        // would be a second opinion on one fact, and the one that is wrong
        // whenever they disagree.
        let soldTyped = soldPrice.trimmingCharacters(in: .whitespacesAndNewlines)
        let soldAsked = soldTyped.isEmpty ? nil : Double(soldTyped.replacingOccurrences(of: ",", with: "."))
        if soldAsked != item.soldPrice {
            out["sold_price"] = soldAsked ?? NSNull()
        }
        let bought = acquiredOn.trimmingCharacters(in: .whitespacesAndNewlines)
        if bought != (item.acquiredOn ?? "") {
            out["acquired_on"] = bought.isEmpty ? NSNull() : bought
        }

        let when = soldOn.trimmingCharacters(in: .whitespacesAndNewlines)
        if when != (item.soldOn ?? "") {
            out["sold_on"] = when.isEmpty ? NSNull() : when
        }
        if soldCurrency != (item.soldCurrency ?? "") && !soldCurrency.isEmpty && soldAsked != nil {
            out["sold_currency"] = soldCurrency
        }
        return out
    }

    /// The list to choose from, with the entry's own value in it.
    ///
    /// A price recorded in something is a fact about what was paid - a picker
    /// that silently changed it on the next save because the instance no longer
    /// offers that currency would rewrite history to suit its options.
    private var currencyChoices: [(code: String, label: String)] {
        if currencies.contains(where: { $0.code == acquiredCurrency }) || acquiredCurrency.isEmpty {
            return currencies
        }
        return [(code: acquiredCurrency, label: acquiredCurrency)] + currencies
    }

    var body: some View {
        Form {
            Section("Condition") {
                Picker("Overall", selection: $condition) {
                    ForEach(Condition.allCases) { Text($0.label).tag($0) }
                }
            }

            Section("Status") {
                Picker("Status", selection: $status) {
                    ForEach(Status.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section("Where it is") {
                Picker("Location", selection: $locationID) {
                    Text("Not set").tag(Int?.none)
                    ForEach(locations) { place in
                        Text(place.label).tag(Int?.some(place.id))
                    }
                }
                if let locationsProblem {
                    Text(locationsProblem).foregroundStyle(palette.bad)
                    Button("Retry locations") { Task { await loadLocations() } }
                } else if locationsLoaded && locations.isEmpty {
                    Text("No locations in this library yet.")
                        .font(.footnote)
                        .foregroundStyle(palette.dim)
                }

                // Making one from here.
                //
                // This used to say places "are made on the web client" - and a
                // shelf is the one thing somebody is most likely to be standing
                // in front of when they notice it is missing. Unlike a category,
                // the engine allows a top-level place, so this can make a room
                // as easily as a box inside one.
                Button("New location…") { makingLocation = true }
                    .font(.footnote)
            }

            Section("Barcode") {
                // Scanned rather than typed: thirteen digits read off a box by
                // hand is where the mistakes come from, and a phone has a camera
                // pointed at the box already.
                HStack {
                    TextField("Not set", text: $barcode)
                        .keyboardType(.numbersAndPunctuation)
                        .foregroundStyle(palette.text)
                    Button {
                        scanning = true
                    } label: {
                        Image(systemName: "barcode.viewfinder")
                    }
                    .buttonStyle(.borderless)
                }
            }

            Section {
                TextField("big box, needs a case", text: $tags)
                    .textInputAutocapitalization(.never)
            } header: {
                Text("Tags")
            } footer: {
                Text("Separated by commas. New ones are made as you use them.")
            }

            Section("Notes") {
                TextEditor(text: $notes)
                    .frame(minHeight: 90)
            }

            // Money, at the foot.
            //
            // What a copy is and where it lives are what somebody opens this
            // sheet to change; what it cost and what it fetched are recorded
            // once and rarely touched again. They were second and third, above
            // the notes, so the common edits sat below the rare ones.
            Section {
                DayField(label: "Bought on", day: $acquiredOn)
                // What it cost, in the money it was paid in.
                //
                // The currency is the entry's own rather than the instance's:
                // somebody who paid in kronor recorded kronor, and the page that
                // reads it converts. Rewriting it here would change what was
                // paid to suit how it is shown.
                HStack {
                    TextField("Not recorded", text: $acquiredPrice)
                        .keyboardType(.decimalPad)
                        .foregroundStyle(palette.text)
                    Picker("", selection: $acquiredCurrency) {
                        ForEach(currencyChoices, id: \.code) { choice in
                            Text(choice.label).tag(choice.code)
                        }
                    }
                    .labelsHidden()
                }
            } header: {
                Text("Acquired")
            } footer: {
                Text("A purchase with a day on it is a point on the price chart. "
                     + "Without one there is nowhere to put it.")
            }

            Section {
                HStack {
                    TextField("Not sold", text: $soldPrice)
                        .keyboardType(.decimalPad)
                        .foregroundStyle(palette.text)
                    Picker("", selection: $soldCurrency) {
                        ForEach(currencyChoices, id: \.code) { choice in
                            Text(choice.label).tag(choice.code)
                        }
                    }
                    .labelsHidden()
                }
                DayField(label: "Sold on", day: $soldOn)
            } header: {
                Text("Sold")
            } footer: {
                // Said once, here, rather than left to be discovered by watching
                // the status change after a save.
                Text("Filling either of these marks the entry as sold.")
            }

            if let currenciesProblem {
                Section {
                    Text(currenciesProblem).foregroundStyle(palette.bad)
                    Button("Retry currencies") { Task { await loadCurrencies() } }
                }
            }

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
            }

            // Removing an entry, at the bottom of the editor.
            //
            // Not a swipe on the list: a phone is where a mistaken tap happens,
            // and a gesture that removes something without opening it is one
            // nobody can check first. Getting here means having opened the
            // entry, chosen Edit, and scrolled past everything else.
            Section {
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Text(deleting ? "Removing…" : "Remove this entry")
                }
                .disabled(deleting)
            } footer: {
                Text("The photographs go with it. This cannot be undone from here.")
                    .foregroundStyle(palette.faint)
            }
            .listRowBackground(palette.surface)
        }
        // Same as the browser: a Form paints its own background.
        .scrollContentBackground(.hidden)
        .background(palette.base)
        // Every section in a Form sits on a card of its own, and the card is
        // what a person actually sees. Applied to the whole Form rather than
        // section by section, which is four chances to miss one.
        .listRowBackground(palette.surface)
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save") { save() }
                    // Disabled with nothing to send, so the button says whether
                    // anything was actually changed.
                    .disabled(saving || changes.isEmpty)
            }
        }
        .task { await loadCurrencies() }
        .onAppear {
            // From the entry, not from a default. A sheet opening on "Not
            // graded" over something graded Mint is one save away from losing
            // the grade.
            condition  = Condition(rawValue: item.condition ?? "unknown") ?? .unknown
            status     = Status(rawValue: item.status ?? "owned") ?? .owned
            locationID = item.location?.id
            notes      = item.notes ?? ""
            tags       = (item.tags ?? []).joined(separator: ", ")
            barcode    = item.barcode ?? ""
            acquiredPrice = item.acquiredPrice.map { String(format: "%.2f", $0) } ?? ""
            acquiredCurrency = item.currency ?? "SEK"
            soldPrice = item.soldPrice.map { String(format: "%.2f", $0) } ?? ""
            soldOn = item.soldOn ?? ""
            acquiredOn = item.acquiredOn ?? ""
            // The sale's own currency, falling back to the entry's: a sale with
            // nothing said was made in the money the copy was bought in, which
            // is the rule the engine applies too.
            soldCurrency = item.soldCurrency ?? item.currency ?? "SEK"
        }
        // Named in the question, because "are you sure" answers nothing - the
        // thing worth checking is *which* entry, and a title is the only part of
        // this a person can verify.
        .confirmationDialog("Remove “\(item.title)”?",
                            isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("The photographs go with it. This cannot be undone from here.")
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                ScannerSheet(title: "Scan a barcode") { code in
                    barcode = code
                }
            }
            .themedSheet()
        }
        .sheet(isPresented: $makingLocation) {
            NavigationStack {
                NewLocationSheet(places: locations,
                                 libraryID: session.libraryID,
                                 client: session.client) { made in
                    // Into the picker and selected: somebody who has just named
                    // the shelf they are standing at meant to put this there.
                    locations.append(made)
                    locationID = made.id
                }
            }
            .themedSheet()
        }
        .task { await loadLocations() }
    }

    private func loadLocations() async {
        guard let client = session.client, let scope = session.catalogScope else { return }
        do {
            let places = try await client.locations(libraryID: scope.library)
            guard scope == session.catalogScope, !Task.isCancelled else { return }
            locations = places
            locationsLoaded = true
            locationsProblem = nil
        } catch {
            if !Task.isCancelled { locationsProblem = error.localizedDescription }
        }
    }

    private func loadCurrencies() async {
        guard let client = session.client else { return }
        do {
            currencies = try await client.currencies()
            currenciesProblem = nil
        } catch {
            if !Task.isCancelled { currenciesProblem = error.localizedDescription }
        }
    }

    private func remove() {
        guard let client = session.client else { return }
        deleting = true
        problem = nil
        Task {
            do {
                try await client.deleteItem(id: item.id)
                // Told before dismissing: the callback tears down the screen
                // behind this one, and doing it the other way round leaves a
                // moment where a detail view is showing a deleted entry.
                onRemoved()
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
            deleting = false
        }
    }

    private func save() {
        let payload = changes
        guard !payload.isEmpty, let client = session.client else { return }
        saving = true
        problem = nil
        Task {
            do {
                let updated = try await client.updateItem(id: item.id, changes: payload)
                onSaved(updated)
                dismiss()
            } catch is CancellationError {
                // The sheet went away. Nothing to report to a screen that is
                // no longer there.
            } catch let error as APIClient.Failure {
                if case let .signedOut(reason) = error {
                    session.signedOutByServer(reason)
                    dismiss()
                } else {
                    // The server's own words. It knows whether this was a
                    // read-only token, a library this account may not write to,
                    // or a value it would not take - three different things to
                    // do next.
                    problem = error.errorDescription
                }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            saving = false
        }
    }
}

/// A day, as a calendar rather than as typing.
///
/// The engine takes plain `YYYY-MM-DD` and this app has passed that around as a
/// string throughout - which is right, because an empty string is "not recorded"
/// and a `Date` has no way to say that without a second flag beside it. What was
/// wrong was making somebody *type* it on a phone, digit by digit, with a
/// keyboard that offers no help and no way to know what day last Tuesday was.
///
/// So: a string outside, a `DatePicker` inside, and one place that converts
/// between them. `PricePoint.day` is the same formatter for the same reason -
/// fixed-format and UTC, because a device formatter reads against whatever
/// locale and calendar the phone is set to, and a date that changes meaning with
/// a system setting is not a date.
///
/// A switch rather than a blank field, because "no day" has to stay sayable: an
/// entry bought at a boot sale years ago may genuinely have no date, and a
/// picker that always holds *some* day would invent one.
struct DayField: View {
    @Environment(\.palette) private var palette
    let label: String
    @Binding var day: String

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var known: Bool { !day.trimmingCharacters(in: .whitespaces).isEmpty }

    /// What the picker shows. Today when nothing is recorded, so switching the
    /// day on lands somewhere sensible rather than in 2001.
    private var chosen: Binding<Date> {
        Binding(
            get: { DayField.formatter.date(from: day) ?? Date() },
            set: { day = DayField.formatter.string(from: $0) }
        )
    }

    var body: some View {
        // The calendar, always. There was a switch above it and the picker only
        // appeared once it was on - two taps to record a date, on the screen
        // where somebody is already typing a price.
        //
        // A date is still clearable: "Not recorded" says so plainly and puts the
        // day back to nothing, which is what the engine reads as "forget it".
        // That is the rarer action of the two, so it is the one behind a tap.
        HStack {
            Text(label)
            Spacer()
            if known {
                DatePicker(label, selection: chosen, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                Button {
                    day = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.faint)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear \(label)")
            } else {
                Button("Not recorded") {
                    // Today, so the picker opens somewhere sensible rather than
                    // in 2001.
                    day = DayField.formatter.string(from: Date())
                }
                .font(.footnote)
                .foregroundStyle(palette.dim)
            }
        }
    }
}
