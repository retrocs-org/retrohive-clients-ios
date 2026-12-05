import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct CatalogueLabelArtwork {
    let code: String
    let title: String
    let subtitle: String

    func qrImage(context: CIContext = CIContext()) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let image = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        let inset = 32.0
        let imageRect = CGRect(x: inset, y: inset, width: CGFloat(image.width), height: CGFloat(image.height))
        let size = CGSize(width: imageRect.width + 2 * inset, height: imageRect.height + 2 * inset)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            renderer.cgContext.setFillColor(UIColor.white.cgColor)
            renderer.cgContext.fill(CGRect(origin: .zero, size: size))
            renderer.cgContext.interpolationQuality = .none
            UIImage(cgImage: image).draw(in: imageRect)
        }
    }

    func pdf() -> Data? {
        guard let image = qrImage() else { return nil }
        let page = CGRect(x: 0, y: 0, width: 288, height: 144)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { pdf in
            pdf.beginPage()
            draw(image, in: pdf.cgContext)
        }
    }

    func draw(_ image: UIImage, in context: CGContext) {
        let bounds = CGRect(x: 0, y: 0, width: 288, height: 144)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(bounds)
        context.interpolationQuality = .none
        image.draw(in: CGRect(x: 16, y: 22, width: 100, height: 100))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        func drawText(_ text: String, size: CGFloat, weight: UIFont.Weight, in rect: CGRect) {
            (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: [
                .foregroundColor: UIColor.black,
                .font: UIFont.systemFont(ofSize: size, weight: weight),
                .paragraphStyle: paragraph,
            ], context: nil)
        }
        drawText(title, size: 16, weight: .semibold, in: CGRect(x: 132, y: 30, width: 140, height: 58))
        drawText(subtitle, size: 10, weight: .regular, in: CGRect(x: 132, y: 93, width: 140, height: 31))
    }
}

private struct LabelPDF: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .pdf) { $0.data }
            .suggestedFileName("RetroHive Label")
    }
}

struct CatalogueLabelView: View {
    let artwork: CatalogueLabelArtwork

    @Environment(\.dismiss) private var dismiss
    @State private var document: Data?
    @State private var preview: UIImage?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    if let preview {
                        Image(uiImage: preview).interpolation(.none)
                            .resizable().scaledToFit().frame(width: 100, height: 100)
                            .accessibilityLabel("RetroHive QR code")
                    }
                    VStack(alignment: .leading) {
                        Text(artwork.title).font(.headline)
                        Text(artwork.subtitle).font(.footnote)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .foregroundStyle(.black)
                .background(.white)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text("4 × 2 in label")
            }
            if let document { LabelOutputActions(document: document, title: artwork.title) }
            if let problem { Text(problem) }
        }
        .navigationTitle("QR label")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
        .task {
            preview = artwork.qrImage()
            document = artwork.pdf()
            if document == nil { problem = "Could not generate the label." }
        }
    }

}

struct LabelOutputActions: View {
    let document: Data
    let title: String
    @State private var printAnchor: UIView?
    @State private var problem: String?

    var body: some View {
        Section {
            Button("Print", systemImage: "printer") { printLabel(document) }
                .disabled(!UIPrintInteractionController.isPrintingAvailable)
                .background(PrintAnchor { printAnchor = $0 })
            ShareLink(item: LabelPDF(data: document), preview: SharePreview(title)) {
                Label("Share PDF", systemImage: "square.and.arrow.up")
            }
            if let problem { Text(problem) }
        }
    }

    private func printLabel(_ document: Data) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = document
        let completion: UIPrintInteractionController.CompletionHandler = { _, _, error in
            if let error { problem = error.localizedDescription }
        }
        if UIDevice.current.userInterfaceIdiom == .pad, let anchor = printAnchor, anchor.window != nil {
            if !controller.present(from: anchor.bounds, in: anchor, animated: true, completionHandler: completion) {
                problem = "Could not open the print dialog."
            }
        } else if !controller.present(animated: true, completionHandler: completion) {
            problem = "Could not open the print dialog."
        }
    }
}

private struct PrintAnchor: UIViewRepresentable {
    let onReady: (UIView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async { onReady(view) }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct LocationLabelPicker: View {
    let scope: CatalogScope
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss
    @State private var locations: [Location] = []
    @State private var loading = true
    @State private var problem: String?

    var body: some View {
        List {
            if loading { ProgressView() }
            if let problem {
                Text(problem)
                Button("Try again") { Task { await load() } }
            } else if !loading && locations.isEmpty {
                Text("No locations in this library.")
            }
            if let root = session.root {
                ForEach(locations) { place in
                    NavigationLink(place.label) {
                        CatalogueLabelView(artwork: .init(
                            code: CatalogueLabel.location(library: scope.library, id: place.id).code(for: root),
                            title: place.name, subtitle: place.label
                        ))
                    }
                }
            }
        }
        .navigationTitle("Location labels")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
        .task { await load() }
        .onChange(of: session.catalogScope) { _, _ in dismiss() }
    }

    private func load() async {
        guard let client = session.client, scope == session.catalogScope else { return }
        loading = true
        defer { loading = false }
        do {
            locations = try await client.locations(libraryID: scope.library)
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

struct LabelledLocation: Identifiable, Hashable {
    let libraryID: Int
    let location: Location
    var id: Int { location.id }
}

struct LabelledLocationView: View {
    let target: LabelledLocation
    let client: APIClient

    @State private var items: [Item] = []
    @State private var page = 0
    @State private var pages = 1
    @State private var loading = false
    @State private var problem: String?

    var body: some View {
        List {
            if let problem {
                Text(problem)
                Button("Try again") { Task { await loadNext() } }
            }
            ForEach(items) { item in
                NavigationLink(item.title) { ItemDetailView(item: item, allowsChanges: false) }
            }
            if loading { ProgressView() }
            if !loading && problem == nil {
                if page > 0 && items.isEmpty { Text("No entries in this location.") }
                if page > 0 && page < pages {
                    Button("Show more") { Task { await loadNext() } }
                }
            }
        }
        .navigationTitle(target.location.label)
        .task { if page == 0 { await loadNext() } }
    }

    private func loadNext() async {
        guard !loading, page < pages else { return }
        loading = true
        defer { loading = false }
        do {
            let response = try await client.items(domain: nil, libraryID: target.libraryID, search: "",
                                                  page: page + 1, locationID: target.location.id, allStatuses: true)
            guard !Task.isCancelled else { return }
            items += response.items
            page += 1
            pages = response.pages
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}
