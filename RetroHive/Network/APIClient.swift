import Foundation

/// Talking to a RetroHive instance.
///
/// Four calls: sign in, list libraries, list entries, read one. Everything the
/// previous version could do - syncing, writing, uploading, admin - went with
/// the screens that used it.
///
/// The base URL is whatever somebody typed, with `/api/v1` appended here rather
/// than asked for. People type the address of their instance, not the address of
/// its API, and expecting the second is a support question every time.
struct APIClient {
    let baseURL: URL
    let token: String?

    enum Failure: LocalizedError {
        case badURL
        case http(Int, String?)
        case decoding(String)
        case transport(String)
        /// The credential this device holds has been rejected: revoked from App
        /// access, expired, or belonging to an account since closed.
        ///
        /// Its own case rather than a 401 the screens each interpret. A 401 also
        /// means "not signed in", and a client that cannot tell them apart
        /// either signs somebody out on a network blip or retries a dead token
        /// forever against a wall.
        case signedOut(String)

        var writeWasRejected: Bool {
            switch self {
            case .signedOut, .badURL: return true
            case let .http(code, _): return (400..<500).contains(code) && code != 408
            default: return false
            }
        }

        var allowsCachedRead: Bool {
            switch self {
            case .transport: return true
            case let .http(code, _): return (500...599).contains(code)
            default: return false
            }
        }

        var errorDescription: String? {
            switch self {
            case .badURL:
                return "That does not look like a web address."
            case let .http(code, message):
                // The server's own words when it gave some, because it knows
                // what went wrong and this does not.
                if let m = message, !m.isEmpty { return m }
                if code == 401 { return "Signed out. Sign in again." }
                return "The server answered \(code)."
            case let .decoding(what):
                return "The server sent something unexpected (\(what))."
            case let .transport(what):
                return what
            case let .signedOut(message):
                return message
            }
        }
    }

