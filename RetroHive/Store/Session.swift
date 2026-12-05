import CryptoKit
import Foundation
import SwiftUI

/// The instance this device is signed in to, and the token for it.
///
/// One at a time. The version before this kept a list and a switcher, which made
/// sense for an app that held a local copy of each - this one holds nothing and
/// reads everything live, so a second instance is a sign-out and a sign-in, and
/// a list of them is a screen nobody needs.
///
/// The address is in `UserDefaults`, which is the right weight for it. The token
/// is in the keychain, which is the only right place for it: `UserDefaults` is a
/// plist in the app container and a backup carries it in the clear.
@MainActor
final class Session: ObservableObject {
    @Published private(set) var address: String?
    @Published private(set) var accountName: String?
    @Published private(set) var token: String?

    private let defaults: UserDefaults
    private let fetchLibraries: (APIClient) async throws -> [Library]
    private static let addressKey = "instance.address"
    private static let accountKey = "instance.account"
    private static let flavourKey = "appearance.flavour"
    private static let serversKey = "instance.servers"
    /// The identity the single-session build used.
    ///
    /// Still read at startup so somebody upgrading is not signed out: their token
    /// is under this id, and the first launch after the update moves it to one of
    /// its own.
    private static let legacyID = UUID(uuidString: "00000000-0000-0000-0000-00000000ffff")!

    /// Every instance this app has a token for.
    ///
    /// More than one because a person can have a shelf at home and a club's
    /// elsewhere, and signing out of one to look at the other loses both
    /// tokens - which means typing a password to answer "what did I catalogue
    /// last week".
    @Published private(set) var servers: [Server] = []
    /// Which of them is in front.
    @Published private(set) var currentServerID: UUID?

    init(defaults: UserDefaults = .standard,
         fetchLibraries: @escaping (APIClient) async throws -> [Library] = { try await $0.libraries() }) {
        self.defaults = defaults
        self.fetchLibraries = fetchLibraries
        servers = Self.loadServers(defaults)
        currentServerID = servers.first(where: { $0.isCurrent })?.id ?? servers.first?.id

        if let current = servers.first(where: { $0.id == currentServerID }) {
            address = current.address
            accountName = current.accountName
            // `?? nil` here too, though an assignment to `String?` would
            // flatten on its own: four reads written two ways invites somebody
            // to wonder which is the careful one.
            token = (try? Keychain.read(for: current.id)) ?? nil
        } else {
            // Nothing in the list: either a fresh install, or one upgrading from
            // the build that held a single session. Read the old identity, and
            // adopt it as the first server if it is there.
            address = defaults.string(forKey: Self.addressKey)
            accountName = defaults.string(forKey: Self.accountKey)
            // Flattened, for the same reason as `use(_:)` below: `read` returns
            // an optional and `try?` wraps it again, so the double is one thing
            // - "there is no token" - rather than two.
            token = (try? Keychain.read(for: Self.legacyID)) ?? nil
            // The token is a condition rather than a value here: an upgrade with
            // no token in the keychain has nothing to adopt, and adopting the
            // address alone would leave a row that looks signed in and fails on
            // its first request.
            //
            // Tested rather than bound, because it is already on `self` and a
            // second name for it would go unused - which is what the compiler
            // was pointing at.
            if let address, token != nil {
                let adopted = Server(id: Self.legacyID, address: address,
                                     accountName: accountName, isCurrent: true)
                servers = [adopted]
                currentServerID = adopted.id
                Self.saveServers(servers, defaults)
                // The token needs no move: the adopted server keeps the old
                // id, so what is already in the keychain is filed correctly.
            }
        }
        // Before the sign-in check below, because the sign-in screen is themed
        // too - and an unrecognised value falls back rather than throwing, so a
        // flavour removed in a later version does not strand somebody on a blank
        // screen.
        flavour = Flavour(rawValue: defaults.string(forKey: Self.flavourKey) ?? "") ?? .mocha
        // An address with no token is a half-signed-out state that nothing can
        // do anything with - a failed keychain read, or a restore onto a new
        // device. Cleared rather than shown as signed in and failing on the
        // first request.
        if token == nil { address = nil; accountName = nil }
    }

    /// One instance this app can sign in to.
    ///
    /// The token is not here - it is in the keychain under `id`, which is what
    /// `UserDefaults` must never hold. This is the part that is safe to write to
    /// a plist: where it is, and whose account.
    struct Server: Identifiable, Codable, Hashable {
        let id: UUID
        var address: String
        var accountName: String?
        var isCurrent: Bool
        var userID: Int? = nil

