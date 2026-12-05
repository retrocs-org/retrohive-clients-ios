import Foundation

/// Everything this app decodes, and nothing else.
///
/// The version before this carried the full catalogue model - editing, syncing,
/// metadata review, admin - against an API that has moved on. What is left is a
/// sign-in and a read-only browser, so what is left here is what those two need.
///
/// Fields the server may omit are optional. A browser that refuses to draw a
/// list because one entry has no release year is worse than one that leaves a
/// gap, and `Codable` fails the whole response rather than the one row.

// MARK: - Envelope

/// The API wraps everything in `{ "data": … }`, and sometimes adds `meta`.
struct Envelope<T: Decodable>: Decodable {
    let data: T
    let meta: Meta?

    struct Meta: Decodable {
        let page: Int?
        let pages: Int?
        let total: Int?
    }
}

/// What the API sends when it refuses.
///
/// Decoded rather than guessed at: the engine says why in `error.message`, and
/// showing that is almost always better than a status code turned into a
/// sentence of our own.
struct APIErrorBody: Decodable {
    let error: Detail

    struct Detail: Decodable {
        let code: String?
        let message: String?
    }
}

// MARK: - Sign-in

struct LoginResponse: Decodable {
    let token: String
    let user: User

    struct User: Decodable {
        let id: Int
        let username: String
        let displayName: String?
        let isAdmin: Bool?

        var name: String {
            if let d = displayName, !d.isEmpty { return d }
            return username
        }
    }
}

// MARK: - Reading

/// A library, as the switcher needs it.
struct Library: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    let slug: String?
    /// What this account may do here - "owner", "curator", "viewer".
    ///
    /// The list has always carried it and this app never read it, so every shelf
    /// looked equally yours. Editing needs it: a library's *settings* are the
    /// owner's to change, and the engine says so with a 403.
    let access: String?
    let description: String?
    let kind: String?
    let color: String?
    let photoApproval: Bool?
    let isPersonal: Bool?

    /// The access levels this library will actually hand out.
    ///
    /// Read from the engine rather than listed here, because it varies: a
    /// personal library offers `["viewer"]` and nothing else, and inviting
    /// somebody as a contributor to one is refused with "That is not a level
    /// this library hands out". A picker with a fixed list would offer choices
    /// that fail on save.
    let invitableLevels: [String]?

    /// Whether this account may change the library's own settings.
    ///
    /// Owner, because that is what `api_libraries_update()` requires - not a
    /// second opinion about what a curator may do. A screen that offered the
    /// form to a curator would be offering a refusal.
    var mayEditSettings: Bool { access == "owner" }
}

/// Somebody on a library, and what they may do with it.
///
/// `status` is `pending` until they answer: the engine refuses to change the
/// access of somebody who has not accepted - "That person has not accepted yet,
/// so there is nothing to change" - so a screen has to show the difference
/// rather than offer a control that will be refused.
struct LibraryMember: Decodable, Identifiable, Hashable {
    let userId: Int
    let username: String
    let displayName: String?
    let access: String
    let status: String?
    let grantedAt: String?

    var id: Int { userId }
    var name: String { displayName?.isEmpty == false ? displayName! : username }
    var hasAccepted: Bool { (status ?? "accepted") == "accepted" }
    var isOwner: Bool { access == "owner" }

    // No CodingKeys: the client decodes with `.convertFromSnakeCase`, so
    // `user_id` reaches `userId` on its own. Spelling them out here would be a
    // second copy of that rule, and a wrong one fails silently rather than
    // refusing to compile.
}

/// An account that could be invited: id, name, nothing else.
struct DirectoryPerson: Decodable, Identifiable, Hashable {
    let id: Int
    let username: String
    let displayName: String?

    var name: String { displayName?.isEmpty == false ? displayName! : username }

    // Snake case is converted by the decoder, as above.
}

/// A library as an administrator sees it, across the whole instance.
///
/// Separate from `Library`, which is one of *yours* and needs a name and an id
/// to switch to. This is every library on the instance including ones the
/// administrator is not a member of - so it carries who owns it, how much is in
/// it, and whether it is switched on, none of which a switcher has any use for.
struct AdminLibrary: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let slug: String?
    let kind: String?
    let owner: Ref?
    let itemCount: Int?
    let isActive: Bool?
    let isPersonal: Bool?
    let pendingImages: Int?
    let color: String?

    /// "Private" or "Public", capitalised for a screen rather than for a column.
    var kindLabel: String {
        switch kind {
        case "public": return "Public"
        case "private": return "Private"
        default: return kind?.capitalized ?? "—"
        }
    }
}

