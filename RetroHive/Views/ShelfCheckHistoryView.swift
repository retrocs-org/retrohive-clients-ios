import SwiftUI

struct ShelfCheckHistoryView: View {
    let reports: [CompletedShelfCheck]

    var body: some View {
        List {
            if reports.isEmpty { Text("No completed shelf checks yet.") }
            ForEach(reports) { report in
                NavigationLink {
                    details(report)
                } label: {
                    VStack(alignment: .leading) {
                        Text(report.locationName)
                        Text(report.finished, format: .dateTime.day().month().year().hour().minute())
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Completed shelf checks")
    }

    private func details(_ report: CompletedShelfCheck) -> some View {
        let previous = reports.first { $0.locationID == report.locationID && $0.finished < report.finished }
        return List {
            Section {
                LabeledContent("Checked", value: report.finished.formatted(.dateTime.day().month().year().hour().minute()))
                if report.offline { Text("Completed using downloaded inventory.") }
                LabeledContent("Accounted for", value: String(report.accounted.count))
                LabeledContent("On loan", value: String(report.loaned.count))
            }
            if let previous {
                let difference = report.compare(to: previous)
                Section { Text("Compared with \(previous.finished.formatted(date: .abbreviated, time: .shortened))") }
                rows("Newly missing", difference.newlyMissing)
                rows("Found again", difference.foundAgain)
                rows("Repeatedly misplaced", difference.repeatedlyMisplaced)
            } else {
                Text("This is the first saved check for this location.")
            }
            rows("Missing", report.missing)
            rows("Misplaced", report.misplaced)
            rows("Changed during check", report.changed)
            if !report.unmatched.isEmpty {
                Section("Unmatched codes") { ForEach(report.unmatched, id: \.self) { Text($0) } }
            }
        }
        .navigationTitle(report.locationName)
    }

    private func rows(_ title: String, _ rows: [CompletedShelfCheck.Entry]) -> some View {
        Section("\(title) (\(rows.count))") {
            ForEach(rows) { Text($0.title) }
        }
    }
}