        var catalogAccount: UUID {
            guard let userID, let root = APIClient.apiRoot(from: address) else { return id }
            let bytes = Array(SHA256.hash(data: Data("\(root.absoluteString)|\(userID)".utf8)).prefix(16))
            return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5],
                               bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11],
                               bytes[12], bytes[13], bytes[14], bytes[15]))
        }

        /// What to show in a menu: the host, without the scheme somebody typed.
        var label: String {
            var s = address
            for prefix in ["https://", "http://"] where s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
            }
            return s.hasSuffix("/") ? String(s.dropLast()) : s
        }
    }

    private static func loadServers(_ defaults: UserDefaults) -> [Server] {
        guard let data = defaults.data(forKey: serversKey),
              let rows = try? JSONDecoder().decode([Server].self, from: data) else { return [] }
        return rows
    }

    private static func saveServers(_ rows: [Server], _ defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(rows) else { return }
        defaults.set(data, forKey: serversKey)
    }

    private var catalogAccount: UUID? {
        servers.first(where: { $0.id == currentServerID })?.catalogAccount
    }

    var catalogScope: CatalogScope? {
        guard isSignedIn, let catalogAccount, let libraryID else { return nil }
        return CatalogScope(account: catalogAccount, library: libraryID)
    }

    var isSignedIn: Bool { token != nil && root != nil }

    var root: URL? {
        guard let address else { return nil }
        return APIClient.apiRoot(from: address)
    }

    var client: APIClient? {
        guard let root else { return nil }
        return APIClient(baseURL: root, token: token)
    }

    // MARK: - Appearance

    /// Which Catppuccin flavour this device wears.
    ///
    /// Kept across launches, unlike the working library: a library is where
    /// somebody is working now, and a theme is what they like. Not on the
    /// server, because it belongs to the device rather than the account - the
    /// same person may want the darkest flavour on a phone at night and another
    /// on a tablet.
    @Published var flavour: Flavour = .mocha {
        didSet { defaults.set(flavour.rawValue, forKey: Self.flavourKey) }
    }

    // MARK: - The library in front

    /// Every library this account can read, and which one is being browsed.
    ///
    /// Here rather than in the browser, because there are four browsers - one per
    /// tab - and each held its own. Choosing a library in Software and then
    /// tapping Hardware showed the default again, because Hardware's copy had
    /// never heard of the choice. Each tab was also fetching the whole list for
    /// itself: four requests for an answer that does not differ between them.
    ///
    /// Not remembered across launches. A library is where somebody is working
    /// now, and reopening the app on last week's shelf is a worse guess than
    /// reopening on their own.
    /// How lists are ordered.
    ///
    /// Here rather than on the browser, because there are four browsers - one
    /// per tab - and each would hold its own. Somebody who puts the list in
    /// "recently added" order to check what they just catalogued means it for
    /// the shelf, not for Software alone.
    ///
    /// Not kept across launches: it is how somebody is working right now, the
    /// same reasoning as the library, and title is the right thing to open on.
    @Published var sort: SortOrder = .title

    @Published private(set) var libraries: [Library] = []
    @Published var libraryID: Int? {
        didSet {
            if let libraryID, let catalogAccount {
                let storage = CatalogScope(account: catalogAccount, library: 0)
                try? storage.write(libraryID, "selected-library", cache: true)
            }
        }
    }
    @Published private(set) var libraryProblem: String?
    @Published private(set) var usingCachedLibraries = false
    private var libraryRequestID: UUID?

    /// Fetch the list once, or again when something has changed it.
    ///
    /// `force` exists because "once" is wrong after a rename: the switcher holds
    /// its own copy, and a shelf that still reads as its old name in the bar
    /// looks like a save that did not happen.
    func loadLibraries(force: Bool = false) async {
        guard force || libraries.isEmpty || usingCachedLibraries,
              let client, let catalogAccount else { return }
        let storage = CatalogScope(account: catalogAccount, library: 0)
        let requestID = UUID()
        libraryRequestID = requestID
        libraryProblem = nil
        let result: [Library]
        do {
            result = try await fetchLibraries(client)
        } catch {
            guard libraryRequestID == requestID, !Task.isCancelled else { return }
            libraryProblem = error.localizedDescription
            if (error as? APIClient.Failure)?.allowsCachedRead == true {
                usingCachedLibraries = true
                if libraries.isEmpty, let saved = storage.read([Library].self, "libraries", cache: true) {
                    setLibraries(saved, preferred: storage.read(Int.self, "selected-library", cache: true))
                }
            } else {
                libraries = []
                libraryID = nil
            }
            return
        }
        guard libraryRequestID == requestID, !Task.isCancelled else { return }
        try? storage.write(result, "libraries", cache: true)
        usingCachedLibraries = false
        setLibraries(result, preferred: storage.read(Int.self, "selected-library", cache: true))
    }

    private func setLibraries(_ result: [Library], preferred: Int?) {
        libraries = result
        let selected = libraryID ?? preferred
        libraryID = result.contains(where: { $0.id == selected }) ? selected : result.first?.id
    }

    private func resetLibraries() {
        libraryRequestID = nil
        libraryProblem = nil
        usingCachedLibraries = false
        libraryID = nil
        libraries = []
    }

    /// Sign in, adding this instance to the list or replacing its entry.
    ///
    /// Reuse storage only when both the normalized server and verified user ID match.
    /// Older saved sessions have no verified user ID and keep their original storage.
    func signIn(address: String, token: String, accountName: String, userID: Int) throws {
        let existing = servers.first { APIClient.apiRoot(from: $0.address) == APIClient.apiRoot(from: address) && $0.userID == userID }
        let id = existing?.id ?? UUID()
        try Keychain.store(token, for: id)

        var rows = servers.map { row -> Server in
            var copy = row
            copy.isCurrent = false
            return copy
        }
        let entry = Server(id: id, address: address, accountName: accountName, isCurrent: true, userID: userID)
        if let index = rows.firstIndex(where: { $0.id == id }) {
            rows[index] = entry
        } else {
            rows.append(entry)
        }
        let changedServer = currentServerID != id
        if changedServer { resetLibraries() } else { libraryRequestID = nil }
        servers = rows
        currentServerID = id
        Self.saveServers(rows, defaults)

        self.address = address
        self.accountName = accountName
        self.token = token
        endedReason = nil
        if changedServer { Task { await loadLibraries() } }
    }

    /// Switch to another instance already signed in to.
    ///
    /// The library goes with it: a library id belongs to one instance, and
    /// carrying it across would ask a different server about a shelf it has
    /// never heard of.
    func use(_ server: Server) {
        guard let token = try? Keychain.read(for: server.id),
              !token.isEmpty else {
            // A row whose token has gone is worse than no row: it looks signed
            // in and fails on the first request. Dropped, and the person is left
            // where they were.
            forget(server)
            return
        }
        servers = servers.map { row in
            var copy = row
            copy.isCurrent = row.id == server.id
            return copy
        }
        currentServerID = server.id
        Self.saveServers(servers, defaults)

        address = server.address
        accountName = server.accountName
        self.token = token
        resetLibraries()
        endedReason = nil

        // Fetched here rather than left to whichever screen notices.
        //
        // The browser loads libraries once, on its first appearance, and after a
        // switch it has already appeared - so nothing asked the new instance for
        // its shelves. The library picker vanished and the add button with it,
        // because both follow a list that had been emptied and never refilled.
        Task { await loadLibraries() }
    }

    /// Remove an instance, and its token with it.
    func refreshLoanReminders() async {
        guard let account = catalogAccount, let client else { return }
        await LoanReminders.shared.refresh(account: account, client: client) { self.catalogAccount == account }
    }

    func forget(_ server: Server) {
        CatalogScope.clearCache(for: server.catalogAccount)
        LoanReminders.shared.cancel(account: server.catalogAccount)
        try? Keychain.delete(for: server.id)
        var rows = servers.filter { $0.id != server.id }
        servers = rows

        if currentServerID == server.id {
            // Onto whatever is left, or nowhere - which is the sign-in screen,
            // and the right place to be with no instance in front.
            if !rows.isEmpty {
                rows[0].isCurrent = true
                servers = rows
                Self.saveServers(rows, defaults)
                use(rows[0])
                return
            }
            currentServerID = nil
            address = nil
            accountName = nil
            token = nil
            resetLibraries()
        }
        Self.saveServers(servers, defaults)
    }

    /// End the session because the engine rejected the credential.
    ///
    /// One place, called from wherever a request failed, rather than each screen
    /// deciding: a view that forgets leaves somebody tapping against a token the
    /// server will never accept, with an error it cannot act on.
    ///
    /// The engine's own sentence is kept - "revoked", "expired" and "that
    /// account is closed" are three different things to do next, and only the
    /// server knows which happened.
    func signedOutByServer(_ reason: String) {
        guard token != nil else { return }   // already out; nothing to say twice
        signOut()
        endedReason = reason
    }

    /// Why the last session ended, shown once on the sign-in screen.
    @Published var endedReason: String?

    /// Sign out of the instance in front.
    ///
    /// Which is now the same thing as forgetting it: a server in the list with
    /// no token is a row that looks signed in and fails on the first request.
    /// Signing out of one of three leaves the other two, and lands on whichever
    /// is left rather than on the sign-in screen.
    func signOut() {
        guard let current = servers.first(where: { $0.id == currentServerID }) else {
            // Nothing in the list - the single-session state, or already out.
            CatalogScope.clearCache(for: Self.legacyID)
            try? Keychain.delete(for: Self.legacyID)
            defaults.removeObject(forKey: Self.addressKey)
            defaults.removeObject(forKey: Self.accountKey)
            address = nil
            accountName = nil
            token = nil
            resetLibraries()
            return
        }
        forget(current)
    }
}