/// A named thing with an id - a platform, a category, a company.
struct Ref: Codable, Hashable {
    let id: Int?
    let name: String?
}

/// The cover picture, which the API resolves for us.
///
/// `thumb` and `display` are already the right size. `source` says whether what
/// came back is a photograph of this copy or a stock picture of the format -
/// worth keeping, because a shelf of identical stock images looks like a shelf
/// of photographs until somebody notices.
struct Cover: Codable, Hashable {
    let thumb: String?
    let display: String?
    let source: String?

    var isStock: Bool { source == "stock" || source == "category" }
}

/// A place something is kept, for the picker on the edit sheet.
struct Location: Codable, Identifiable, Hashable {
    let id: Int
    let name: String
    /// What it is called, all the way down: "Retroway 22 › Basement › Shelf 1".
    let breadcrumb: String?
    /// The materialised id path - "/1/2/3/" - which is what the column holds and
    /// what a subtree query needs. **Not a label.** Reading it as one is what
    /// filled this picker with "/1/2/3/" instead of names.
    let path: String?

    /// The full name where there is one, because two shelves called "Shelf 1"
    /// are told apart by what they are in.
    var label: String {
        if let b = breadcrumb, !b.isEmpty { return b }
        return name
    }
}

/// What can be changed from a phone, and what it is called.
///
/// Deliberately short. These are the four things somebody changes while standing
/// in front of a shelf: what state it is in, where it now is, what they think of
/// it, and whether they still have it. Everything else - platform, category,
/// title, artwork - is desk work with pickers behind it, and belongs on the web
/// client until these apps are full clients.
enum Condition: String, Codable, CaseIterable, Identifiable {
    case unknown, mint, near_mint, very_good, good, fair, poor
    var id: String { rawValue }
    var label: String {
        switch self {
        case .unknown:   return "Not graded"
        case .mint:      return "Mint"
        case .near_mint: return "Near mint"
        case .very_good: return "Very good"
        case .good:      return "Good"
        case .fair:      return "Fair"
        case .poor:      return "Poor"
        }
    }
}

enum Status: String, Codable, CaseIterable, Identifiable {
    case owned, wishlist, ordered, sold
    var id: String { rawValue }
    var label: String {
        switch self {
        case .owned:    return "Owned"
        case .wishlist: return "Wanted"
        case .ordered:  return "On order"
        case .sold:     return "Sold"
        }
    }
}

/// One entry, as much of it as a read-only browser shows.
struct Item: Codable, Identifiable, Hashable {
    let id: Int
    let title: String
    let subtitle: String?
    let releaseYear: Int?
    let kindLabel: String?
    /// What sort of thing this is - `machine`, `peripheral`, `game` and the
    /// rest. The web client tests the same value to decide whether to offer
    /// fitting, which is a question only a machine has.
    let kind: String?
    /// Which section it is in. Only shown when a list crosses sections, which is
    /// what a search does - a row is otherwise obviously in the tab it is under.
    let domain: String?
    let conditionLabel: String?
    let hasBox: Bool?
    let notes: String?
    /// Free labels on this copy: "big box", "needs a case".
    ///
    /// Names, not ids - the engine sends and accepts the words, and a tag that
    /// does not exist yet is made by using it. That is what separates a tag from
    /// a category: nobody has to agree on it first.
    let tags: [String]?
    let barcode: String?
    let catalogNumber: String?
    let description: String?
    let platform: Ref?
    let library: Ref?
    let category: Ref?
    let developer: Ref?
    let publisher: Ref?
    let location: Place?
    let locationPosition: String?
    let cover: Cover?

