import SwiftUI

/// Every account on the instance, for an administrator.
///
/// **Read-only, deliberately.** Making an account, changing a role and setting
/// per-library access each want a form and carry consequences somebody should be
/// sitting down for. A phone is a good place to find out *who has an account and
/// whether it is switched on* - the question you have when somebody says they
/// cannot get in - and a poor place to decide who may do what.
struct InstanceUsersView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var users: [AdminUser] = []
    @State private var loading = true
    @State private var problem: String?
    @State private var search = ""
    /// The account being changed, if one is. `sheet(item:)` rather than a flag,
    /// so the sheet is built for the account it was opened for.
    @State private var editing: AdminUser?
    @State private var adding = false
    /// Who this is, so the two things the engine refuses - changing your own
    /// role, closing your own account - are not offered here either.
    @State private var me: Int?

    /// Filtered here rather than by the engine: this list is short - an instance
    /// with a thousand accounts is not what this app is for - and a round trip
    /// per keystroke would be slower than the answer.
    private var shown: [AdminUser] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return users }
        return users.filter {
            $0.username.lowercased().contains(needle)
                || ($0.displayName ?? "").lowercased().contains(needle)
                || ($0.email ?? "").lowercased().contains(needle)
        }
    }

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).font(.subheadline).foregroundStyle(palette.bad) }
            }
            if loading && users.isEmpty {
                Section { Text("Reading…").foregroundStyle(palette.dim) }
            }

            ForEach(shown) { user in
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(user.shownName).font(.headline)
                            Spacer()
                            if user.isActive == false {
                                Text("Off").font(.caption).foregroundStyle(palette.bad)
                            } else if user.role == "admin" {
                                Text("Administrator").font(.caption).foregroundStyle(palette.accent)
                            }
                        }
                        // The account name, when it is not already the heading -
                        // repeating it under itself says nothing.
                        if user.shownName != user.username {
                            Text(user.username).font(.caption).foregroundStyle(palette.dim)
                        }
                        if let email = user.email, !email.isEmpty {
                            Text(email).font(.caption).foregroundStyle(palette.dim)
                        }
                        Text(lastSeen(user)).font(.caption).foregroundStyle(palette.dim)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = user }
                }
            }

            if !loading && shown.isEmpty && problem == nil {
                Section {
                    Text(search.isEmpty ? "No accounts on this instance."
                                        : "No account matches “\(search)”.")
                        .foregroundStyle(palette.dim)
                }
            }
        }
        .searchable(text: $search, prompt: "Find an account")
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Instance users")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) {
                Button { adding = true } label: { Image(systemName: "plus") }
            }
        }
        .task {
            await load()
            me = (try? await session.client?.profile())?.id
        }
        .sheet(item: $editing) { account in
            NavigationStack {
                AccountSheet(account: account, isSelf: account.id == me) { fields in
                    await save(account, fields)
                }
            }
            .themedSheet()
            .environmentObject(session)
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                AccountSheet(account: nil, isSelf: false) { fields in
                    await create(fields)
                }
            }
            .themedSheet()
            .environmentObject(session)
        }
    }

    private func save(_ account: AdminUser, _ fields: [String: Any]) async {
        guard let client = session.client else { return }
        do {
            _ = try await client.updateUser(id: account.id, fields: fields)
            editing = nil
            await load()
        } catch let error as APIClient.Failure {
            problem = error.errorDescription ?? "That did not save."
        } catch {
            problem = "That did not save."
        }
    }

    private func create(_ fields: [String: Any]) async {
        guard let client = session.client else { return }
        do {
            _ = try await client.createUser(fields: fields)
            adding = false
            await load()
        } catch let error as APIClient.Failure {
            problem = error.errorDescription ?? "That did not save."
        } catch {
            problem = "That did not save."
        }
    }

    /// "Signed in 2026-08-21", or that they never have - which is the useful
    /// fact about an account somebody set up and nobody used.
    private func lastSeen(_ user: AdminUser) -> String {
        let via = user.signsInVia.map { " · \($0)" } ?? ""
        guard let last = user.lastLoginAt, !last.isEmpty else {
            return "Never signed in" + via
        }
        return "Last signed in " + String(last.prefix(10)) + via
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        defer { loading = false }
        do {
            users = try await client.adminUsers()
            problem = nil
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
                return
            }
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "The server did not answer."
        }
    }
}

