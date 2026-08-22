import SwiftUI
import UIKit

/// Which home-screen icon this app wears.
///
/// Four, and the previews for them, all shipped in the asset catalogue. Kept
/// through the rewrite: the artwork and the build settings that compile it were
/// never the part that had gone stale, and throwing away four drawings to make a
/// browser simpler would have been throwing away the wrong thing.
///
/// The primary set has no name at the API level - `setAlternateIconName(nil)` is
/// how you go back to it - which is why `name` is optional rather than a string
/// with an empty case.
enum AppIcon: String, CaseIterable, Identifiable {
    case vivid, light, deep, candy

    var id: String { rawValue }

    /// The alternate's name in the catalogue, or nil for the primary icon.
    ///
    /// These have to match ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES in
    /// project.yml exactly. A name that is not in that list is accepted by the
    /// compiler and refused at runtime, with an error that says only that the
    /// icon was not found.
    var assetName: String? {
        switch self {
        case .vivid:  return nil
        case .light:  return "RVIconLight"
        case .deep:   return "RVIconDeep"
        case .candy:  return "RVIconCandy"
        }
    }

    /// The picture shown in the picker. An imageset, not the appiconset: an app
    /// icon cannot be loaded as an ordinary image on iOS, which is why these
    /// were shipped as a second copy.
    var previewName: String {
        switch self {
        case .vivid:  return "RVPreviewVivid"
        case .light:  return "RVPreviewLight"
        case .deep:   return "RVPreviewDeep"
        case .candy:  return "RVPreviewCandy"
        }
    }

    var label: String {
        switch self {
        case .vivid:  return "Vivid"
        case .light:  return "Light"
        case .deep:   return "Deep"
        case .candy:  return "Candy"
        }
    }

    /// Whichever is set, or vivid.
    ///
    /// `alternateIconName` is nil for the primary icon, which is the ordinary
    /// case rather than an error.
    @MainActor
    static var current: AppIcon {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.assetName == name } ?? .vivid
    }
}

/// The picker.
/// The icons, in a row, for the Appearance page.
///
/// Extracted from the screen it used to be so the page can hold it directly -
/// the picker was one section in a List, which is a screen's worth of chrome
/// around four pictures.
struct AppIconRow: View {
    @Environment(\.palette) private var palette
    @State private var chosen: AppIcon = .vivid
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ForEach(AppIcon.allCases) { icon in
                    Button {
                        choose(icon)
                    } label: {
                        VStack(spacing: 5) {
                            Image(icon.previewName)
                                .resizable()
                                .frame(width: 58, height: 58)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(chosen == icon ? palette.accent : .clear,
                                                lineWidth: 3)
                                )
                            Text(icon.label)
                                .font(.caption2)
                                .foregroundStyle(chosen == icon ? palette.accent : palette.dim)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            if let problem {
                Text(problem).font(.footnote).foregroundStyle(palette.bad)
            } else {
                // Said because iOS says it too, unprompted and in a system
                // alert, and somebody who has not been told expects the tap to
                // be silent.
                Text("iOS confirms the change with an alert of its own.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
            }
        }
        .onAppear { chosen = AppIcon.current }
    }

    private func choose(_ icon: AppIcon) {
        guard icon != chosen else { return }
        let previous = chosen
        chosen = icon
        UIApplication.shared.setAlternateIconName(icon.assetName) { error in
            if let error {
                chosen = previous
                problem = error.localizedDescription
            }
        }
    }
}

struct AppIconView: View {
    @Environment(\.palette) private var palette
    @State private var chosen: AppIcon = .vivid
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(AppIcon.allCases) { icon in
                    Button {
                        choose(icon)
                    } label: {
                        HStack(spacing: 14) {
                            Image(icon.previewName)
                                .resizable()
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            Text(icon.label)
                                .foregroundStyle(palette.text)
                            Spacer()
                            if chosen == icon {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(palette.bad)
                } else {
                    // Said because iOS says it too, unprompted and in a system
                    // alert, and somebody who has not been told expects the tap
                    // to be silent.
                    Text("iOS confirms the change with an alert of its own.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.base)
        .listRowBackground(palette.surface)
        .navigationTitle("App icon")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { chosen = AppIcon.current }
    }

    private func choose(_ icon: AppIcon) {
        guard icon != chosen else { return }
        // Optimistic, then corrected. The alert iOS raises is modal and the
        // completion arrives after it is dismissed - leaving the tick on the old
        // row until then reads as a tap that did nothing.
        let previous = chosen
        chosen = icon
        problem = nil
        UIApplication.shared.setAlternateIconName(icon.assetName) { error in
            Task { @MainActor in
                if let error {
                    chosen = previous
                    problem = error.localizedDescription
                }
            }
        }
    }
}