    // The raw values, for an editor that has to show what is set rather than
    // what it is called.
    let condition: String?
    let status: String?
    // Whether this account may change it. The server decides and says so; a
    // client that works it out from a role will disagree the moment membership
    // does something the client did not model.
    let canEdit: Bool?
    /// Whether anybody can be asked what a copy is worth.
    ///
    /// The engine answers it from the sources it has enabled, so a price source
    /// added later shows the valuation button without this app being touched -
    /// and an app that guessed from a list of source names would be a second
    /// place to update.
    let canValue: Bool?
    /// And whether anybody is asked about *this* entry's branch.
    ///
    /// Sources are switched on per branch of the category tree and inherit
    /// downward, so whether a lookup is worth offering depends on where the
    /// entry is filed. This app offered "Look up details" on every entry, so a
    /// demo filed under a branch nobody is asked about led to a screen that
    /// could only come back empty.
    ///
    /// Per entry, unlike `canValue`, which is about the instance: two entries in
    /// one library can differ.
    ///
    /// Optional and defaulted, because an older engine does not send it - and an
    /// app that cannot tell should offer the lookup rather than hide it. A
    /// button that leads to "asked: nobody" is a smaller fault than a missing
    /// button somebody cannot find.
    let canLookUp: Bool?
    /// What a copy in this state is worth, when anybody has said.
    ///
    /// Matched to this entry's own completeness by the engine rather than sent
    /// as six numbers: a loose disc and a boxed copy are worth very different
    /// money, and the one that matters is the one on the shelf.
    let valuation: Valuation?
    /// What was paid, and in what money.
    ///
    /// The entry's own currency: somebody who paid in kronor recorded kronor.
    /// `acquiredShown` is the same figure converted, when there is a rate and it
    /// differs - absent otherwise, so a screen asks whether there is a second
    /// figure rather than comparing two numbers and guessing.
    let acquiredPrice: Double?
    let acquiredOn: String?
    let currency: String?
    let acquiredShown: Valuation.Converted?
    /// What it went for, when it went.
    ///
    /// The engine has sent all three since the sale columns were added and this
    /// app decoded past them, so the chart could draw what a copy was worth and
    /// never what this one actually fetched.
    ///
    /// The sale keeps its own currency: bought in kronor and sold in euros is
    /// ordinary, and a screen comparing the two has to know they are two.
    let soldPrice: Double?
    let soldOn: String?
    let soldCurrency: String?

    struct Place: Codable, Hashable {
        let id: Int?
        let name: String?
        let path: String?
    }

    // Hashed by id; compared by everything.
    //
    // The id is what `NavigationLink(value:)` and `ForEach` need for identity -
    // two rows are the same row when they are the same entry, whatever has since
    // been edited - and hashing the whole of an entry to answer that would be
    // work for nothing.
    //
    // **Equality is a different question, and this used to answer it wrongly.**
    // `==` was `a.id == b.id`, and the comment here said so and then claimed the
    // browser "replaces the element outright" rather than relying on equality.
    // It does replace it - and SwiftUI still compares the old value with the new
    // one to decide whether the row needs redrawing, finds them equal, and skips
    // it. So a photograph added to an entry never appeared on its row: the array
    // held the new cover, the list drew the old one, and only relaunching the app
    // built the rows from scratch.
    //
    // Synthesised `==` compares every field, which is what a redraw decision
    // needs. It stays consistent with the hash: two entries equal by content are
    // the same entry, so they hash the same. The reverse is not required.
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// What a photograph is of.
///
/// The engine's own list, in the order somebody photographing a boxed release
/// works through it - front, back, spine, then what is inside. `unit` is the
/// hardware itself: a motherboard is not a box front.
enum ImageKind: String, CaseIterable, Identifiable, Sendable {
    case box_front, box_back, box_spine, media, manual, extras, screenshot, unit, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .box_front:  return "Box front"
        case .box_back:   return "Box back"
        case .box_spine:  return "Box spine"
        case .media:      return "Media"
        case .manual:     return "Manual"
        case .extras:     return "Extras"
        case .screenshot: return "Screenshot"
        case .unit:       return "The unit itself"
        case .other:      return "Other"
        }
    }
}

/// A photograph attached to an entry.
struct ItemImage: Decodable, Identifiable, Hashable {
    let id: Int
    let kind: String?
    let caption: String?
    let isPrimary: Bool?
    /// `approved` or `pending`. The engine decides which on upload, from the
    /// instance's own setting - a client that guessed would be wrong on half the
    /// instances and would have to be told when the setting changed.
    let approvalState: String?
    /// `official` or `personal`.
    ///
    /// The publisher's own artwork against somebody's photograph of their copy.
    /// They answer different questions - what the release looked like new, and
    /// what this copy is like now - and the engine has drawn the line since
    /// item_images was written. This app was showing them in one strip.
    let provenance: String?

    /// The three sizes, nested as the engine nests them.
    ///
    /// Read at the top level before this, where they are not - so every
    /// thumbnail was nil and every photo row drew nothing. The engine has always
    /// grouped them under `urls`, and a flat guess is the kind of mistake that
    /// looks like a broken image rather than a broken decode.
    /// Hashable with the rest, because `ItemImage` is - and a nested type that
    /// is not drags the conformance out from under whatever holds it, which the
    /// compiler reports against the outer struct rather than here.
    struct URLs: Decodable, Hashable {
        let thumb: String?
        let display: String?
        let original: String?
    }
    let urls: URLs?

