import SwiftUI

enum ShelfWorkflow: String, Identifiable {
    case check, move
    var id: String { rawValue }
    var title: String { self == .check ? "Shelf Check" : "Quick Move" }
}

struct ShelfWorkflowView: View {
    private struct Matches: Identifiable {
        let id = UUID()
        let items: [Item]
    }

    let mode: ShelfWorkflow
    let scope: CatalogScope
    let onMoves: () -> Void

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var locations: [Location] = []
    @State private var destinationID: Int?
    @State private var scanningLocation = false
    @State private var camera = false
    @State private var cameraProblem: String?
    @State private var manualCode = ""
    @State private var previousCode: String?
    @State private var expected: [Item] = []
    @State private var scanned: [Item] = []
    @State private var loans: [Int: ItemLoan] = [:]
    @State private var unknown: [String] = []
    @State private var matches: Matches?
    @State private var ready = false
    @State private var reviewing = false
    @State private var loadedLocations = false
    @State private var loading = false
    @State private var scanningItem = false
    @State private var problem: String?
    @State private var result: (updated: [Item], failed: [String])?
    @State private var movementBatch: UUID?
    @State private var confirmUndo = false
    @State private var excluded: Set<Int> = []
    @State private var checkpoint: ShelfCheckCheckpoint?
    @State private var changedItems: [Item] = []
    @State private var pendingCode: String?
    @State private var confirmingFinish = false
    @State private var saveProblem: String?
    @State private var offline = false
    @State private var download: OfflineShelf?
    @State private var showReports = false
    @State private var reports: [CompletedShelfCheck] = []

    private var needsLiveReview: Bool { mode == .check && offline }

    private var destination: Location? { locations.first { $0.id == destinationID } }
    private var reconciliation: ShelfReconciliation { .init(expected: expected, scanned: scanned, loans: loans) }
    private var candidates: [Item] {
        guard let destinationID else { return [] }
        let changed = Set(changedItems.map(\.id))
        return reconciliation.eligibleMoves(to: destinationID, checkingShelf: mode == .check)
            .filter { !changed.contains($0.id) }
    }
    private var proposed: [Item] { candidates.filter { !excluded.contains($0.id) } }

