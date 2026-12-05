import SwiftUI

struct BarcodeMatchesView: View {
    let result: BarcodeResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                if result.wanted.isEmpty {
                    Label("No wishlist match", systemImage: "heart")
                } else {
                    Label("Wishlist match", systemImage: "heart.fill")
                }
                if result.owned.isEmpty {
                    Label("No owned copy found", systemImage: "shippingbox")
                } else {
                    Label("\(result.owned.count) owned", systemImage: "shippingbox.fill")
                }
            } header: {
                Text(result.barcode)
            }
            matches("Wanted", result.wanted)
            matches("Owned copies", result.owned)
            matches("Other catalogue entries", result.other)
        }
        .navigationTitle("Barcode matches")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
    }

    @ViewBuilder
    private func matches(_ title: String, _ items: [Item]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    NavigationLink {
                        ItemDetailView(item: item, allowsChanges: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                            let condition = item.conditionLabel ?? item.condition
                            let status = item.status.flatMap(Status.init(rawValue:))?.label
                            let details = [item.library?.name, item.location?.path, condition, status].compactMap { $0 }
                            if !details.isEmpty {
                                Text(details.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}