    var thumb: String? { urls?.thumb }
    var display: String? { urls?.display }

    var waiting: Bool { approvalState == "pending" }
}

/// What the engine says about a scanned code.
///
/// `found` rather than an empty list meaning the same thing: nothing on the
/// shelf and a barcode the account cannot see are different situations, and only
/// the server can tell them apart.
struct BarcodeResult: Decodable {
    let barcode: String
    let found: Bool
    let items: [Item]
}

/// A sign-in on some device.
struct AppToken: Decodable, Identifiable {
    let id: Int
    let name: String?
    /// The first few characters, which is all anybody sees after it is made -
    /// enough to tell two apart, not enough to use.
    let prefix: String?
    /// `read` or `write`. A phone that can only browse is a different thing to
    /// leave lying around from one that can edit.
    let scope: String?
    let platform: String?
    let lastUsedAt: String?
    let expiresAt: String?
    let revokedAt: String?
    let createdAt: String?

    var revoked: Bool { (revokedAt ?? "").isEmpty == false }
}

/// A library somebody belongs to, and how.
struct LibraryMembership: Decodable, Identifiable {
    let id: Int
    let name: String
    let slug: String?
    let access: String?
    let accessLabel: String?
    let itemCount: Int?
    let memberCount: Int?
    /// Who invited you, or offered you ownership. Only an invitation has one.
    var invitedBy: String?
}

/// The three lists a person's library access divides into, as the web client
/// divides them: what you have, what is waiting on you, and what is open.
struct LibraryAccess {
    let mine: [LibraryMembership]
    let invitations: [LibraryMembership]
    let joinable: [LibraryMembership]
    /// How many things are waiting on a decision - the engine counts it so a
    /// client drawing a badge does not have to add two lists up.
    let waiting: Int
}

/// One kind of notification, and how somebody wants it.
///
/// Two switches rather than one setting: in-app and by mail are separate
/// channels, and wanting a badge without an email is the ordinary case.
struct NotificationPref: Identifiable {
    let kind: String
    let label: String
    let description: String?
    var inApp: Bool
    var byMail: Bool
    /// Whether this account has ever said, as opposed to inheriting the default
    /// for the kind. Not shown, but it is the difference between "off" and
    /// "nobody has chosen", which only the server can tell apart.
    let explicit: Bool

    var id: String { kind }
}

/// One choice offered by a `select` setting.
struct SettingOption: Identifiable, Hashable {
    let value: String
    let label: String
    var id: String { value }
}

/// One instance setting, as the engine describes it.
///
/// The value arrives as whatever JSON the setting is - a bool, a number, a
/// string - so it is decoded loosely and read back through `kind`. Modelling one
/// struct per kind would mean this app knowing the schema, which is the thing
/// the engine deliberately sends instead.
struct Setting: Identifiable {
    let name: String
    /// `bool`, `int`, `select`, `text`, `url` or `secret`.
    let kind: String
    let label: String
    let help: String?
    /// A named type rather than a tuple: `ForEach` needs something identifiable
    /// to iterate, and a tuple cannot conform to anything.
    let options: [SettingOption]
    /// Absent for a secret - the engine never sends one back.
    let isSet: Bool?

    var id: String { name }

    /// The current value, in the shape the row that draws it wants.
    var boolValue: Bool
    var textValue: String
}

/// A group of settings, as the engine groups them.
struct SettingsSection: Identifiable {
    let key: String
    let label: String
    let help: String?
    var fields: [Setting]

    var id: String { key }
}

/// One thing that happened, addressed to this account.
struct Notice: Identifiable {
    let id: Int
    let kind: String
    let subject: String
    let body: String?
    /// Where it points on the web client. Not followed here - a path is a web
    /// route, and guessing which screen it corresponds to would be this app
    /// inventing a map the engine never gave it.
    let linkPath: String?
    let read: Bool
    let createdAt: String?

    /// Read loosely, because a notice's body and link are whatever the kind
    /// that raised it put there.
    init?(_ raw: [String: Any]) {
        guard let id = raw["id"] as? Int else { return nil }
        self.id = id
        self.kind = raw["kind"] as? String ?? ""
        self.subject = raw["subject"] as? String ?? "—"
        self.body = raw["body"] as? String
        self.linkPath = raw["link_path"] as? String
        self.read = raw["read"] as? Bool ?? false
        self.createdAt = raw["created_at"] as? String
    }
}

