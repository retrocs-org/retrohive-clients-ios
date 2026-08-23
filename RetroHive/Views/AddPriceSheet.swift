import SwiftUI

/// Recording a price somebody has just seen.
///
/// Both apps have drawn the price chart for months and neither could add a point
/// to it - the engine has accepted manual observations since the chart was
/// built. A price seen at a fair is worthless an hour later, when it has been
/// forgotten, which is why this belongs on a phone rather than at a desk.
///
/// **One field is required and the rest are optional on purpose.** The engine
/// fills them sensibly: today for the day, the instance's own currency, and the
/// band the entry's completeness implies. A form that asks four questions when
/// somebody wants to type one number is a form nobody uses standing up.
struct AddPriceSheet: View {
    let itemID: Int
    /// Shown so somebody knows which currency they are typing in. The engine
    /// decides when this is empty; it is not sent unless it was changed.
    let defaultCurrency: String?
    let client: APIClient?
    var onAdded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette

    @State private var amount = ""
    @State private var currency = ""
    @State private var band = ""
    @State private var day = ""
    @State private var saving = false
    @State private var problem: String?

    /// The bands the engine records prices for, in the order it lists them.
    private let bands: [(String, String)] = [
        ("", "As this copy is"),
        ("loose", "Loose"),
        ("cib", "Complete in box"),
        ("new", "Sealed"),
        ("graded", "Graded"),
        ("box_only", "Box only"),
        ("manual_only", "Manual only"),
    ]

    private var parsedAmount: Double? {
        // A comma is a decimal point here: Swedish keyboards give a comma, and
        // "400,50" typed at a fair should not be refused as nonsense.
        Double(amount.replacingOccurrences(of: ",", with: "."))
    }

    private var canSave: Bool {
        (parsedAmount ?? 0) > 0 && !saving
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Amount", text: $amount)
                        .keyboardType(.decimalPad)
                    Text(currency.isEmpty ? (defaultCurrency ?? "") : currency)
                        .foregroundStyle(palette.faint)
                }
            } footer: {
                Text("What a copy like this one went for.")
            }

            Section("Details") {
                Picker("Condition", selection: $band) {
                    ForEach(bands, id: \.0) { value, label in
                        Text(label).tag(value)
                    }
                }

                // Empty means today, which is what somebody typing a price they
                // have just seen almost always means.
                DayField(label: "Seen on", day: $day)

                TextField(defaultCurrency ?? "Currency", text: $currency)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }

            if let problem {
                Section {
                    Text(problem)
                        .font(.footnote)
                        .foregroundStyle(palette.bad)
                }
            }
        }
        .navigationTitle("Add a price")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { Task { await save() } }
                    .disabled(!canSave)
            }
        }
    }

    private func save() async {
        guard let client, let value = parsedAmount else { return }
        saving = true
        problem = nil
        do {
            try await client.addObservation(itemID: itemID, amount: value,
                                            currency: currency.isEmpty ? nil : currency,
                                            band: band.isEmpty ? nil : band,
                                            observedOn: day.isEmpty ? nil : day)
            onAdded()
            dismiss()
        } catch let error as APIClient.Failure {
            // The engine's own words: it knows whether the amount was nothing,
            // the band unknown, or the library read-only for this account.
            problem = error.errorDescription ?? "That did not work."
        } catch {
            problem = "That did not work."
        }
        saving = false
    }
}