/// What the instance is doing: memory, disk, database, requests.
///
/// A subset of the web page, which also draws a request timeline, the slowest
/// routes and a breakdown by client. Those are tables to read across, and a
/// phone is the wrong shape for them - what carries is the handful of numbers
/// somebody checks when an instance feels slow or a disk is filling.
struct InstanceStatisticsView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var status: InstanceStatus?
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).font(.subheadline).foregroundStyle(palette.bad) }
            }
            if loading && status == nil {
                Section { Text("Reading…").foregroundStyle(palette.dim) }
            }

            if let status {
                Section("This instance") {
                    line("Version", status.appVersion ?? "—")
                    if let time = status.serverTime {
                        line("Server time", String(time.prefix(19)).replacingOccurrences(of: "T", with: " "))
                    }
                }

                if let db = status.database {
                    Section("Database") {
                        line("Entries", db.itemCount.map(String.init) ?? "—")
                        line("Size", db.sizeMb.map { String(format: "%.1f MB", $0) } ?? "—")
                        line("Tables", db.tables.map(String.init) ?? "—")
                    }
                }

                if let system = status.system {
                    Section("Disk") {
                        // Free before used: the question is whether it is about
                        // to run out, and the percentage answers that faster
                        // than two figures somebody has to subtract.
                        line("Free", system.diskFreeGb.map { String(format: "%.1f GB", $0) } ?? "—")
                        line("Of", system.diskTotalGb.map { String(format: "%.1f GB", $0) } ?? "—")
                        if let pct = system.diskUsedPct {
                            HStack {
                                Text("Used")
                                Spacer()
                                Text(String(format: "%.0f%%", pct))
                                    // Red past ninety, because a disk that is
                                    // nearly full is the one number on this
                                    // screen worth interrupting somebody for.
                                    .foregroundStyle(pct >= 90 ? palette.bad : palette.dim)
                            }
                        }
                        if let load = system.loadAverage, !load.isEmpty {
                            // In the order they mean something - one minute,
                            // five, fifteen - rather than whatever order a
                            // dictionary hands back.
                            let ordered = ["1min", "5min", "15min"].compactMap { load[$0] }
                            line("Load", ordered.map { String(format: "%.2f", $0) }.joined(separator: " "))
                        }
                    }
                }

                if let php = status.php {
                    Section("PHP") {
                        line("Version", php.version ?? "—")
                        line("Memory limit", php.memoryLimit ?? "—")
                        line("In use", php.memoryUsedMb.map { String(format: "%.1f MB", $0) } ?? "—")
                        line("Peak", php.memoryPeakMb.map { String(format: "%.1f MB", $0) } ?? "—")
                        line("OPcache", (php.opcacheEnabled ?? false) ? "On" : "Off")
                    }
                }

                if let requests = status.requests {
                    Section(requests.windowHours.map { "Requests, last \($0)h" } ?? "Requests") {
                        line("Total", requests.total.map(String.init) ?? "—")
                        line("Average", requests.avgMs.map { String(format: "%.0f ms", $0) } ?? "—")

                        // The shape of the day, which a total cannot show: a
                        // hundred requests spread evenly and a hundred in one
                        // minute are the same number and different instances.
                        if let hours = requests.timeline, hours.count > 1 {
                            RequestBars(hours: hours)
                                .frame(height: 64)
                                .padding(.vertical, 6)
                        }

                        // How the answers came out. Errors in red because that
                        // is the row somebody is looking for; the rest stay
                        // quiet so it stands out rather than joining a wall of
                        // colour.
                        if let status4 = requests.byStatus, !status4.isEmpty {
                            ForEach(["2xx", "3xx", "4xx", "5xx"], id: \.self) { key in
                                if let n = status4[key], n > 0 {
                                    HStack {
                                        Text(key)
                                        Spacer()
                                        Text(String(n))
                                            .foregroundStyle(key.hasPrefix("4") || key.hasPrefix("5")
                                                             ? palette.bad : palette.dim)
                                    }
                                }
                            }
                        }
                    }

                    if let routes = requests.topRoutes, !routes.isEmpty {
                        Section("Most asked for") {
                            ForEach(Array(routes.prefix(6))) { route in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(route.route ?? "—").font(.subheadline)
                                        Text(route.method ?? "").font(.caption2)
                                            .foregroundStyle(palette.faint)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 1) {
                                        Text(route.count.map(String.init) ?? "—")
                                            .foregroundStyle(palette.dim)
                                        Text(route.avgMs.map { String(format: "%.0f ms", $0) } ?? "")
                                            .font(.caption2).foregroundStyle(palette.faint)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Instance statistics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
        }
        .task { await load() }
    }

    @ViewBuilder
    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(palette.dim)
        }
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        defer { loading = false }
        do {
            status = try await client.instanceStatus()
            problem = nil
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
                return
            }
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "The server did not answer."
        }
    }
}