/// What a copy in this condition fetches, as somebody observed it.
struct Valuation: Codable, Hashable {
    let amount: Double
    let currency: String
    /// Which condition the price is for - already matched to this entry's own
    /// completeness by the engine, so there is nothing to choose here.
    let band: String
    let observedOn: String
    /// How much the number is worth believing.
    ///
    /// A price with no volume beside it is a guess wearing a decimal point:
    /// $599.50 and "rare" says something quite different from $599.50 and
    /// "3 sales per year". Both are kept as the source worded them.
    let salesCount: Int?
    let volumeNote: String?

    /// The same amount in the money this instance shows, when there is a rate to
    /// convert by.
    ///
    /// Absent when the instance shows what the source quoted, or when no rate
    /// exists for the pair - and in that second case the figure above is still
    /// dollars, which the screen has to admit rather than paper over.
    let shown: Converted?

    struct Converted: Codable, Hashable {
        let amount: Double
        let currency: String
        let rate: Double?
    }

    /// The band in words. `cib` is the only one whose slug is not the word.
    var bandLabel: String {
        band == "cib" ? "complete" : band.replacingOccurrences(of: "_", with: " ")
    }

    /// What to lead with: the converted figure where there is one.
    var display: String {
        Self.money(shown?.amount ?? amount, shown?.currency ?? currency)
    }

    /// What the source published, for the line underneath. Nil when that is
    /// already what is being shown, so a page does not print one number twice.
    var published: String? {
        shown == nil ? nil : Self.money(amount, currency)
    }

    private static func money(_ amount: Double, _ currency: String) -> String {
        let figure = String(format: "%.2f", amount)
        return currency == "USD" ? "$" + figure : currency + " " + figure
    }
}

/// One observation of what a copy fetched, on a date.
/// One price somebody saw, on a day, for a condition.
///
/// `amount` is decoded leniently because the engine is not consistent: creating
/// one answers `"400.00"` and listing them answers `400`. Rather than make the
/// server change under a client that already works, this takes either - which is
/// what `LenientDouble` is for.
///
/// `source` is `manual` for one somebody typed and a provider's name for one
/// fetched. Both can be removed, checked against the engine rather than assumed:
/// there is no rule that a fetched price is permanent.
struct PriceObservation: Decodable, Identifiable, Hashable {
    let id: Int
    let amount: Double
    let currency: String?
    let band: String?
    let observedOn: String?
    let source: String?

    /// Typed by a person, as against fetched from a price source.
    var isManual: Bool { (source ?? "manual") == "manual" }

    enum CodingKeys: String, CodingKey {
        case id, amount, currency, band, source
        case observedOn = "observed_on"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        currency = try c.decodeIfPresent(String.self, forKey: .currency)
        band = try c.decodeIfPresent(String.self, forKey: .band)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        observedOn = try c.decodeIfPresent(String.self, forKey: .observedOn)
        // A number or a string, because the engine sends both.
        if let d = try? c.decode(Double.self, forKey: .amount) {
            amount = d
        } else {
            amount = Double(try c.decode(String.self, forKey: .amount)) ?? 0
        }
    }
}

struct PricePoint: Decodable, Hashable, Identifiable {
    let amount: Double
    let observedOn: String
    var id: String { observedOn + "-" + String(amount) }

    /// The day, parsed once.
    ///
    /// The engine sends plain `YYYY-MM-DD`, so this is fixed-format and UTC on
    /// purpose: a device formatter would read it against whatever locale and
    /// calendar the phone is set to, and a chart whose x axis moves with the
    /// system settings is a chart that cannot be compared with the web client's.
    var date: Date? { PricePoint.day.date(from: observedOn) }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

/// The signed-in person.
struct Profile: Decodable {
    let id: Int
    /// What other people's library memberships point at. Not editable from a
    /// profile page - the engine says so, and renaming one is a different job.
    let username: String
    let displayName: String?
    let email: String?
    let emailVerified: Bool?
    let role: String?
    let avatar: String?
    let createdAt: String?
    let lastLoginAt: String?

    /// What to call them: the name they chose, or the one they sign in with.
    var name: String {
        let shown = (displayName ?? "").trimmingCharacters(in: .whitespaces)
        return shown.isEmpty ? username : shown
    }

