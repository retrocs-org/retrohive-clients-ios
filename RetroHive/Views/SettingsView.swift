import SwiftUI

/// Instance settings, as the engine describes them.
///
/// Nothing here knows what a setting is. The engine sends every field's kind,
/// label, help and options, and this renders whatever it is told - which is what
/// the web client does, and why a setting added to the schema later appears on a
/// phone without this file changing.
struct SettingsView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var sections: [SettingsSection] = []
    /// What was there when the page loaded, so only real changes are sent.
    @State private var original: [String: String] = [:]
    @State private var loading = true
    @State private var saving = false
    @State private var problem: String?
    @State private var saved = false
    /// Which section is showing.
    ///
    /// The key rather than an index: sections come from the engine, and a
    /// position would move if one were added or reordered - leaving somebody on
    /// a different tab than the one they left.
    @State private var showing: String?

    var body: some View {
        List {
            if loading {
                Section {
                    HStack { ProgressView().controlSize(.small); Text("Loading…") }
                }
                .listRowBackground(palette.surface)
            }

            // One section at a time.
            //
            // Five sections and thirty-odd fields is a page somebody scrolls
            // past what they came for. The picker sits in the list rather than
            // the toolbar because the bar already carries Done and Save, and a
            // third control there is the one that gets pressed by mistake.
            if sections.count > 1 {
                Section {
                    // Tabs that scroll, rather than segments that shrink.
                    //
                    // A segmented control divides the width it has, so five
                    // labels become five abbreviations and a sixth makes them
                    // unreadable. A row that scrolls keeps every tab the size it
                    // needs and lets the ones that do not fit be swiped to -
                    // which is what the engine's section list actually calls for,
                    // since a client cannot know how many there will be.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(sections) { section in
                                Button {
                                    showing = section.key
                                } label: {
                                    Text(section.label)
                                        .font(.subheadline.weight(showing == section.key ? .semibold : .regular))
                                        .foregroundStyle(showing == section.key ? palette.crust : palette.dim)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 9)
                                        .background(
                                            showing == section.key ? palette.accent : palette.surface,
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
                .listRowBackground(palette.base)
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            }

            ForEach($sections) { $section in
                if section.key == showing {
                    Section {
                        ForEach($section.fields) { $field in
                            row($field)
                        }
                    } header: {
                        Text(section.label)
                    } footer: {
                        if let help = section.help {
                            Text(help).foregroundStyle(palette.faint)
                        }
                    }
                    .listRowBackground(palette.surface)
                }
            }

            // Said where it can be seen from any tab.
            //
            // Edits on a section somebody has scrolled away from are still going
            // to be saved, and a Save button that is lit for reasons off-screen
            // is one nobody trusts.
            if !changed().isEmpty {
                Section {
                    Text(changedNote())
                        .font(.footnote)
                        .foregroundStyle(palette.dim)
                }
                .listRowBackground(palette.surface)
            }

            if let problem {
                Section {
                    Text(problem).font(.footnote).foregroundStyle(palette.bad)
                }
                .listRowBackground(palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .navigationTitle("Instance settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(saving ? "Saving…" : "Save") { save() }
                    .disabled(saving || changed().isEmpty)
            }
        }
        .alert("Saved", isPresented: $saved) {
            Button("OK") { }
        } message: {
            Text("The instance has been updated.")
        }
        .task { await load() }
    }

    /// One field, drawn for its kind.
    @ViewBuilder
    private func row(_ field: Binding<Setting>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch field.wrappedValue.kind {
            case "bool":
                Toggle(field.wrappedValue.label, isOn: field.boolValue)

            case "select":
                Picker(field.wrappedValue.label, selection: field.textValue) {
                    ForEach(field.wrappedValue.options) { option in
                        Text(option.label).tag(option.value)
                    }
                }

            case "int":
                HStack {
                    Text(field.wrappedValue.label).foregroundStyle(palette.text)
                    Spacer()
                    TextField("", text: field.textValue)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 110)
                }

            case "secret":
                // Never the value - the engine does not send one. What a form
                // needs is whether there is one, which decides between "change
                // it" and "set it", and an empty box must mean "leave it alone"
                // rather than "clear it".
                VStack(alignment: .leading, spacing: 4) {
                    Text(field.wrappedValue.label).foregroundStyle(palette.text)
                    SecureField(field.wrappedValue.isSet == true ? "Set — type to replace" : "Not set",
                                text: field.textValue)
                }

            default:
                VStack(alignment: .leading, spacing: 4) {
                    Text(field.wrappedValue.label).foregroundStyle(palette.text)
                    TextField("", text: field.textValue)
                        .keyboardType(field.wrappedValue.kind == "url" ? .URL : .default)
                        .autocorrectionDisabled(field.wrappedValue.kind == "url")
                        .textInputAutocapitalization(field.wrappedValue.kind == "url" ? .never : .sentences)
                }
            }

            if let help = field.wrappedValue.help {
                Text(help).font(.footnote).foregroundStyle(palette.faint)
            }
        }
        .padding(.vertical, 2)
    }

    /// What is waiting to be saved, and where.
    ///
    /// Named by section rather than counted, because "3 changes" on a page
    /// showing one section leaves somebody hunting the other two.
    private func changedNote() -> String {
        let names = changed().keys
        var where_: [String] = []
        for section in sections where section.fields.contains(where: { names.contains($0.name) }) {
            where_.append(section.label)
        }
        let count = names.count
        let what = count == 1 ? "1 change" : "\(count) changes"
        return where_.count <= 1 ? "\(what) to save."
                                 : "\(what) to save, in \(where_.joined(separator: ", "))."
    }

    /// A value in the one shape a comparison can use.
    private func snapshot(_ field: Setting) -> String {
        field.kind == "bool" ? (field.boolValue ? "1" : "0") : field.textValue
    }

    /// Only what somebody actually changed.
    ///
    /// The engine validates every name it is sent and refuses the whole request
    /// when one is wrong, so sending the entire schema back would turn a single
    /// bad value into nothing saved at all.
    ///
    /// A secret left blank is not a change: the engine never sent its value, so
    /// blank means "the one that is there", not "clear it".
    private func changed() -> [String: Any] {
        var out: [String: Any] = [:]
        for section in sections {
            for field in section.fields {
                if field.kind == "secret" {
                    if !field.textValue.isEmpty { out[field.name] = field.textValue }
                    continue
                }
                guard snapshot(field) != original[field.name] else { continue }
                switch field.kind {
                case "bool": out[field.name] = field.boolValue
                case "int":  out[field.name] = Int(field.textValue) ?? 0
                default:     out[field.name] = field.textValue
                }
            }
        }
        return out
    }

    private func load() async {
        guard let client = session.client else { return }
        loading = true
        do {
            sections = try await client.settings()
            original = [:]
            for section in sections {
                for field in section.fields { original[field.name] = snapshot(field) }
            }
            // The first section, unless somebody is already on one - reloading
            // after a save should not move them.
            if showing == nil || !sections.contains(where: { $0.key == showing }) {
                showing = sections.first?.key
            }
        } catch let error as APIClient.Failure {
            if case let .signedOut(reason) = error {
                session.signedOutByServer(reason)
                dismiss()
            } else {
                problem = error.errorDescription
            }
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }

    private func save() {
        let payload = changed()
        guard !payload.isEmpty, let client = session.client else { return }
        saving = true
        problem = nil
        Task {
            do {
                try await client.updateSettings(payload)
                // Re-read rather than assumed. A setting can be stored
                // differently from how it was sent - trimmed, normalised - and a
                // page still showing what was typed would disagree with the
                // instance it just changed.
                await load()
                saved = true
            } catch let error as APIClient.Failure {
                if case let .signedOut(reason) = error {
                    session.signedOutByServer(reason)
                    dismiss()
                } else {
                    problem = error.errorDescription
                }
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            saving = false
        }
    }
}