/// One account, to make or to change.
///
/// The same fields either way, because they are the same account - a form that
/// asked different questions on the way in and on the way back would be two
/// screens holding one idea. What differs is the username, which cannot be
/// changed after it exists, and the password, which is required when there is
/// nobody to set one.
///
/// **The two things the engine refuses are not offered.** Somebody cannot change
/// their own role or close their own account: those are the mistakes an
/// administrator makes at two in the morning, and the engine says no. Showing the
/// controls anyway and relaying the refusal would be a worse way to say the same
/// thing.
struct AccountSheet: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    let account: AdminUser?
    let isSelf: Bool
    let save: ([String: Any]) async -> Void

    @State private var username = ""
    @State private var displayName = ""
    @State private var email = ""
    @State private var isAdmin = false
    @State private var isActive = true
    @State private var password = ""
    @State private var saving = false

    private var isNew: Bool { account == nil }

    var body: some View {
        Form {
            Section("Account") {
                if isNew {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(palette.text)
                } else {
                    // Shown and not editable: the engine does not take a new one,
                    // and a field that silently ignores what is typed into it is
                    // worse than a line of text.
                    LabeledContent("Username", value: account?.username ?? "")
                }
                TextField("Display name", text: $displayName)
                    .foregroundStyle(palette.text)
                TextField("Email", text: $email)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .foregroundStyle(palette.text)
            }

            Section {
                Toggle("Administrator", isOn: $isAdmin)
                    .disabled(isSelf)
                Toggle("Active", isOn: $isActive)
                    .disabled(isSelf)
            } footer: {
                Text(isSelf
                     ? "You cannot change your own role or close your own account."
                     : "An account that is not active cannot sign in, and keeps everything it has.")
            }

            Section {
                SecureField(isNew ? "Password" : "New password, to change it",
                            text: $password)
                    .foregroundStyle(palette.text)
            } footer: {
                Text(isNew
                     ? "At least ten characters. An account made here has nobody to set one."
                     : "Left blank, the current one stands.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle(isNew ? "New account" : (account?.shownName ?? "Account"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(saving ? "Saving…" : "Save") { Task { await submit() } }
                    .disabled(saving || (isNew && (username.isEmpty || password.isEmpty)))
            }
        }
        .task {
            guard let account else { return }
            displayName = account.displayName ?? ""
            email = account.email ?? ""
            isAdmin = account.role == "admin"
            isActive = account.isActive ?? true
        }
    }

    private func submit() async {
        saving = true
        defer { saving = false }

        if isNew {
            await save([
                "username": username.trimmingCharacters(in: .whitespaces),
                "display_name": displayName,
                "email": email,
                "password": password,
                "role": isAdmin ? "admin" : "user",
            ])
            return
        }

        // Only what changed, and never a blank password: the engine leaves a
        // field it was not sent alone, which is what stops "save the email" from
        // also rewriting a role.
        var fields: [String: Any] = [:]
        if displayName != (account?.displayName ?? "") { fields["display_name"] = displayName }
        if email != (account?.email ?? "") { fields["email"] = email }
        if !isSelf {
            if isAdmin != (account?.role == "admin") { fields["role"] = isAdmin ? "admin" : "user" }
            if isActive != (account?.isActive ?? true) { fields["is_active"] = isActive }
        }
        if !password.isEmpty { fields["password"] = password }

        // Nothing to say is not an error, and the engine answers 422 to an empty
        // PATCH - so this closes rather than reporting one.
        if fields.isEmpty {
            dismiss()
            return
        }
        await save(fields)
    }
}