    /// One or two letters, for when there is no photograph.
    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

/// A candidate from a metadata source.
///
/// Kept as the raw JSON it arrived as, not as a struct. The engine requires the
/// candidate be sent back "exactly as the search returned it", and every source
/// decorates it differently - TMDB carries fields TheTVDB does not. Modelling it
/// would mean this app deciding which of those keys matter, and dropping the
/// rest on the way back.
///
/// Only the few fields worth showing in a list are read out.
struct MetadataCandidate: Identifiable {
    let raw: [String: Any]

    /// Stable within one search, which is all a list needs.
    let id: Int

    var title: String { raw["title"] as? String ?? "Untitled" }

    /// The prices this candidate carries, when it is a valuation.
    ///
    /// Read off the raw dictionary like everything else here: a candidate is
    /// whatever the source returned and the engine wants it back verbatim, so
    /// decoding it into a struct and re-encoding would be two chances to change
    /// it.
    var prices: [[String: Any]] { raw["prices"] as? [[String: Any]] ?? [] }
    var year: String? {
        if let y = raw["year"] as? Int { return String(y) }
        if let y = raw["year"] as? String, !y.isEmpty { return y }
        return nil
    }
    var providerLabel: String? { raw["provider_label"] as? String }
    var summary: String? { raw["summary"] as? String }

    /// How many pictures this result offers.
    ///
    /// Counted from the candidate itself, which already carries them - so a list
    /// can say which results have artwork without asking the server about each
    /// one. Whether the entry already has them is a different question, and one
    /// only the preview can answer.
    var imageCount: Int { (raw["images"] as? [[String: Any]])?.count ?? 0 }

    /// How much this result actually knows.
    ///
    /// The keys with something in them, minus the ones that describe the result
    /// rather than the release - a provider name is not a fact about the film.
    /// An approximation of what the preview will offer, which is what somebody
    /// scanning a list of results wants: is this one worth opening.
    var factCount: Int {
        let bookkeeping: Set<String> = [
            "images", "provider", "provider_label", "provider_id",
            "expected_platform_id", "external_id", "id", "url", "cover_url",
        ]
        return raw.reduce(into: 0) { total, pair in
            guard !bookkeeping.contains(pair.key) else { return }
            switch pair.value {
            case let s as String where !s.isEmpty:        total += 1
            case let a as [Any] where !a.isEmpty:         total += 1
            case let d as [String: Any] where !d.isEmpty: total += 1
            case is Int, is Double, is Bool:              total += 1
            default: break
            }
        }
    }
}

/// A picture a source offers.
///
/// Identified by its position in the list, because that is what the engine's
/// `artwork` parameter selects on - it walks the candidate's own images by index
/// rather than by anything in them.
struct MetadataImage: Identifiable {
    let index: Int
    let url: String
    let kind: String?
    /// Whether this entry already has it. Shown rather than hidden: somebody
    /// looking at a lookup wants to know the front is covered, not to wonder
    /// where it went.
    let alreadyHere: Bool

    var id: Int { index }
}

/// One field a source offers, and what the entry says now.
struct MetadataField: Identifiable {
    let field: String
    let label: String
    let value: String?
    /// What is already there. A field that would overwrite something is a
    /// different decision from one filling a blank, and only the person can make
    /// it.
    let current: String?

    var id: String { field }
    var wouldReplace: Bool { !(current ?? "").isEmpty && current != value }

    /// Read by hand rather than decoded.
    ///
    /// The engine passes a field's value through as whatever it is - a year is a
    /// number, a title is a string - and `Decodable` with `String?` throws on the
    /// first number it meets. That threw away the *whole array*, so a lookup
    /// offering eight facts showed none and said the entry already had
    /// everything.
    ///
    /// One bad field should cost that field, not the list.
    init?(_ raw: [String: Any]) {
        guard let field = raw["field"] as? String else { return nil }
        self.field = field
        self.label = raw["label"] as? String ?? field
        self.value = MetadataField.text(raw["value"])
        self.current = MetadataField.text(raw["current"])
    }

