import CoreImage
import PDFKit
import SwiftUI

enum LabelPaper: String, CaseIterable, Identifiable {
    case a4 = "A4"
    case letter = "US Letter"
    var id: String { rawValue }
    var bounds: CGRect {
        self == .a4 ? CGRect(x: 0, y: 0, width: 595.28, height: 841.89) :
            CGRect(x: 0, y: 0, width: 612, height: 792)
    }
}

enum LabelStock: String, CaseIterable, Identifiable {
    case cut = "Cut-your-own · 2 × 5"
    case address = "Address labels · 3 × 10 (US Letter)"
    case midsize = "Shipping labels · 2 × 7 (A4)"
    case custom = "Custom · 2 × 5"

    var id: String { rawValue }
    var dimensions: (columns: Int, rows: Int) {
        switch self {
        case .cut, .custom: return (2, 5)
        case .address: return (3, 10)
        case .midsize: return (2, 7)
        }
    }
    var slots: Int { dimensions.columns * dimensions.rows }
    func paper(or manual: LabelPaper) -> LabelPaper {
        switch self {
        case .address: return .letter
        case .midsize: return .a4
        default: return manual
        }
    }

    func rect(for slot: Int, paper: LabelPaper, marginMM: Double) -> CGRect {
        let factor = 72.0 / 25.4
        switch self {
        case .address:
            return CGRect(x: 13.5 + Double(slot % 3) * 198, y: 36 + Double(slot / 3) * 72,
                          width: 189, height: 72)
        case .midsize:
            return CGRect(x: (4.65 + Double(slot % 2) * 101.6) * factor,
                          y: (15.15 + Double(slot / 2) * 38.1) * factor,
                          width: 99.1 * factor, height: 38.1 * factor)
        case .cut, .custom:
            let page = paper.bounds
            let margin = self == .custom ? min(max(marginMM, 4), 35) * factor : 24
            let spacing: CGFloat = 8
            let width = (page.width - 2 * margin - spacing) / 2
            let height = (page.height - 2 * margin - 4 * spacing) / 5
            return CGRect(x: margin + CGFloat(slot % 2) * (width + spacing),
                          y: margin + CGFloat(slot / 2) * (height + spacing),
                          width: width, height: height)
        }
    }
}

struct CatalogueLabelSheet {
    static func pdf(labels: [CatalogueLabelArtwork], paper: LabelPaper, stock: LabelStock = .cut,
                    start: Int = 1, marginMM: Double = 10) -> Data? {
        guard !labels.isEmpty, (1...stock.slots).contains(start) else { return nil }
        let context = CIContext()
        let images = labels.compactMap { $0.qrImage(context: context) }
        guard images.count == labels.count else { return nil }
        let paper = stock.paper(or: paper)
        return UIGraphicsPDFRenderer(bounds: paper.bounds).pdfData { renderer in
            for index in labels.indices {
                let slot = (index + start - 1) % stock.slots
                if index == 0 || slot == 0 { renderer.beginPage() }
                let context = renderer.cgContext
                let cell = stock.rect(for: slot, paper: paper, marginMM: marginMM)
                let scale = min(cell.width / 288, cell.height / 144)
                let width = 288 * scale
                let height = 144 * scale
                let bounds = CGRect(x: cell.midX - width / 2, y: cell.midY - height / 2,
                                    width: width, height: height)
                context.saveGState()
                context.translateBy(x: bounds.minX, y: bounds.minY)
                context.scaleBy(x: scale, y: scale)
                labels[index].draw(images[index], in: context)
                context.restoreGState()
                if stock == .cut || stock == .custom {
                    context.setStrokeColor(UIColor.lightGray.cgColor)
                    context.setLineWidth(0.35)
                    context.stroke(bounds)
                }
            }
        }
    }
}

enum LibraryLabelMode: String, Identifiable {
    case sheet, reprint
    var id: String { rawValue }
    var title: String { self == .sheet ? "Print label sheet" : "Find and reprint label" }
}

struct LibraryLabelsView: View {
    let scope: CatalogScope
    let mode: LibraryLabelMode

    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var locations: [Location] = []
    @State private var items: [Item] = []
    @State private var selection: [CatalogueLabelArtwork] = []
    @State private var text = ""
    @State private var applied = ""
    @State private var page = 0
    @State private var pages = 1
    @State private var showLocations = false
    @State private var loading = false
    @State private var problem: String?
    @State private var paper = LabelPaper.a4
    @State private var stock = LabelStock.cut
    @State private var start = 1
    @State private var marginMM = 10.0
    @State private var preview = false