    var body: some View {
        List {
            if let result {
                results(result.updated, failures: result.failed)
            } else {
                destinationSection
                if reviewing && ready {
                    review
                } else if ready {
                    intake
                }
            }
            if mode == .check {
                Section {
                    Button("Completed checks") {
                        reports = scope.read([CompletedShelfCheck].self, CompletedShelfCheck.key) ?? []
                        showReports = true
                    }
                    if offline {
                        if let download {
                            Text("Offline inventory from \(download.downloaded.formatted(date: .abbreviated, time: .shortened)).")
                        }
                        Button("Reconnect and review") { Task { await loadShelf() } }.disabled(loading)
                    } else if ready && result == nil, let destinationID {
                        Button(download == nil ? "Download for offline use" : "Refresh offline download") {
                            Task { await prepareOffline(destinationID) }
                        }
                        .disabled(loading || scanningItem)
                        if download != nil {
                            Button("Use downloaded inventory") { enterOffline() }.disabled(loading || scanningItem)
                        }
                    }
                }
            }
            if let saveProblem { Text(saveProblem).foregroundStyle(.secondary) }
            if !changedItems.isEmpty {
                Section("Changed since this check began") {
                    ForEach(changedItems) { item in
                        VStack(alignment: .leading) {
                            Text(item.title)
                            Text("Location, status, loan state, or availability changed.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Text("Review these entries separately before moving them.").font(.footnote)
                }
            }
            if loading || scanningItem { ProgressView() }
            if let problem {
                Section {
                    Text(problem).foregroundStyle(.secondary)
                    if !loadedLocations { Button("Retry locations") { Task { await loadLocations() } } }
                    else if !ready && destination != nil { Button("Retry shelf load") { Task { await loadShelf() } } }
                }
            }
        }
        .navigationTitle(mode.title)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(mode == .check && checkpoint != nil ? "Pause" : "Done") {
                    if saveCheckpoint() { dismiss() }
                }
                .disabled(loading)
            }
            if mode == .check && checkpoint != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Finish") { confirmingFinish = true }.disabled(loading || scanningItem)
                }
            }
        }
        .interactiveDismissDisabled(loading || (mode == .check && checkpoint != nil))
        .task {
            await loadLocations()
            if mode == .check, let saved = scope.read(ShelfCheckCheckpoint.self, ShelfCheckCheckpoint.key) {
                checkpoint = saved
                expected = saved.expected
                scanned = saved.scanned
                unknown = saved.unmatched
                pendingCode = saved.pendingCode
                reviewing = saved.reviewing
                excluded = saved.excluded
                destinationID = saved.locationID
            }
        }
        .onChange(of: reviewing) { _, _ in _ = saveCheckpoint() }
        .onChange(of: excluded) { _, _ in _ = saveCheckpoint() }
        .confirmationDialog("Finish this shelf check?", isPresented: $confirmingFinish) {
            Button("Save report and finish") { finishCheck() }
        } message: {
            Text("Save a dated report and clear this check’s working scans.")
        }
        .sheet(isPresented: $showReports) {
            NavigationStack {
                ShelfCheckHistoryView(reports: reports)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showReports = false } } }
            }
            .themedSheet()
        }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
        .onChange(of: destinationID) { _, _ in
            ready = false
            offline = false
            download = destinationID.flatMap { scope.read(OfflineShelf.self, OfflineShelf.key($0), cache: true) }
            if Task.isCancelled { return }
            Task { await loadShelf() }
        }
        .sheet(isPresented: $scanningLocation) {
            NavigationStack {
                ScannerSheet(title: "Scan a location label", acceptsLabels: true) { code in
                    pickDestination(code)
                }
            }
            .themedSheet()
        }
        .sheet(item: $matches) { choices in
            NavigationStack {
                List(choices.items) { item in
                    Button {
                        matches = nil
                        if let pendingCode { unknown.removeAll { $0 == pendingCode } }
                        pendingCode = nil
                        record(item)
                        _ = saveCheckpoint()
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.title)
                            Text("\(item.location?.path ?? item.location?.name ?? "No location") · #\(item.id)")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle("Choose the copy you scanned")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Resolve later") {
                            matches = nil
                            _ = saveCheckpoint()
                        }
                    }
                }
            }
            .themedSheet()
        }
        .confirmationDialog("Undo the recorded moves?", isPresented: $confirmUndo) {
            Button("Undo moves") { Task { await undoMoves() } }
        }
    }

    private var destinationSection: some View {
        Section(mode == .check ? "Location to check" : "Destination") {
            Picker("Location", selection: $destinationID) {
                Text("Choose a location").tag(Int?.none)
                ForEach(locations) { Text($0.label).tag(Optional($0.id)) }
            }
            .disabled(loading || checkpoint != nil || !scanned.isEmpty || reviewing)
            Button("Scan location label", systemImage: "qrcode.viewfinder") { scanningLocation = true }
                .disabled(!loadedLocations || loading || checkpoint != nil || !scanned.isEmpty || reviewing)
            if mode == .check && ready {
                Text("\(expected.count) owned entries expected here and in its sublocations.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var intake: some View {
        Section("Scan entries") {
            if let cameraProblem {
                Text(cameraProblem)
            } else if camera {
                ScannerView(continuous: true, acceptsLabels: true, acceptingCodes: !scanningItem && pendingCode == nil, onFound: accept,
                            onFailed: { cameraProblem = $0; camera = false })
                    .frame(height: 180)
            }
            Button(camera ? "Hide camera" : "Scan with camera") { camera.toggle() }
                .disabled(cameraProblem != nil || matches != nil)
            HStack {
                TextField("Enter barcode or item label", text: $manualCode)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .onSubmit { acceptManual() }
                Button("Add") { acceptManual() }
                    .buttonStyle(.borderless)
                    .disabled(scanningItem || manualCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let pendingCode, !scanningItem, matches == nil {
                Button("Retry unresolved scan: \(pendingCode)") { accept(pendingCode) }
                Button("Skip unresolved scan") {
                    self.pendingCode = nil
                    _ = saveCheckpoint()
                }
            }
            if let previousCode { Text(previousCode).foregroundStyle(.secondary) }
            Button("Review \(scanned.count) scanned") {
                camera = false
                reviewing = true
            }
            .disabled(scanningItem || (mode == .move && scanned.isEmpty))
        }
    }

    private var review: some View {
        Group {
            if mode == .check {
                itemSection("Accounted for", reconciliation.accounted)
                itemSection("Missing", reconciliation.missing)
                Section("On loan (\(reconciliation.onLoan.count))") {
                    ForEach(reconciliation.onLoan) { item in
                        VStack(alignment: .leading) {
                            Text(item.title)
                            if let loan = loans[item.id] {
                                let borrower = loan.borrower ?? "On loan"
                                Text(loan.dueOn.map { "\(borrower) · due \($0)" } ?? borrower)
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                itemSection("Found here, filed elsewhere", reconciliation.misplaced)
            } else {
                itemSection("Scanned", scanned)
            }
            if !unknown.isEmpty {
                Section("Unmatched codes") {
                    ForEach(unknown, id: \.self) { code in
                        if needsLiveReview {
                            Text(code)
                        } else {
                            Button("Resolve \(code)") {
                                reviewing = false
                                accept(code)
                            }
                            .disabled(loading || pendingCode != nil)
                        }
                    }
                    if !needsLiveReview {
                        Button("Look up queued codes") { Task { await resolveQueuedCodes() } }.disabled(loading)
                    }
                }
            }
            if let destination, !candidates.isEmpty {
                Section("Proposed moves to \(destination.label)") {
                    ForEach(candidates) { item in
                        Toggle(isOn: Binding(get: { !excluded.contains(item.id) }, set: { include in
                            if include { excluded.remove(item.id) } else { excluded.insert(item.id) }
                        })) {
                            VStack(alignment: .leading) {
                                Text(item.title)
                                Text(item.location?.path ?? item.location?.name ?? "No current location")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(loading)
                    }
                    Button("Apply \(proposed.count) moves") { Task { await apply(proposed, to: destination) } }
                        .disabled(loading || proposed.isEmpty || needsLiveReview)
                }
            }
            if !scanned.isEmpty && candidates.isEmpty && mode == .move {
                Text("No eligible moves. Entries at the destination, on loan, or read-only are skipped.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Button("Scan more") { reviewing = false }.disabled(loading)
            }
        }
    }

    private func itemSection(_ title: String, _ items: [Item]) -> some View {
        Section("\(title) (\(items.count))") {
            ForEach(items) { Text($0.title) }
        }
    }

    private func results(_ updated: [Item], failures: [String]) -> some View {
        Group {
            Section(movementBatch == nil ? "Undo results" : "Move results") {
                Text("\(updated.count) updated · \(failures.count) failed")
                ForEach(updated) { Text($0.title) }
                ForEach(failures.indices, id: \.self) { Text(failures[$0]).foregroundStyle(.secondary) }
            }
            if movementBatch != nil && !updated.isEmpty {
                Button("Undo these moves") { confirmUndo = true }.disabled(loading)
            }
        }
    }

    private func loadLocations() async {
        guard let client = session.client, scope == session.catalogScope else { return }
        loading = true
        defer { loading = false }
        do {
            locations = try await client.locations(libraryID: scope.library)
            if mode == .check { try? scope.write(locations, "offline-shelf-locations", cache: true) }
            loadedLocations = true
            problem = nil
        } catch {
            if mode == .check, (error as? APIClient.Failure)?.allowsCachedRead == true {
                locations = scope.read([Location].self, "offline-shelf-locations", cache: true) ?? []
                loadedLocations = !locations.isEmpty
            }
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func loadShelf() async {
        guard let client = session.client, let destinationID, scope == session.catalogScope else { return }
        guard !loadedLocations || locations.contains(where: { $0.id == destinationID }) else {
            problem = "The saved location is no longer available. Finish this check to start another."
            return
        }
        loading = true
        defer { loading = false }
        problem = nil
        do {
            let active = try await client.loans(libraryID: scope.library)
            var found: [Item] = []
            if mode == .check {
                var page = 1
                while true {
                    let result = try await client.items(domain: nil, libraryID: scope.library, search: "",
                                                         page: page, status: .owned, locationID: destinationID)
                    found += result.items
                    if page >= result.pages { break }
                    page += 1
                }
            }
            guard scope == session.catalogScope, self.destinationID == destinationID else { return }
            loans = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
            var seen: Set<Int> = []
            let current = found.filter { seen.insert($0.id).inserted }
            if mode == .check, let checkpoint {
                var latest = current
                for item in checkpoint.scanned + (checkpoint.choices ?? []) where seen.insert(item.id).inserted {
                    do {
                        let live = try await client.item(id: item.id)
                        if live.library?.id == scope.library { latest.append(live) }
                    } catch let error as APIClient.Failure {
                        if case let .http(code, _) = error, code == 404 { continue }
                        throw error
                    }
                }
                guard scope == session.catalogScope, self.destinationID == destinationID else { return }
                changedItems = checkpoint.changedItems(current: latest, currentLoanIDs: Set(loans.keys))
                if let choices = checkpoint.choices, pendingCode != nil, !reviewing {
                    matches = Matches(items: choices.filter { candidate in
                        !changedItems.contains { $0.id == candidate.id }
                    })
                    if matches?.items.isEmpty == true { matches = nil }
                }
            } else {
                expected = current
                if mode == .check {
                    checkpoint = ShelfCheckCheckpoint(started: .now, locationID: destinationID, expected: current,
                                                       scanned: [], loanIDs: Set(loans.keys), unmatched: [],
                                                       reviewing: false, excluded: [])
                }
            }
            offline = false
            ready = true
            _ = saveCheckpoint()
        } catch {
            if !Task.isCancelled, mode == .check, (error as? APIClient.Failure)?.allowsCachedRead == true,
               download != nil || checkpoint != nil {
                enterOffline()
            } else if !Task.isCancelled {
                problem = error.localizedDescription
            }
        }
    }

    private func prepareOffline(_ destinationID: Int) async {
        guard mode == .check, let client = session.client, scope == session.catalogScope else { return }
        loading = true
        defer { loading = false }
        do {
            var catalogue: [Item] = []
            var page = 1
            while true {
                let response = try await client.items(domain: nil, libraryID: scope.library, search: "",
                                                      page: page, status: .owned)
                catalogue += response.items
                if page >= response.pages { break }
                page += 1
                try Task.checkCancellation()
            }
            guard scope == session.catalogScope, self.destinationID == destinationID else { return }
            var seen: Set<Int> = []
            let saved = OfflineShelf(downloaded: .now, expected: expected,
                                     catalogue: catalogue.filter { seen.insert($0.id).inserted }, loanIDs: Set(loans.keys))
            try scope.write(saved, OfflineShelf.key(destinationID), cache: true)
            download = saved
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func enterOffline() {
        guard mode == .check, let destinationID, scope == session.catalogScope else { return }
        let baseline = download?.loanIDs ?? checkpoint?.loanIDs ?? []
        loans = download?.redactedLoans ?? Dictionary(uniqueKeysWithValues: baseline.map {
            ($0, ItemLoan(itemId: $0, borrower: nil, dueOn: nil, lentAt: ""))
        })
        if checkpoint == nil, let download {
            expected = download.expected
            checkpoint = ShelfCheckCheckpoint(started: .now, locationID: destinationID, expected: expected,
                                               scanned: [], loanIDs: baseline, unmatched: [],
                                               reviewing: false, excluded: [])
        }
        guard checkpoint != nil else { return }
        offline = true
        ready = true
        problem = nil
        _ = saveCheckpoint()
    }

    private func resolveQueuedCodes() async {
        guard let client = session.client, scope == session.catalogScope, !loading, !offline else { return }
        loading = true
        defer { loading = false }
        for code in unknown {
            do {
                let candidates = try await findMatches(code, client: client)
                guard scope == session.catalogScope else { return }
                if candidates.count == 1, let item = candidates.first {
                    unknown.removeAll { $0 == code }
                    record(item)
                }
            } catch {
                problem = error.localizedDescription
                break
            }
        }
        _ = saveCheckpoint()
    }

    private func finishCheck() {
        guard let checkpoint, let destinationID else { return }
        let lastKnownLoans = Dictionary(uniqueKeysWithValues: checkpoint.loanIDs.map {
            ($0, ItemLoan(itemId: $0, borrower: nil, dueOn: nil, lentAt: ""))
        })
        let review = ready ? reconciliation : ShelfReconciliation(expected: expected, scanned: scanned, loans: lastKnownLoans)
        let changes = Set(changedItems.map(\.id))
        var reports = scope.read([CompletedShelfCheck].self, CompletedShelfCheck.key) ?? []
        let report = CompletedShelfCheck(started: checkpoint.started, finished: .now,
                                          locationID: destinationID, locationName: destination?.label ?? "#\(destinationID)",
                                          missing: review.missing.filter { !changes.contains($0.id) }.map(CompletedShelfCheck.Entry.init),
                                          accounted: review.accounted.map(CompletedShelfCheck.Entry.init),
                                          misplaced: review.misplaced.map(CompletedShelfCheck.Entry.init),
                                          loaned: review.onLoan.map(CompletedShelfCheck.Entry.init),
                                          changed: changedItems.map(CompletedShelfCheck.Entry.init),
                                          unmatched: unknown + (pendingCode.map { [$0] } ?? []), offline: offline || !ready)
        reports.removeAll { $0.id == report.id }
        reports.insert(report, at: 0)
        do {
            try scope.write(reports, CompletedShelfCheck.key)
            try scope.remove(ShelfCheckCheckpoint.key)
            self.checkpoint = nil
            dismiss()
        } catch {
            saveProblem = error.localizedDescription
        }
    }

    private func downloadedMatches(_ code: String, root: URL) -> [Item] {
        if let download { return download.matches(code, root: root) }
        return OfflineShelf(downloaded: checkpoint?.started ?? .now, expected: expected,
                            catalogue: expected, loanIDs: checkpoint?.loanIDs ?? [])
            .matches(code, root: root)
    }

    private func findMatches(_ code: String, client: APIClient) async throws -> [Item] {
        let found: [Item]
        if CatalogueLabel.hasPrefix(code) {
            guard case let .item(id)? = CatalogueLabel(code: code, root: client.baseURL) else { return [] }
            found = [try await client.item(id: id)]
        } else {
            found = try await client.barcode(code).items
        }
        return found.filter { $0.library?.id == scope.library && $0.status == Status.owned.rawValue }
    }

    private func pickDestination(_ code: String) {
        guard let root = session.root,
              case let .location(library, id)? = CatalogueLabel(code: code, root: root),
              library == scope.library, locations.contains(where: { $0.id == id }) else {
            problem = "Scan a location label from the current library."
            return
        }
        if destinationID == id { problem = nil }
        destinationID = id
    }

    private func acceptManual() {
        let value = manualCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        manualCode = ""
        accept(value)
    }

    private func accept(_ code: String) {
        guard ready, !scanningItem, !reviewing, matches == nil, !loading,
              let client = session.client, scope == session.catalogScope else { return }
        guard pendingCode == nil || pendingCode == code else {
            problem = "Resolve or skip the previous scan first."
            return
        }
        scanningItem = true
        pendingCode = code
        problem = nil
        _ = saveCheckpoint()
        Task {
            defer {
                scanningItem = false
                _ = saveCheckpoint()
            }
            do {
                let choices: [Item]
                if offline {
                    choices = downloadedMatches(code, root: client.baseURL)
                } else {
                    do {
                        choices = try await findMatches(code, client: client)
                    } catch let failure as APIClient.Failure where failure.allowsCachedRead && mode == .check {
                        enterOffline()
                        choices = downloadedMatches(code, root: client.baseURL)
                    }
                }
                guard scope == session.catalogScope else { return }
                if choices.count == 1, let item = choices.first {
                    pendingCode = nil
                    unknown.removeAll { $0 == code }
                    record(item)
                } else if choices.isEmpty {
                    pendingCode = nil
                    if !unknown.contains(code) { unknown.append(code) }
                    previousCode = offline ? "Queued for online lookup." : "No owned match in this library."
                } else {
                    camera = false
                    matches = Matches(items: choices)
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    @discardableResult
    private func saveCheckpoint() -> Bool {
        guard mode == .check, var saved = checkpoint else { return true }
        saved.scanned = scanned
        saved.unmatched = unknown
        saved.pendingCode = pendingCode
        if let matches { saved.choices = matches.items }
        else if pendingCode == nil { saved.choices = nil }
        saved.reviewing = reviewing
        saved.excluded = excluded
        do {
            try scope.write(saved, ShelfCheckCheckpoint.key)
            checkpoint = saved
            saveProblem = nil
            return true
        } catch {
            saveProblem = "Could not save this check. \(error.localizedDescription)"
            return false
        }
    }

    private func record(_ item: Item) {
        guard !scanned.contains(where: { $0.id == item.id }) else {
            previousCode = "Already scanned: \(item.title)"
            return
        }
        scanned.append(item)
        previousCode = item.title
    }

    private func apply(_ proposed: [Item], to destination: Location) async {
        guard let client = session.client, scope == session.catalogScope, !loading, !needsLiveReview else { return }
        loading = true
        defer { loading = false }
        let batch = UUID()
        var updated: [Item] = []
        var failures: [String] = []
        for item in proposed {
            guard scope == session.catalogScope else { break }
            let expected: [String: Any] = ["location_id": item.location?.id as Any? ?? NSNull(),
                                           "location_position": item.locationPosition as Any? ?? NSNull(),
                                           "status": Status.owned.rawValue, "on_loan": false, "library_id": scope.library]
            do {
                updated.append(try await client.updateItem(id: item.id, changes: [
                    "location_id": destination.id, "location_position": NSNull(),
                    "expected": expected, "activity_batch": batch.uuidString,
                ]))
            } catch {
                failures.append("\(item.title): \(error.localizedDescription)")
            }
        }
        movementBatch = batch
        result = (updated, failures)
        if scope == session.catalogScope { onMoves() }
    }

    private func undoMoves() async {
        guard let client = session.client, let movementBatch, let result, !loading else { return }
        loading = true
        defer { loading = false }
        self.result = await undoCatalogueBatch(client: client, items: result.updated, batch: movementBatch) {
            scope == session.catalogScope
        }
        self.movementBatch = nil
        if scope == session.catalogScope { onMoves() }
    }
}

@MainActor
func undoCatalogueBatch(client: APIClient, items: [Item], batch: UUID,
                        isCurrent: () -> Bool) async -> (updated: [Item], failed: [String]) {
    var updated: [Item] = []
    var failures: [String] = []
    for item in items {
        guard isCurrent() else {
            failures.append("\(item.title): The active library changed.")
            continue
        }
        do {
            let entries = try await client.activity(itemID: item.id, batch: batch)
            guard isCurrent(), let event = entries.first(where: { $0.canUndo }) else {
                failures.append("\(item.title): No reversible change remains in the batch.")
                continue
            }
            updated.append(try await client.undoActivity(itemID: item.id, eventID: event.id))
        } catch {
            failures.append("\(item.title): \(error.localizedDescription)")
        }
    }
    return (updated, failures)
}