    /// Whatever it is, as something to show.
    private static func text(_ any: Any?) -> String? {
        switch any {
        case let s as String: return s
        case let i as Int:    return String(i)
        case let b as Bool:   return b ? "Yes" : "No"
        case let d as Double: return d == d.rounded() ? String(Int(d)) : String(d)
        default: return nil
        }
    }
}

/// One end of a fitting: a card in a machine, or the machine it is in.
struct ItemLink: Decodable, Identifiable, Hashable {
    let linkId: Int
    let id: Int
    let title: String
    /// `installed_in`, `bundled_with`, and the rest the engine names.
    let relation: String?
    let note: String?
}

/// What an entry contains, and what contains it.
///
/// Both directions in one answer, because "what is in this machine" and "what is
/// this card sitting in" are the same table read two ways - and a client with
/// one of them has half the picture.
struct ItemLinks: Decodable {
    let contains: [ItemLink]
    let inside: [ItemLink]
}

/// How a list is ordered.
///
/// Four of the fourteen the engine offers. Value, price, rating and the rest are
/// desk questions with a table behind them: a phone row shows a title, a machine
/// and a year, so a list sorted by something it cannot display is a setting that
/// looks broken.
///
/// `added` is the one a phone actually wants - somebody who has just catalogued
/// five things at a fair wants to see those five, and alphabetical buries them.
enum SortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case title
    case added
    case updated
    case year

    var id: String { rawValue }

    var label: String {
        switch self {
        case .title:   return "Title"
        case .added:   return "Recently added"
        case .updated: return "Recently changed"
        case .year:    return "Year"
        }
    }
}

/// A machine, or a format - what an entry is *on*.
///
/// Chosen before the category, because the tree hangs off it: "PC › Software ›
/// Games › Action" and "Amiga › Software › Games › Action" are different
/// branches of different platforms with the same shape.
struct Platform: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let slug: String?
    /// Which sections this machine takes part in - Blu-ray is video, the C64 is
    /// software and hardware.
    ///
    /// The engine has sent this on every platform for a long time and this app
    /// dropped it, so a picker meant to narrow a choice offered every machine on
    /// the shelf: "add a movie" listed the Amiga.
    ///
    /// Optional and defaulted, because an older engine did not send it and a
    /// missing key must not make the whole list fail to decode - and because
    /// "the answer did not arrive" and "this platform is in no section" have to
    /// stay tellable apart. Both end up offering the platform, which is the safe
    /// direction: a filter that cannot narrow shows everything rather than
    /// nothing.
    let domains: [String]?

    /// Is this machine part of that section?
    ///
    /// A platform declaring no sections at all is kept: that is a row somebody
    /// added by hand without saying, and hiding it would make their own machine
    /// vanish from the form with no way to tell why. The same rule the web
    /// client applies, deliberately - a platform offered in one client and
    /// hidden in the other is a difference somebody has to work out for
    /// themselves.
    func belongs(to domain: Domain) -> Bool {
        guard let domains, !domains.isEmpty else { return true }
        return domains.contains(domain.rawValue)
    }
}

/// A branch of the tree, for the picker on the new-entry form.
///
/// Carries its own `platformId` and `domain`, which is what makes one picker do
/// the work of three: choosing "PC › Software › Games › Action" has already said
/// which machine and which section, so the form does not have to ask again and
/// cannot be given an inconsistent answer.
struct Category: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    /// The full branch, as a person reads it.
    let path: String?
    /// Which branch this hangs from, used to tell a heading from a leaf.
    let parentId: Int?
    let domain: String?
    let role: String?
    let platformId: Int?
    let libraryId: Int?

    var label: String {
        if let p = path, !p.isEmpty { return p }
        return name
    }
}

/// The four sections the browser offers.
///
/// The same four the web client has, and the same words: somebody moving between
/// the two should not have to learn a second vocabulary for one shelf.
enum Domain: String, CaseIterable, Identifiable {
    case software, hardware, video, audio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .software: return "Software"
        case .hardware: return "Hardware"
        case .video:    return "Video"
        case .audio:    return "Audio"
        }
    }

    var symbol: String {
        switch self {
        case .software: return "gamecontroller"
        case .hardware: return "cpu"
        case .video:    return "film"
        case .audio:    return "music.note"
        }
    }
}

/// What this build is, for the one line that says so.
///
/// `CFBundleShortVersionString` is the marketing version - 1.0.0 - and
/// `CFBundleVersion` is the build, which the Makefile writes from the BUILD file
/// on every build. Read rather than restated, so a screen cannot claim a version
/// the binary is not.
enum RetroHive {
    static var buildLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "RetroHive \(version) (build \(build))"
    }
}

/// An account, as an administrator sees it.
///
/// Read-only here. Making accounts, changing roles and setting per-library
/// access each want a form and a set of consequences; a phone is a good place to
/// *find out* who has an account and whether they are switched on, and a poor
/// place to decide who may do what.
struct AdminUser: Decodable, Identifiable, Hashable {
    let id: Int
    let username: String
    let displayName: String?
    let email: String?
    let role: String?
    let isActive: Bool?
    let lastLoginAt: String?
    let signsInVia: String?