    var body: some View {
        List {
            Section {
                Picker("Label type", selection: $showLocations) {
                    Text("Items").tag(false)
                    Text("Locations").tag(true)
                }
                .pickerStyle(.segmented)
                if !showLocations {
                    TextField("Title, catalogue number, or #ID", text: $text)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await loadItems(reset: true) } }
                    Button("Search items") { Task { await loadItems(reset: true) } }
                        .disabled(loading)
                }
                if mode == .sheet {
                    Picker("Label stock", selection: $stock) {
                        ForEach(LabelStock.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if stock == .cut || stock == .custom {
                        Picker("Paper", selection: $paper) {
                            ForEach(LabelPaper.allCases) { Text($0.rawValue).tag($0) }
                        }
                    }
                    if stock == .custom {
                        Stepper("Margins: \(Int(marginMM)) mm", value: $marginMM, in: 4...35)
                    }
                    Stepper("First label position: \(start)", value: $start, in: 1...stock.slots)
                    Text("Positions run left to right, then top to bottom.").font(.footnote).foregroundStyle(.secondary)
                    Button("Preview \(selection.count) labels") { preview = true }.disabled(selection.isEmpty)
                    if !selection.isEmpty { Button("Clear selection") { selection = [] } }
                }
            }
            if let problem {
                Section {
                    Text(problem)
                    Button("Try again") {
                        Task {
                            if showLocations { await loadLocations() }
                            else { await loadItems(reset: true) }
                        }
                    }
                }
            }
            if let root = session.root {
                if showLocations {
                    ForEach(locations) { place in
                        labelRow(.init(code: CatalogueLabel.location(library: scope.library, id: place.id).code(for: root),
                                       title: place.name, subtitle: place.label))
                    }
                } else {
                    ForEach(items) { item in
                        let id = item.catalogNumber.map { "\($0) · #\(item.id)" } ?? "#\(item.id)"
                        let location = item.location?.path ?? item.location?.name ?? "No location"
                        labelRow(.init(code: CatalogueLabel.item(item.id).code(for: root), title: item.title,
                                       subtitle: "\(id) · \(location)"))
                    }
                    if page > 0 && page < pages {
                        Button("Show more") { Task { await loadItems(reset: false) } }.disabled(loading)
                    }
                }
            }
            if loading { ProgressView() }
            if loading == false && problem == nil && (showLocations ? locations.isEmpty : (page > 0 && items.isEmpty)) {
                Text(showLocations ? "No locations found." : "No items match.")
            }
        }
        .navigationTitle(mode.title)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        .task {
            await loadItems(reset: true)
            await loadLocations()
        }
        .onChange(of: stock) { _, _ in start = min(start, stock.slots) }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
        .navigationDestination(isPresented: $preview) {
            LabelSheetPreview(labels: selection, paper: stock.paper(or: paper), stock: stock, start: start, marginMM: marginMM)
        }
    }

    @ViewBuilder
    private func labelRow(_ label: CatalogueLabelArtwork) -> some View {
        let content = VStack(alignment: .leading) {
            Text(label.title)
            Text(label.subtitle).font(.footnote).foregroundStyle(.secondary)
        }
        if mode == .sheet {
            let selected = selection.contains { $0.code == label.code }
            Button {
                if selected { selection.removeAll { $0.code == label.code } }
                else if selection.count < 100 { selection.append(label) }
            } label: {
                HStack {
                    content
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                }
            }
            .disabled(!selected && selection.count >= 100)
            .accessibilityValue(selected ? "Selected" : "Not selected")
        } else {
            NavigationLink { CatalogueLabelView(artwork: label) } label: { content }
        }
    }

    private func loadLocations() async {
        guard let client = session.client, scope == session.catalogScope else { return }
        do {
            locations = try await client.locations(libraryID: scope.library)
        } catch {
            if showLocations { problem = error.localizedDescription }
        }
    }

    private func loadItems(reset: Bool) async {
        guard let client = session.client, scope == session.catalogScope, !loading else { return }
        loading = true
        defer { loading = false }
        let query = reset ? text.trimmingCharacters(in: .whitespacesAndNewlines) : applied
        do {
            if reset, query.hasPrefix("#"), let id = Int(query.dropFirst()), id > 0 {
                let item = try await client.item(id: id)
                items = item.library?.id == scope.library ? [item] : []
                page = 1
                pages = 1
            } else {
                let requested = reset ? 1 : page + 1
                let result = try await client.items(domain: nil, libraryID: scope.library, search: query,
                                                    page: requested, allStatuses: true)
                if reset { items = result.items } else { items += result.items }
                page = requested
                pages = result.pages
            }
            applied = query
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

private struct LabelSheetPreview: View {
    let labels: [CatalogueLabelArtwork]
    let paper: LabelPaper
    let stock: LabelStock
    let start: Int
    let marginMM: Double
    @State private var data: Data?

    var body: some View {
        VStack {
            if let data, let document = PDFDocument(data: data) {
                LabelPDFPreview(document: document)
                    .accessibilityLabel("PDF preview")
                List {
                    Section {
                        Text("\(labels.count) labels on \(document.pageCount) pages · \(paper.rawValue)")
                        Text("Print at actual size for pre-cut sheets.").font(.footnote)
                    }
                    LabelOutputActions(document: data, title: "RetroHive label sheet")
                }
                .frame(height: 185)
            } else {
                Text("The label sheet could not be generated.")
            }
        }
        .navigationTitle("Label sheet preview")
        .task { data = CatalogueLabelSheet.pdf(labels: labels, paper: paper, stock: stock, start: start, marginMM: marginMM) }
    }
}

private struct LabelPDFPreview: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}