    /// Turn what somebody typed into the API root.
    ///
    /// Accepts "retrohive.example", "https://retrohive.example" and a trailing
    /// slash, and refuses only what cannot be a host at all. Defaults to https:
    /// an instance holding a password is not one to reach over http by accident.
    static func apiRoot(from typed: String) -> URL? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        // `http://` typed on purpose is refused here rather than at connect time.
        //
        // App Transport Security blocks it, and what somebody saw was a generic
        // "the server did not answer" - which for a self-hoster on a home
        // network is the least helpful sentence available: their instance *is*
        // answering, and nothing about the message says iOS refused to ask.
        //
        // Refused rather than quietly upgraded to https, because an instance
        // that only serves http would then fail at the next step with a
        // certificate error and no better explanation. `httpRefused` says the
        // one thing worth saying.
        if s.lowercased().hasPrefix("http://") {
            return nil
        }
        if !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/api/v1") { s.removeLast("/api/v1".count) }
        guard let url = URL(string: s + "/api/v1"), url.host != nil else { return nil }
        return url
    }

    // MARK: - Requests

    private func request(_ method: String, _ path: String,
                         query: [URLQueryItem] = [],
                         body: [String: Any]? = nil) throws -> URLRequest {
        guard var comps = URLComponents(url: baseURL.appendingPathComponent(path),
                                        resolvingAgainstBaseURL: false) else {
            throw Failure.badURL
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw Failure.badURL }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    /// For a call that answers 204, which has no body to decode.
    ///
    /// The same failure handling as `send`, factored so a DELETE cannot quietly
    /// skip the signed-out check that every other call makes.
    @discardableResult
    private func sendIgnoringBody(_ req: URLRequest) async throws -> Int {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw Failure.transport(error.localizedDescription)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            let body = try? JSONDecoder().decode(APIErrorBody.self, from: data)
            if code == 401, body?.error.code == "token_invalid" {
                throw Failure.signedOut(body?.error.message ?? "That session has ended.")
            }
            throw Failure.http(code, body?.error.message ?? nil)
        }
        return code
    }

    /// The bytes and the status, with the same failure handling as `send`.
    ///
    /// For the three metadata calls, which carry provider-shaped JSON that no
    /// struct can name. Shared rather than repeated, so a lookup cannot quietly
    /// skip the signed-out check every other call makes.
    private func sendRaw(_ req: URLRequest) async throws -> (Data, Int) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw Failure.transport(error.localizedDescription)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            let body = try? JSONDecoder().decode(APIErrorBody.self, from: data)
            if code == 401, body?.error.code == "token_invalid" {
                throw Failure.signedOut(body?.error.message ?? "That session has ended.")
            }
            throw Failure.http(code, body?.error.message ?? nil)
        }
        return (data, code)
    }

    private func send<T: Decodable>(_ req: URLRequest, as: T.Type) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch is CancellationError {
            // A cancelled request is not an unreachable server. Wrapping it in a
            // Failure would hand the screen above a message to display about a
            // request nobody is waiting for any more.
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            // URLSession's own word for the same thing, which arrives when the
            // task is cancelled rather than the Swift Task around it.
            throw CancellationError()
        } catch {
            throw Failure.transport(error.localizedDescription)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(code) else {
            // The engine's message when it sent one.
            let body = try? JSONDecoder().decode(APIErrorBody.self, from: data)
            // `token_invalid` is the engine saying this credential is dead, as
            // distinct from "you are not signed in" - which is the other 401 and
            // is what an unauthenticated call gets. Only the first ends the
            // session.
            if code == 401, body?.error.code == "token_invalid" {
                throw Failure.signedOut(body?.error.message ?? "That session has ended.")
            }
            throw Failure.http(code, body?.error.message ?? nil)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw Failure.decoding("\(error)")
        }
    }

    // MARK: - The four calls

    /// Username and password, in exchange for a token.
    ///
    /// `device_name` is what appears under App access on the web, so a lost
    /// phone can be revoked by name rather than by guessing which row it is.
    static func signIn(root: URL, username: String, password: String,
                       device: String) async throws -> LoginResponse {
        let client = APIClient(baseURL: root, token: nil)
        let req = try client.request("POST", "auth/login", body: [
            "username": username,
            "password": password,
            "device_name": device,
            // Read-write now that the app can edit.
            //
            // It was "read" while this was a browser, and the reasoning still
            // holds - a phone is easier to lose than a laptop - but a token that
            // cannot write is one this app would fail against on every save. The
            // server decides what the *account* may change: an editor edits, a
            // viewer does not, and scope only ever narrows that further.
            "scope": "write",
        ])
        let envelope: Envelope<LoginResponse> = try await client.send(req, as: Envelope<LoginResponse>.self)
        return envelope.data
    }

    func libraries() async throws -> [Library] {
        let req = try request("GET", "libraries")
        let envelope: Envelope<[Library]> = try await send(req, as: Envelope<[Library]>.self)
        return envelope.data
    }

    /// Change a library's own settings.
    ///
    /// Owner only, enforced by the engine. Fields left out are left alone, which
    /// is why `photo_approval` is sent only when it is being changed - a PATCH
    /// of the name must not switch review off on a shelf that asked for it.
    func updateLibrary(id: Int, fields: [String: Any]) async throws -> Library {
        // The body goes through request(), which sets the Content-Type with it -
        // building it here as well would be two places that have to agree.
        let req = try request("PATCH", "libraries/\(id)", body: fields)
        let envelope: Envelope<Library> = try await send(req, as: Envelope<Library>.self)
        return envelope.data
    }

    /// Hand a library to somebody else, over the current owner's head.
    ///
    /// The owner's own transfer asks and waits to be accepted; this does not,
    /// which is the point of it - an account that has left is exactly the case
    /// where nobody can accept anything.
    func forceLibraryOwner(id: Int, userID: Int) async throws {
        let req = try request("POST", "admin/libraries/\(id)/owner", body: ["user_id": userID])
        _ = try await sendRaw(req)
    }

    /// Remove a library entirely.
    ///
    /// The engine refuses while it still holds entries, and refuses a personal
    /// one outright - so this is offered without the client second-guessing
    /// either rule, and what comes back says which applied.
    func deleteLibrary(id: Int) async throws {
        let req = try request("DELETE", "admin/libraries/\(id)")
        let (data, code) = try await sendRaw(req)
        guard code == 200 || code == 204 else {
            throw Failure.http(code, String(data: data, encoding: .utf8))
        }
    }

    /// Every account on the instance, for an administrator.
    ///
    /// The engine refuses this to anybody else, so the screen does not have to.
    func adminUsers() async throws -> [AdminUser] {
        let req = try request("GET", "admin/users")
        let envelope: Envelope<[AdminUser]> = try await send(req, as: Envelope<[AdminUser]>.self)
        return envelope.data
    }

    /// Change an account: role, whether it is active, or its password.
    ///
    /// One call for all of them because the engine takes one PATCH and applies
    /// only what it was sent - a screen that split them into three would be
    /// three round trips to say one thing.
    ///
    /// The refusals that matter are the engine's: it will not let somebody
    /// change their own role or close their own account, which are exactly the
    /// mistakes an administrator makes at two in the morning.
    func updateUser(id: Int, fields: [String: Any]) async throws -> AdminUser {
        let req = try request("PATCH", "admin/users/\(id)", body: fields)
        let envelope: Envelope<AdminUser> = try await send(req, as: Envelope<AdminUser>.self)
        return envelope.data
    }

    /// Make an account.
    ///
    /// A password is required here and nowhere else: an account made by an
    /// administrator has nobody to set one, and one made without is an account
    /// that cannot be signed in to.
    func createUser(fields: [String: Any]) async throws -> AdminUser {
        let req = try request("POST", "admin/users", body: fields)
        let envelope: Envelope<AdminUser> = try await send(req, as: Envelope<AdminUser>.self)
        return envelope.data
    }

    /// A page of the instance log.
    ///
    /// The whole envelope rather than just the rows: the meta carries which
    /// channels exist and how many lines each holds, which is what lets the
    /// screen offer a filter without asking twice.
    func logs(channel: String? = nil, severity: Int? = nil,
              search: String? = nil, limit: Int = 100) async throws -> LogPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let channel, channel != "all" { query.append(URLQueryItem(name: "channel", value: channel)) }
        if let severity { query.append(URLQueryItem(name: "severity", value: String(severity))) }
        if let search, !search.isEmpty { query.append(URLQueryItem(name: "q", value: search)) }
        let req = try request("GET", "admin/logs", query: query)
        return try await send(req, as: LogPage.self)
    }

    /// What the instance is doing - memory, disk, database, requests.
    func instanceStatus() async throws -> InstanceStatus {
        let req = try request("GET", "admin/system-status")
        let envelope: Envelope<InstanceStatus> = try await send(req, as: Envelope<InstanceStatus>.self)
        return envelope.data
    }

    /// Every library on the instance, for an administrator.
    ///
    /// Not `libraries()` with a flag: that one answers "which shelves are mine",
    /// this one answers "what exists here", and they are different questions
    /// with different answers for the same person. The engine refuses this to
    /// anybody who is not an administrator, so the screen does not have to.
    func adminLibraries() async throws -> [AdminLibrary] {
        let req = try request("GET", "admin/libraries")
        let envelope: Envelope<[AdminLibrary]> = try await send(req, as: Envelope<[AdminLibrary]>.self)
        return envelope.data
    }

    /// Switch one off, or back on.
    ///
    /// A library that is off keeps everything in it and stops appearing - which
    /// is what somebody reaches for instead of deleting, and why this is offered
    /// where deleting is not.
    func setLibraryActive(id: Int, active: Bool) async throws {
        let req = try request("POST", "admin/libraries/\(id)/" + (active ? "enable" : "disable"))
        _ = try await sendRaw(req)
    }

    /// One page of entries in one section of one library.
    /// One page of entries.
    ///
    /// `domain` is optional, and null means every section. The engine has always
    /// treated an absent domain that way; this client sent one on every request,
    /// so a search could only ever find what was already in front of somebody -
    /// and "do I own any Llamasoft" is not a question about the Software tab.
    /// `status` narrows to one state - `wishlist` for what somebody is looking
    /// for. Null is the engine's own default, which is `owned` and `ordered`:
    /// what is on the shelf or paid for, and deliberately not what is wanted.
    func items(domain: Domain?, libraryID: Int?, search: String, page: Int,
               status: Status? = nil, sort: SortOrder = .title,
               platform: String? = nil, missingParts: Bool = false,
               locationID: Int? = nil, allStatuses: Bool = false,
               condition: Condition? = nil, unboxed: Bool = false)
        async throws -> (items: [Item], pages: Int) {
        var query = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "per_page", value: "40"),
        ]
        if allStatuses { query.append(URLQueryItem(name: "status", value: "all")) }
        if let locationID { query.append(URLQueryItem(name: "location", value: String(locationID))) }
        if let condition { query.append(URLQueryItem(name: "condition", value: condition.rawValue)) }
        if unboxed { query.append(URLQueryItem(name: "has_box", value: "0")) }
        if missingParts { query.append(URLQueryItem(name: "missing_parts", value: "1")) }
        if let status, !allStatuses { query.append(URLQueryItem(name: "status", value: status.rawValue)) }
        // Sent even for title, which is the engine's default anyway: a request
        // that says what it wants is one somebody reading a log can understand
        // without knowing what the server assumes.
        query.append(URLQueryItem(name: "sort", value: sort.rawValue))
        // By slug, which is what the engine's filter matches on - it compares
        // against `platform_slug` rather than an id, so sending the id would
        // silently match nothing.
        if let platform { query.append(URLQueryItem(name: "platform", value: platform)) }
        if let domain { query.append(URLQueryItem(name: "domain", value: domain.rawValue)) }
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: String(libraryID))) }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { query.append(URLQueryItem(name: "q", value: q)) }

        let req = try request("GET", "items", query: query)
        let envelope: Envelope<[Item]> = try await send(req, as: Envelope<[Item]>.self)
        return (envelope.data, envelope.meta?.pages ?? 1)
    }

    func locations(libraryID: Int?) async throws -> [Location] {
        var query: [URLQueryItem] = []
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: String(libraryID))) }
        let req = try request("GET", "locations", query: query)
        let envelope: Envelope<[Location]> = try await send(req, as: Envelope<[Location]>.self)
        return envelope.data
    }

    /// A new place to put things: a room, a shelf, a box.
    ///
    /// `parentID` is optional and means it, unlike a category: the engine allows
    /// a top-level location, because a room is a thing in its own right, while a
    /// top-level *category* would be a machine and belongs to /platforms. So this
    /// can make "Loft" with nothing above it, or "Blue crate" inside it.
    ///
    /// `libraryID` is required by the engine - a place belongs to one library's
    /// arrangement, and it refuses when the account cannot add to that library.
    func createLocation(name: String, libraryID: Int, parentID: Int?) async throws -> Location {
        var body: [String: Any] = ["name": name, "library_id": libraryID]
        if let parentID { body["parent_id"] = parentID }
        let req = try request("POST", "locations", body: body)
        let envelope: Envelope<Location> = try await send(req, as: Envelope<Location>.self)
        return envelope.data
    }

    /// The machines and formats this section has, in one library.
    ///
    /// `nonEmpty` for a filter bar, off for a form.
    ///
    /// The engine counts per domain but returns every platform in the library -
    /// so the Video tab was offered the Amiga with a count of zero, and picking
    /// it gave an empty page. A picker for *filing* an entry needs the empty
    /// ones most of all, which is why this is a flag rather than the default.
    ///
    /// Which is exactly why the section filter below is not the count: with
    /// `nonEmpty` off, nothing narrowed the list at all and "Add a movie"
    /// offered the C64. `platforms.domains` is what says which sections a
    /// machine takes part in, the engine has always sent it, and this is the
    /// same rule the web client applies - deliberately, because a platform
    /// offered in one client and hidden in the other is a difference somebody
    /// has to work out for themselves.
    ///
    /// Here rather than in each screen, so the browser and the add form cannot
    /// come to disagree about which machines belong to a section.
    func platforms(domain: Domain, libraryID: Int?, nonEmpty: Bool = false)
        async throws -> [Platform] {
        var query = [URLQueryItem(name: "domain", value: domain.rawValue)]
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: String(libraryID))) }
        if nonEmpty { query.append(URLQueryItem(name: "non_empty", value: "1")) }
        let req = try request("GET", "platforms", query: query)
        let envelope: Envelope<[Platform]> = try await send(req, as: Envelope<[Platform]>.self)
        return envelope.data.filter { $0.belongs(to: domain) }
    }

    /// The branches an entry can be filed under, in one section of one library.
    ///
    /// Asked with `role` as well as `domain`, so a form about a game is not
    /// offered "Computers" - the engine narrows it, rather than this app
    /// fetching the whole tree and filtering what it does not understand.
    func categories(domain: Domain, libraryID: Int?) async throws -> [Category] {
        var query = [URLQueryItem(name: "domain", value: domain.rawValue)]
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: String(libraryID))) }
        let req = try request("GET", "categories", query: query)
        let envelope: Envelope<[Category]> = try await send(req, as: Envelope<[Category]>.self)
        // Leaves only.
        //
        // The endpoint returns the whole tree for the section, headings
        // included - "PC › Software › Games" is a place to look and not a place
        // to file, and an entry put on one is somewhere nobody browses to. A
        // branch is a heading exactly when something else names it as parent,
        // which is the one thing this can work out without a second request.
        let parents = Set(envelope.data.compactMap(\.parentId))
        return envelope.data.filter { !parents.contains($0.id) }
    }

    /// Every category for a section, headings included.
    ///
    /// `categories(domain:libraryID:)` above drops the headings, which is right
    /// for a picker somebody files an entry into. Making a new category needs
    /// the opposite: a heading is the only thing that can be a parent, because
    /// the engine refuses a top-level one - "a top-level branch is a machine,
    /// create it through /platforms".
    func categoryBranches(domain: Domain, libraryID: Int?) async throws -> [Category] {
        var query = [URLQueryItem(name: "domain", value: domain.rawValue)]
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: String(libraryID))) }
        let req = try request("GET", "categories", query: query)
        let envelope: Envelope<[Category]> = try await send(req, as: Envelope<[Category]>.self)
        let parents = Set(envelope.data.compactMap(\.parentId))
        return envelope.data.filter { parents.contains($0.id) }
    }

    /// A new category, under a heading that already exists.
    ///
    /// Returns the made category, so the screen that asked can select it without
    /// refetching the tree.
    func createCategory(name: String, parentID: Int) async throws -> Category {
        let req = try request("POST", "categories",
                              body: ["name": name, "parent_id": parentID])
        let envelope: Envelope<Category> = try await send(req, as: Envelope<Category>.self)
        return envelope.data
    }

    /// Accept or decline an invitation to a library.
    ///
    /// `accept` or `decline` - the engine takes nothing else and says "not a real
    /// answer" to anything it does not recognise, so the argument is a Bool here
    /// rather than a string somebody can misspell.
    func answerInvitation(libraryID: Int, accept: Bool) async throws {
        let req = try request("POST", "libraries/\(libraryID)/invite/" + (accept ? "accept" : "decline"))
        _ = try await sendRaw(req)
    }

    /// Every price recorded against an entry, newest first.
    func observations(itemID: Int) async throws -> [PriceObservation] {
        let req = try request("GET", "items/\(itemID)/observations")
        let envelope: Envelope<[PriceObservation]> = try await send(req, as: Envelope<[PriceObservation]>.self)
        return envelope.data
    }

    /// Record a price somebody has just seen.
    ///
    /// Only `amount` is required. The engine fills the rest sensibly - today for
    /// the day, the instance's own currency, and the band the entry's
    /// completeness implies - so a sheet that asks for four things when somebody
    /// wants to type one number is a sheet nobody uses at a fair.
    func addObservation(itemID: Int, amount: Double, currency: String? = nil,
                        band: String? = nil, observedOn: String? = nil) async throws {
        var body: [String: Any] = ["amount": amount]
        if let currency, !currency.isEmpty { body["currency"] = currency }
        if let band, !band.isEmpty { body["band"] = band }
        if let observedOn, !observedOn.isEmpty { body["observed_on"] = observedOn }
        let req = try request("POST", "items/\(itemID)/observations", body: body)
        _ = try await sendRaw(req)
    }

    /// Remove one, whether it was typed or fetched.
    func removeObservation(_ id: Int) async throws {
        let req = try request("DELETE", "observations/\(id)")
        _ = try await sendRaw(req)
    }

    /// Who is on a library, owner first.
    func libraryMembers(libraryID: Int) async throws -> [LibraryMember] {
        let req = try request("GET", "libraries/\(libraryID)/members")
        let envelope: Envelope<[LibraryMember]> = try await send(req, as: Envelope<[LibraryMember]>.self)
        return envelope.data
    }

    /// Everybody who could be invited.
    ///
    /// The whole directory, not a search: an instance has a handful of accounts,
    /// and a picker that has to be typed into before it shows anybody is worse
    /// than a list on a phone.
    func directory() async throws -> [DirectoryPerson] {
        let req = try request("GET", "directory")
        let envelope: Envelope<[DirectoryPerson]> = try await send(req, as: Envelope<[DirectoryPerson]>.self)
        return envelope.data
    }

    /// Invite somebody, at a level this library hands out.
    ///
    /// They arrive as `pending` and it is theirs to accept - which is why this
    /// is an invitation rather than a grant.
    func inviteToLibrary(libraryID: Int, userID: Int, access: String) async throws {
        let req = try request("POST", "libraries/\(libraryID)/members",
                              body: ["user_id": userID, "access": access])
        _ = try await sendRaw(req)
    }

    /// Change what somebody may do, once they have accepted.
    ///
    /// The engine refuses this for an invitation nobody has answered - "that
    /// person has not accepted yet, so there is nothing to change" - so a screen
    /// should not offer it before then.
    func setLibraryAccess(libraryID: Int, userID: Int, access: String) async throws {
        let req = try request("PATCH", "libraries/\(libraryID)/members/\(userID)",
                              body: ["access": access])
        _ = try await sendRaw(req)
    }

    /// Take somebody off, or withdraw an invitation they have not answered.
    func removeFromLibrary(libraryID: Int, userID: Int) async throws {
        let req = try request("DELETE", "libraries/\(libraryID)/members/\(userID)")
        _ = try await sendRaw(req)
    }

    /// The sign-ins on this account, newest first.
    func tokens() async throws -> [AppToken] {
        let req = try request("GET", "tokens")
        let envelope: Envelope<[AppToken]> = try await send(req, as: Envelope<[AppToken]>.self)
        return envelope.data
    }

    /// End one, from any device.
    func revokeToken(id: Int) async throws {
        let req = try request("DELETE", "tokens/\(id)")
        _ = try await sendIgnoringBody(req)
    }

    /// The libraries this account belongs to, and what is waiting on an answer.
    ///
    /// Four lists come back - joined, invited, offered ownership, and open to
    /// join. A phone reads the first two: what somebody has, and what is waiting
    /// on them.
    ///
    /// Answering used to be called "a desk job" here, and the screen said so -
    /// but the decision is one tap, the invitation is already on the screen, and
    /// the alternative was telling somebody to go and find a computer to press
    /// yes on something they were already looking at. Declining is the one with
    /// consequences worth a confirmation, and it gets one.
    func libraryAccess() async throws -> LibraryAccess {
        let req = try request("GET", "profile/libraries")
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        // An invitation nests the library under `library` and carries who sent
        // it; a joined one is the library itself with `access` alongside. Read
        // separately rather than through one shape, because pretending they are
        // the same would mean inventing a key on one of them.
        func membership(_ row: [String: Any], nested: Bool) -> LibraryMembership {
            let lib = nested ? (row["library"] as? [String: Any] ?? [:]) : row
            return LibraryMembership(
                id: Self.int(lib["id"]) ?? 0,
                name: lib["name"] as? String ?? "—",
                slug: lib["slug"] as? String,
                access: row["access"] as? String ?? lib["access"] as? String,
                accessLabel: row["access_label"] as? String ?? lib["access_label"] as? String,
                itemCount: Self.int(lib["item_count"]),
                memberCount: Self.int(lib["member_count"]),
                invitedBy: row["invited_by"] as? String ?? row["offered_by"] as? String
            )
        }

        return LibraryAccess(
            mine: (d["mine"] as? [[String: Any]] ?? []).map { membership($0, nested: false) },
            // Invitations and offers of ownership are different objects and the
            // same question to somebody looking at a list: is something waiting
            // on me. Shown together, with what each one offers.
            invitations: (d["invites"] as? [[String: Any]] ?? []).map { membership($0, nested: true) }
                + (d["owner_offers"] as? [[String: Any]] ?? []).map { membership($0, nested: true) },
            joinable: (d["joinable"] as? [[String: Any]] ?? []).map { membership($0, nested: false) },
            waiting: Self.int((root["meta"] as? [String: Any])?["waiting"]) ?? 0
        )
    }

    /// What has happened, newest first.
    func notices(unreadOnly: Bool = false) async throws -> (notices: [Notice], unread: Int) {
        var query = [URLQueryItem(name: "limit", value: "100")]
        if unreadOnly { query.append(URLQueryItem(name: "unread", value: "1")) }
        let req = try request("GET", "notifications", query: query)
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        let meta = root["meta"] as? [String: Any]
        return (rows.compactMap(Notice.init), Self.int(meta?["unread"]) ?? 0)
    }

    /// Mark some read, or all of them.
    ///
    /// `all` rather than a list of every id: the engine takes the word and does
    /// it in one statement, and sending a hundred ids to say "all of them" is a
    /// request that grows with somebody's history.
    func markNoticesRead(_ ids: [Int]? = nil) async throws {
        let body: [String: Any] = ["ids": ids ?? "all"]
        let req = try request("POST", "notifications/read", body: body)
        _ = try await sendRaw(req)
    }

    /// Change a name, an email, or a password.
    ///
    /// Only what was given. The engine reads each key separately and a password
    /// needs the current one beside it, so sending an untouched field back would
    /// be asking it to re-save what it already has.
    func updateProfile(displayName: String? = nil, email: String? = nil,
                       password: String? = nil, currentPassword: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let displayName { body["display_name"] = displayName }
        if let email { body["email"] = email }
        if let password {
            body["password"] = password
            body["current_password"] = currentPassword ?? ""
        }
        let req = try request("PATCH", "profile", body: body)
        _ = try await sendRaw(req)
    }

    /// A new profile picture.
    ///
    /// Built by hand rather than through `request`, which sends JSON - the
    /// engine reads this from `$_FILES` under the field name `avatar`, the same
    /// shape the web form posts.
    func uploadAvatar(data: Data, filename: String) async throws {
        let boundary = "rh-" + UUID().uuidString
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"avatar\"; filename=\"\(filename)\"\r\n"
                        .data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        guard let url = URL(string: baseURL.absoluteString + "/profile/avatar") else {
            throw Failure.badURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        // As with a photograph: megabytes over whatever connection a phone has,
        // and the twenty seconds everything else gets loses the upload.
        req.timeoutInterval = 120
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.httpBody = body
        _ = try await sendRaw(req)
    }

    /// Back to initials.
    func deleteAvatar() async throws {
        let req = try request("DELETE", "profile/avatar")
        _ = try await sendIgnoringBody(req)
    }

    /// How somebody wants to be told things.
    ///
    /// `mail_enabled` comes back beside the list: mail that is not configured
    /// cannot be sent, so a client can grey that column rather than offer a
    /// switch that does nothing.
    func notificationPrefs() async throws -> (prefs: [NotificationPref], mailEnabled: Bool) {
        let req = try request("GET", "profile/notifications")
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        let meta = root["meta"] as? [String: Any]
        return (rows.map {
            NotificationPref(
                kind: $0["kind"] as? String ?? "",
                label: $0["label"] as? String ?? "",
                description: $0["description"] as? String,
                inApp: $0["in_app"] as? Bool ?? false,
                byMail: $0["by_mail"] as? Bool ?? false,
                explicit: $0["explicit"] as? Bool ?? false
            )
        }, meta?["mail_enabled"] as? Bool ?? false)
    }

    /// Change the kinds somebody touched.
    ///
    /// Only those. The engine reads the current set and lays what arrives over
    /// it, so a partial send is a change to those kinds rather than everything
    /// else being switched off - which is what a checkbox form posting nothing
    /// would have meant.
    func updateNotificationPrefs(_ changed: [String: [String: Bool]]) async throws {
        let req = try request("PATCH", "profile/notifications", body: ["prefs": changed])
        _ = try await sendRaw(req)
    }

    /// A number that may arrive as a number or as a string.
    ///
    /// `SUM()` and `COUNT()` come back from the driver as strings often enough
    /// that reading only one shape gives zeros on some instances and not others -
    /// which looks like an empty shelf rather than a decoding bug.
    private static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let d = any as? Double { return Int(d) }
        if let s = any as? String { return Int(s) }
        return nil
    }

    /// Every instance setting, grouped as the engine groups them.
    ///
    /// Parsed by hand: a value is whatever the setting is - true, 30, a string -
    /// and `Codable` would need a type per kind, which is the schema this app is
    /// deliberately not carrying.
    func settings() async throws -> [SettingsSection] {
        let req = try request("GET", "admin/settings")
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        return rows.map { section in
            SettingsSection(
                key: section["key"] as? String ?? "",
                label: section["label"] as? String ?? "",
                help: section["help"] as? String,
                fields: (section["fields"] as? [[String: Any]] ?? []).map(Self.setting)
            )
        }
    }

    private static func setting(_ f: [String: Any]) -> Setting {
        let kind = f["kind"] as? String ?? "text"
        let raw  = f["value"]
        // A value read for the shape the row needs. A bool arrives as a bool and
        // an int as a number, so both are turned into what the control expects
        // rather than the control asking what it was given.
        var text = ""
        if let s = raw as? String { text = s }
        else if let i = raw as? Int { text = String(i) }
        else if let d = raw as? Double { text = String(Int(d)) }
        return Setting(
            name: f["name"] as? String ?? "",
            kind: kind,
            label: f["label"] as? String ?? "",
            help: f["help"] as? String,
            options: (f["options"] as? [[String: Any]] ?? []).map {
                SettingOption(value: $0["value"] as? String ?? "",
                              label: $0["label"] as? String ?? "")
            },
            isSet: f["is_set"] as? Bool,
            boolValue: (raw as? Bool) ?? false,
            textValue: text
        )
    }

    /// Change what somebody edited.
    ///
    /// Only what changed. The engine validates every name it is sent and answers
    /// 422 with the field named, so sending the whole schema back would turn one
    /// bad value into a refusal to save anything.
    func updateSettings(_ changed: [String: Any]) async throws {
        let req = try request("PATCH", "admin/settings", body: ["settings": changed])
        _ = try await sendRaw(req)
    }

    /// Who is signed in.
    func profile() async throws -> Profile {
        let req = try request("GET", "profile")
        let envelope: Envelope<Profile> = try await send(req, as: Envelope<Profile>.self)
        return envelope.data
    }

    /// Ask the instance's metadata sources about an entry.
    ///
    /// `item_id` rather than a bare title: the engine derives the platform, the
    /// domain and the default query from the entry itself, which is the same
    /// derivation the web client's lookup page does. Passing them separately
    /// would be this app repeating a decision the server already makes.
    ///
    /// Parsed by hand rather than decoded. A candidate carries whatever its
    /// source decorates it with, and `Codable` would need every key named -
    /// which is exactly what must not happen, since the engine wants the
    /// candidate back untouched.
    /// - Parameter kind: `details` for what a release is, `prices` for what a
    ///   copy is worth, or nil for both.
    ///
    ///   The two are asked separately because their answers do not mix: one
    ///   offers fields to copy onto the entry, the other offers numbers that are
    ///   not fields at all.
    /// - Returns: also why any source that ran found nothing, keyed on its name.
    ///
    ///   "Nothing found" is the same sentence whether a source was never asked,
    ///   asked and refused, or asked three addresses that do not exist - and
    ///   only the last means the title is not in that catalogue under that name.
    func metadataSearch(itemID: Int, kind: String? = nil) async throws
        -> (results: [MetadataCandidate], consulted: Int?, notes: [String: String]) {
        var query = [URLQueryItem(name: "item_id", value: String(itemID))]
        if let kind { query.append(URLQueryItem(name: "kind", value: kind)) }
        let req = try request("GET", "metadata/search", query: query)
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        let rows = root["data"] as? [[String: Any]] ?? []
        let meta = root["meta"] as? [String: Any]
        // An object always, so this decodes whether or not any source spoke.
        let notes = (meta?["notes"] as? [String: Any] ?? [:])
            .compactMapValues { $0 as? String }
        return (rows.enumerated().map { MetadataCandidate(raw: $0.element, id: $0.offset) },
                meta?["consulted"] as? Int,
                notes)
    }

    /// What one candidate would change: its fields, and the pictures it offers.
    func metadataPreview(itemID: Int, candidate: MetadataCandidate)
        async throws -> (fields: [MetadataField], images: [MetadataImage]) {
        let body: [String: Any] = ["item_id": itemID, "candidate": candidate.raw]
        let req = try request("POST", "metadata/preview", body: body)
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any] else {
            throw Failure.http(code, "That answer could not be read.")
        }

        // Each row on its own, so a value that is a number does not take the
        // rest of the list with it.
        let fields = (payload["fields"] as? [[String: Any]] ?? []).compactMap(MetadataField.init)

        // By position, because that is what `artwork` selects on - the engine
        // walks the candidate's own images by index rather than by anything in
        // them, so the index here has to be the one it will use.
        let images = (payload["images"] as? [[String: Any]] ?? []).enumerated().map { i, img in
            MetadataImage(
                index: i,
                url: img["url"] as? String ?? "",
                kind: img["kind"] as? String,
                alreadyHere: img["already_here"] as? Bool ?? false
            )
        }
        return (fields, images)
    }

    /// Take the fields and pictures somebody chose.
    /// - Parameter kinds: what each chosen picture is, by its index.
    ///
    ///   The engine reads a picture's kind from the candidate it is sent, not
    ///   from a parameter - so choosing one means writing it into the copy going
    ///   back. That is the one edit made to a candidate the engine asked for
    ///   verbatim, and it is made to the field the engine itself would have
    ///   read.
    func metadataApply(itemID: Int, candidate: MetadataCandidate,
                       fields: [String], artwork: [Int],
                       kinds: [Int: String] = [:],
                       // One flag rather than a list: the six prices mean
                       // something together, and half a market is not half a
                       // fact.
                       prices: Bool = false) async throws {
        var raw = candidate.raw
        if !kinds.isEmpty, var images = raw["images"] as? [[String: Any]] {
            for (index, kind) in kinds where images.indices.contains(index) {
                images[index]["kind"] = kind
            }
            raw["images"] = images
        }
        var body: [String: Any] = [
            "item_id": itemID,
            "candidate": raw,
            "apply": fields,
        ]
        // Sent as strings, which is what the engine compares against - it maps
        // the list with `strval` and matches on the index as text.
        if !artwork.isEmpty { body["artwork"] = artwork.map(String.init) }
        if prices { body["prices"] = true }
        let req = try request("POST", "metadata/apply", body: body)
        _ = try await sendRaw(req)
    }

    /// Remove an entry.
    ///
    /// The engine soft-deletes and records a tombstone, so this is recoverable
    /// by somebody with database access and by nobody using the applications -
    /// which is what the web client means by "cannot be undone from here", and
    /// what this says too.
    func deleteItem(id: Int) async throws {
        let req = try request("DELETE", "items/\(id)")
        _ = try await sendIgnoringBody(req)
    }

    /// What an entry contains, and what contains it.
    func links(itemID: Int) async throws -> ItemLinks {
        let req = try request("GET", "items/\(itemID)/links")
        let envelope: Envelope<ItemLinks> = try await send(req, as: Envelope<ItemLinks>.self)
        return envelope.data
    }

    /// The photographs on an entry.
    func images(itemID: Int) async throws -> [ItemImage] {
        let req = try request("GET", "items/\(itemID)/images")
        let envelope: Envelope<[ItemImage]> = try await send(req, as: Envelope<[ItemImage]>.self)
        return envelope.data
    }

    /// What this entry has been worth, per band, oldest first.
    ///
    /// A single price answers "what is it worth"; this answers "which way is it
    /// going", which is the question somebody deciding whether to sell asks.
    ///
    /// Keyed on the band, and the meta names the one matching this copy - so a
    /// client can lead with it rather than making somebody find their own
    /// condition in a list of six.
    func priceHistory(itemID: Int) async throws -> (bands: [String: [PricePoint]], band: String?) {
        let req = try request("GET", "items/\(itemID)/prices")
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        var out: [String: [PricePoint]] = [:]
        for (band, rows) in (root["data"] as? [String: Any] ?? [:]) {
            guard let list = rows as? [[String: Any]] else { continue }
            out[band] = list.compactMap { row in
                guard let on = row["observed_on"] as? String else { return nil }
                // A JSON number may decode as either, and `Double(Int)` is not
                // optional - so a second `??` after it would not compile.
                let amount = (row["amount"] as? Double)
                    ?? Double(row["amount"] as? Int ?? 0)
                return PricePoint(amount: amount, observedOn: on)
            }
        }
        let meta = root["meta"] as? [String: Any]
        return (out, meta?["band"] as? String)
    }

    /// What money a price can be recorded in.
    ///
    /// The engine's list, so it matches what the instance can convert - a client
    /// keeping its own would be a second place to add a currency to.
    ///
    /// Ordered as the engine sends it: the common ones first, rather than
    /// alphabetically, which would put a currency nobody here uses at the top.
    func currencies() async throws -> [(code: String, label: String)] {
        let req = try request("GET", "currencies")
        let (data, code) = try await sendRaw(req)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let map = root["data"] as? [String: Any] else {
            throw Failure.http(code, "That answer could not be read.")
        }
        return map.compactMap { key, value in
            guard let label = value as? String else { return nil }
            return (code: key, label: label)
        }.sorted { $0.code < $1.code }
    }

    /// What could be fitted to this entry.
    ///
    /// The engine has already applied the fitting rules - a candidate is one
    /// that would actually be accepted, so a client offering the list does not
    /// have to know what a Zorro slot is.
    func linkCandidates(itemID: Int) async throws -> [Item] {
        let req = try request("GET", "items/\(itemID)/links/candidates")
        let envelope: Envelope<[Item]> = try await send(req, as: Envelope<[Item]>.self)
        return envelope.data
    }

    /// Fit one entry into another.
    func addLink(itemID: Int, otherID: Int, relation: String = "installed_in") async throws {
        let req = try request("POST", "items/\(itemID)/links",
                              body: ["other_id": otherID, "relation": relation])
        _ = try await sendRaw(req)
    }

    /// Take one out again.
    func removeLink(itemID: Int, linkID: Int) async throws {
        let req = try request("DELETE", "items/\(itemID)/links/\(linkID)")
        _ = try await sendIgnoringBody(req)
    }

    /// Attach a photograph.
    ///
    /// Multipart, built by hand: URLSession has no form encoder, and the whole
    /// job is a boundary, two headers and the bytes. The field is named `file`,
    /// which is what the engine looks for first.
    ///
    /// The original bytes, deliberately - a phone photograph is several
    /// megabytes and this sends all of them. Resizing here would be this app
    /// deciding what a catalogue is allowed to keep, and the engine already
    /// makes its own display and thumbnail sizes.
    ///
    /// `kind` and `caption` ride along as form fields. The caption is why this
    /// cannot be the simpler POST: multipart is the only path the engine reads a
    /// filename from, and the base64 path would mean holding the whole image in
    /// a JSON string.
    func uploadImage(itemID: Int, data: Data, filename: String,
                     kind: ImageKind, caption: String, operationID: UUID? = nil) async throws -> [ItemImage] {
        let boundary = "rh-" + UUID().uuidString
        var body = Data()

        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        field("kind", kind.rawValue)
        // Personal, always. This app cannot photograph the publisher's artwork -
        // it photographs somebody's copy of it - and claiming otherwise
        // misrepresents the picture in the one direction that matters.
        field("provenance", "personal")
        if !caption.isEmpty { field("caption", caption) }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        guard let url = URL(string: baseURL.absoluteString + "/items/\(itemID)/images") else {
            throw Failure.badURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        // Longer than the twenty seconds everything else gets: this is megabytes
        // over whatever connection a phone has at a shelf, and a timeout here
        // loses the upload rather than a page of text.
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let operationID { req.setValue(operationID.uuidString, forHTTPHeaderField: "Idempotency-Key") }
        req.httpBody = body

        let envelope: Envelope<[ItemImage]> = try await send(req, as: Envelope<[ItemImage]>.self)
        return envelope.data
    }

    /// Change what a photograph is, what it says, or which one is the cover.
    func updateImage(id: Int, changes: [String: Any]) async throws -> ItemImage {
        let req = try request("PATCH", "images/\(id)", body: changes)
        let envelope: Envelope<ItemImage> = try await send(req, as: Envelope<ItemImage>.self)
        return envelope.data
    }

    func deleteImage(id: Int) async throws {
        let req = try request("DELETE", "images/\(id)")
        _ = try await sendIgnoringBody(req)
    }

    /// What is on the shelf with this barcode.
    ///
    /// Scoped by the server to what the account may read, so a code somebody
    /// else catalogued is simply not found rather than half-visible.
    func barcode(_ code: String) async throws -> BarcodeResult {
        // Percent-encoded, because this goes in the path rather than a query.
        // The engine's route only matches letters, digits, dot, dash and
        // underscore - so anything else is a 404 rather than a lookup, and an
        // unescaped space would build a URL that fails before it is sent.
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let escaped = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
            ?? trimmed
        let req = try request("GET", "barcode/\(escaped)")
        let envelope: Envelope<BarcodeResult> = try await send(req, as: Envelope<BarcodeResult>.self)
        return envelope.data
    }

    /// Make an entry.
    ///
    /// Title, library, platform and category are what the engine requires; the
    /// rest of the form is optional and left out when it was not filled in,
    /// rather than sent empty.
    func supportsIdempotentWrites() async throws -> Bool {
        struct Capabilities: Decodable {
            let idempotentCatalogWrites: Bool?
        }
        let response = try await send(request("GET", "meta"), as: Envelope<Capabilities>.self)
        return response.data.idempotentCatalogWrites == true
    }

    func createItem(_ fields: [String: Any], operationID: UUID? = nil) async throws -> Item {
        var req = try request("POST", "items", body: fields)
        if let operationID { req.setValue(operationID.uuidString, forHTTPHeaderField: "Idempotency-Key") }
        let envelope: Envelope<Item> = try await send(req, as: Envelope<Item>.self)
        return envelope.data
    }

    /// Change the few fields a phone offers.
    ///
    /// A PATCH with only what was touched. Sending the whole entry back would
    /// mean this app deciding the value of every field it does not show - and
    /// the first time the server grew one, a save from a phone would quietly
    /// clear it.
    ///
    /// `notes` sends an empty string rather than being omitted when cleared:
    /// omitted means "leave it alone", which is not what somebody who emptied
    /// the box meant.
    func updateItem(id: Int, changes: [String: Any]) async throws -> Item {
        let req = try request("PATCH", "items/\(id)", body: changes)
        let envelope: Envelope<Item> = try await send(req, as: Envelope<Item>.self)
        return envelope.data
    }

    func supportsLibraryActivityTools() async throws -> Bool {
        struct Capabilities: Decodable { let libraryActivityTools: Bool? }
        return try await send(request("GET", "meta"), as: Envelope<Capabilities>.self).data.libraryActivityTools == true
    }

    func updateReviewedLoan(_ loan: ItemLoan, dueOn: String?, returning: Bool) async throws {
        var body: [String: Any] = [
            "expected_lent_at": loan.lentAt,
            "expected_due_on": loan.dueOn as Any? ?? NSNull(),
        ]
        if returning { body["borrower"] = NSNull() }
        else { body["due_on"] = dueOn as Any? ?? NSNull() }
        let req = try request("PATCH", "items/\(loan.itemId)/loan", body: body)
        _ = try await send(req, as: Envelope<ItemLoan?>.self)
    }

    func libraryActivity(libraryID: Int, item: String = "", actor: String = "", kind: String = "",
                         batch: UUID? = nil, before: Int? = nil) async throws -> [ItemActivity] {
        var query = [("item", item), ("actor", actor), ("kind", kind)].compactMap { name, raw in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : URLQueryItem(name: name, value: value)
        }
        if let batch { query.append(URLQueryItem(name: "batch", value: batch.uuidString)) }
        if let before { query.append(URLQueryItem(name: "before_id", value: String(before))) }
        let req = try request("GET", "libraries/\(libraryID)/activity", query: query)
        return try await send(req, as: Envelope<[ItemActivity]>.self).data
    }

    func supportsShelfActivity() async throws -> Bool {
        struct Capabilities: Decodable { let shelfActivity: Bool? }
        return try await send(request("GET", "meta"), as: Envelope<Capabilities>.self).data.shelfActivity == true
    }

    func loan(itemID: Int) async throws -> ItemLoan? {
        let req = try request("GET", "items/\(itemID)/loan")
        return try await send(req, as: Envelope<ItemLoan?>.self).data
    }

    func loans(libraryID: Int) async throws -> [ItemLoan] {
        let req = try request("GET", "libraries/\(libraryID)/loans")
        return try await send(req, as: Envelope<[ItemLoan]>.self).data
    }

    func updateLoan(itemID: Int, borrower: String?, dueOn: String? = nil) async throws -> ItemLoan? {
        let body: [String: Any] = ["borrower": borrower as Any? ?? NSNull(), "due_on": dueOn as Any? ?? NSNull()]
        let req = try request("PATCH", "items/\(itemID)/loan", body: body)
        return try await send(req, as: Envelope<ItemLoan?>.self).data
    }

    func activity(itemID: Int, before: Int? = nil, batch: UUID? = nil) async throws -> [ItemActivity] {
        var query: [URLQueryItem] = []
        if let before { query.append(URLQueryItem(name: "before_id", value: String(before))) }
        if let batch { query.append(URLQueryItem(name: "batch", value: batch.uuidString)) }
        let req = try request("GET", "items/\(itemID)/activity", query: query)
        return try await send(req, as: Envelope<[ItemActivity]>.self).data
    }

    func undoActivity(itemID: Int, eventID: Int) async throws -> Item {
        let req = try request("POST", "items/\(itemID)/activity/\(eventID)/undo")
        return try await send(req, as: Envelope<Item>.self).data
    }

    func supportsSetCompleteness() async throws -> Bool {
        struct Capabilities: Decodable { let setCompleteness: Bool? }
        return try await send(request("GET", "meta"), as: Envelope<Capabilities>.self).data.setCompleteness == true
    }

    func setParts(itemID: Int) async throws -> [SetPart] {
        let req = try request("GET", "items/\(itemID)/set-parts")
        return try await send(req, as: Envelope<[SetPart]>.self).data
    }

    func updateSetParts(itemID: Int, parts: [SetPart]) async throws -> [SetPart] {
        let body = ["parts": parts.map { ["label": $0.label, "present": $0.present] as [String: Any] }]
        let req = try request("PATCH", "items/\(itemID)/set-parts", body: body)
        return try await send(req, as: Envelope<[SetPart]>.self).data
    }

    func item(id: Int) async throws -> Item {
        let req = try request("GET", "items/\(id)")
        let envelope: Envelope<Item> = try await send(req, as: Envelope<Item>.self)
        return envelope.data
    }
}