/// The instance log, on the phone.
///
/// **Reading, and nothing else.** The web page also prunes; that deletes history
/// on a schedule somebody set deliberately, and a phone in a pocket is the wrong
/// place for it. What a phone is good for is the question that brings somebody
/// to a log at all: something went wrong just now, and what does it say.
///
/// Newest first, which the engine already answers with - a log read in the order
/// it happened would put the thing somebody is looking for at the bottom.
struct InstanceLogsView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var lines: [LogLine] = []
    @State private var channels: [String: Int] = [:]
    @State private var channel = "all"
    /// Warnings and worse, or everything. Two states rather than eight: syslog
    /// has eight severities and nobody scanning a log on a phone wants to choose
    /// between "notice" and "informational".
    @State private var troubleOnly = false
    @State private var search = ""
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Section { Text(problem).font(.subheadline).foregroundStyle(palette.bad) }
            }

            Section {
                Picker("Channel", selection: $channel) {
                    Text("Everything").tag("all")
                    // Named by the engine rather than listed here: a channel
                    // added on the server would otherwise be invisible until
                    // somebody remembered to add it to this list too.
                    ForEach(channels.keys.sorted().filter { $0 != "all" }, id: \.self) { name in
                        Text("\(name.capitalized) (\(channels[name] ?? 0))").tag(name)
                    }
                }
                Toggle("Warnings and worse", isOn: $troubleOnly)
            }

            if loading && lines.isEmpty {
                Section { Text("Reading…").foregroundStyle(palette.dim) }
            }

            ForEach(lines) { line in
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(line.severityLabel ?? "—")
                                .font(.caption)
                                .foregroundStyle(line.isTrouble ? palette.bad : palette.dim)
                            if let channelName = line.channel {
                                Text(channelName).font(.caption).foregroundStyle(palette.dim)
                            }
                            Spacer()
                            Text(when(line)).font(.caption).foregroundStyle(palette.dim)
                        }
                        Text(line.message ?? "")
                            .font(.subheadline)
                            .foregroundStyle(palette.text)
                        // The event name and who did it, when there is one -
                        // "api.token.issued" is what somebody greps for, and the
                        // actor is the difference between a fault and somebody's
                        // deliberate act.
                        // The event name somebody would grep for, who did it, and
                        // where from. `actor` is an object - a name and an id -
                        // so the name is taken out of it rather than the whole
                        // thing being treated as a string.
                        let trail = [line.event, line.actor?.name, line.ip]
                            .compactMap { $0 }
                            .filter { !$0.isEmpty }
                        if !trail.isEmpty {
                            Text(trail.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(palette.faint)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if !loading && lines.isEmpty && problem == nil {
                Section {
                    Text(search.isEmpty && channel == "all" && !troubleOnly
                         ? "Nothing in the log."
                         : "Nothing matches that.")
                        .foregroundStyle(palette.dim)
                }
            }
        }
        .searchable(text: $search, prompt: "Find in the log")
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Instance logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
        }
        .task { await load() }
        // Each filter refetches: the engine does the searching, so a page held
        // here and filtered locally would be answering from whichever hundred
        // lines happened to arrive first.
        .task(id: channel) { await load() }
        .task(id: troubleOnly) { await load() }
        .task(id: search) {
            // A pause, so a search is not one request per keystroke.
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    /// The day and the minute, from the engine's `2026-08-21T20:12:00Z`. Cut
    /// rather than parsed and reformatted: it is already ordered largest-first
    /// and already UTC, and a device formatter would move it with the phone's
    /// settings.
    private func when(_ line: LogLine) -> String {
        let stamp = line.createdAt ?? ""
        guard stamp.count >= 16 else { return stamp }
        return String(stamp.prefix(16)).replacingOccurrences(of: "T", with: " ")
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await client.logs(
                channel: channel,
                severity: troubleOnly ? 4 : nil,
                search: search.trimmingCharacters(in: .whitespaces)
            )
            lines = page.data
            if let counts = page.meta?.channels { channels = counts }
            problem = nil
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
                return
            }
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "The server did not answer."
        }
    }
}


/// Requests an hour, oldest to newest, with any hour that carried an error in
/// red.
///
/// Bars rather than a line: these are counts in buckets, and a line between them
/// would draw a rate that was never measured - a claim about the minutes between
/// two hours that nobody has data for.
///
/// Drawn with Rectangles rather than a Canvas so it stays readable at four lines
/// and does not need its own coordinate maths - the whole chart is "how tall,
/// what colour", which a stack of rectangles says directly.
private struct RequestBars: View {
    @Environment(\.palette) private var palette
    let hours: [InstanceStatus.Requests.Hour]

    /// The tallest bar, and never zero: an instance that answered nothing would
    /// otherwise divide by it.
    private var peak: Int { max(hours.map(\.requests).max() ?? 0, 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { space in
                HStack(alignment: .bottom, spacing: 1) {
                    ForEach(hours) { hour in
                        // A floor of one point: an hour with a handful of
                        // requests against a peak of thousands rounds to nothing
                        // and reads as an hour with none, which is a different
                        // fact.
                        let height = max(space.size.height
                                         * CGFloat(hour.requests) / CGFloat(peak),
                                         hour.requests > 0 ? 1 : 0)
                        Rectangle()
                            .fill(hour.errors > 0 ? palette.bad : palette.accent)
                            .frame(height: height)
                            .frame(maxWidth: .infinity, alignment: .bottom)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }

            HStack {
                Text(clock(hours.first?.hour)).font(.caption2).foregroundStyle(palette.faint)
                Spacer()
                Text("now").font(.caption2).foregroundStyle(palette.faint)
            }
        }
    }

    /// "21:00" out of `2026-08-20T21:00:00Z`. Cut rather than parsed: it is
    /// already UTC and already ordered, and a device formatter would move it
    /// with the phone's own settings.
    private func clock(_ stamp: String?) -> String {
        guard let stamp, stamp.count >= 16 else { return "" }
        return String(stamp.dropFirst(11).prefix(5))
    }
}