    /// The name to lead a row with: what somebody calls themselves if they have
    /// said, and the account name otherwise.
    var shownName: String {
        let display = displayName?.trimmingCharacters(in: .whitespaces) ?? ""
        return display.isEmpty ? username : display
    }
}

/// What the instance is doing, for the statistics screen.
///
/// A subset of `/admin/system-status`: PHP's memory and version, the disk, the
/// database size, and how many requests the window has seen. The web page also
/// draws timelines, slow routes and a client breakdown - those are tables to
/// read across, and a phone is the wrong shape for them.
struct InstanceStatus: Decodable {
    let appVersion: String?
    let serverTime: String?
    let php: Php?
    let system: SystemInfo?
    let database: DatabaseInfo?
    let requests: Requests?

    struct Php: Decodable {
        let version: String?
        let memoryLimit: String?
        let memoryUsedMb: Double?
        let memoryPeakMb: Double?
        let opcacheEnabled: Bool?
    }

    struct SystemInfo: Decodable {
        let diskFreeGb: Double?
        let diskTotalGb: Double?
        let diskUsedPct: Double?
        /// `{"1min": 0.27, "5min": 0.06, "15min": 0.02}`, not an array.
        ///
        /// Checked against the running engine rather than assumed: declared as
        /// `[Double]` this would have thrown on every load, and the screen would
        /// have said "the server did not answer" about an answer it got.
        ///
        /// The keys begin with digits, so they cannot be property names; a
        /// dictionary reads them without a CodingKeys block that would have to
        /// be kept in step by hand.
        let loadAverage: [String: Double]?
    }

    struct DatabaseInfo: Decodable {
        let sizeMb: Double?
        let itemCount: Int?
        let tables: Int?
    }

    struct Requests: Decodable {
        let total: Int?
        let avgMs: Double?
        let windowHours: Int?
        /// One bucket an hour, oldest first, each with how many requests and how
        /// many of them failed.
        let timeline: [Hour]?
        /// How the answers came out: 2xx, 3xx, 4xx, 5xx.
        ///
        /// A dictionary because the engine sends one, and because the four keys
        /// are its business rather than this app's - a fifth class would arrive
        /// on its own.
        let byStatus: [String: Int]?
        /// Which routes were asked for most, with what they cost.
        let topRoutes: [Route]?

        struct Hour: Decodable, Hashable, Identifiable {
            let hour: String
            let requests: Int
            let errors: Int
            var id: String { hour }
        }

        struct Route: Decodable, Hashable, Identifiable {
            let method: String?
            let route: String?
            let count: Int?
            let avgMs: Double?
            var id: String { (method ?? "") + " " + (route ?? "") }
        }
    }
}

/// One line in the instance log.
///
/// `severity` is a syslog number - 0 emergency to 7 debug - and the engine sends
/// the word beside it, so this does not keep its own table of what each number
/// means. Two places holding one mapping is how they come to disagree.
struct LogLine: Decodable, Identifiable, Hashable {
    let id: Int
    let channel: String?
    let severity: Int?
    let severityLabel: String?
    let event: String?
    let message: String?
    /// Who did it - `{"id": 1, "name": "testadmin"}`, not a name.
    ///
    /// Declared as a `String` and the screen refused every page with "expected
    /// value of type String... found a dictionary instead". I checked that the
    /// key existed and not what was under it, which is the same mistake
    /// `load_average` taught a fortnight ago and the same fix: read the payload,
    /// not the field list.
    let actor: Ref?
    /// What it was done to - `{"type": "user", "id": 4}`. Its own type because
    /// `type` is a word rather than a name, and a Ref would have called it one.
    let subject: Subject?
    let ip: String?
    let createdAt: String?

    struct Subject: Decodable, Hashable {
        let type: String?
        let id: Int?
    }

    /// Warning and worse, which is what a coloured line is for. Below that a log
    /// is a record rather than a problem, and colouring every line would make
    /// the ones that matter no easier to find.
    var isTrouble: Bool { (severity ?? 7) <= 4 }
}

/// What came back with a page of log lines - which channels exist and how many
/// each holds, so a filter can be offered without a second request.
struct LogPage: Decodable {
    let data: [LogLine]
    let meta: Meta?

    struct Meta: Decodable {
        let channel: String?
        let channels: [String: Int]?
        let retentionDays: Int?
    }
}
