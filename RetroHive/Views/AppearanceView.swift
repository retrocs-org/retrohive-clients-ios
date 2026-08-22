import SwiftUI

/// How this copy of the app looks: the theme, and the icon on the home screen.
///
/// One page rather than two menu entries, because both answer the same question
/// and neither is big enough to be a screen of its own.
///
/// The themes are shown as cards rather than a list of names. A theme is a thing
/// somebody chooses by looking, and a row of words asks them to remember what
/// Macchiato was like - so each card is painted in its own colours: the page, the
/// text on it, and the accent.
struct AppearanceView: View {
    @EnvironmentObject private var session: Session
    @Environment(\.palette) private var palette

    /// Two columns, which is what fits a phone at a size where the accent bar is
    /// still readable as a colour rather than a line.
    private let columns = [GridItem(.flexible(), spacing: 12),
                           GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("App icon")
                        .font(.headline)
                        .foregroundStyle(palette.text)
                    AppIconRow()
                }

                // The icon first: four pictures against thirteen theme cards,
                // and below them it was a footnote to a page of colours rather
                // than one of the two things this screen is for.
                ForEach(families, id: \.self) { family in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(family)
                            .font(.headline)
                            .foregroundStyle(palette.text)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(Flavour.allCases.filter { $0.family == family }) { flavour in
                                Button {
                                    session.flavour = flavour
                                } label: {
                                    ThemeCard(flavour: flavour,
                                              chosen: session.flavour == flavour)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Text("Both are kept on this device. Another phone signed in to the same account can look different.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
            }
            .padding(20)
        }
        .background(palette.base)
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// In the order the flavours are declared, so Catppuccin stays first and a
    /// family is not reordered by however Swift happens to hash it.
    private var families: [String] {
        var seen: [String] = []
        for f in Flavour.allCases where !seen.contains(f.family) { seen.append(f.family) }
        return seen
    }
}

/// A theme, painted in its own colours.
///
/// The top half is the page as that theme draws it - two lines of text and the
/// accent - and the bottom is the name on the theme's own surface. Somebody can
/// tell Frappé from Mocha by looking, which a name and a dot cannot do.
private struct ThemeCard: View {
    let flavour: Flavour
    let chosen: Bool

    var body: some View {
        let p = flavour.palette
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                // Text as bars rather than words: a card is a picture of a
                // theme, and lorem ipsum in six languages is a translation
                // problem for something nobody reads.
                RoundedRectangle(cornerRadius: 3)
                    .fill(p.text)
                    .frame(width: 78, height: 7)
                RoundedRectangle(cornerRadius: 3)
                    .fill(p.dim)
                    .frame(width: 50, height: 7)
                RoundedRectangle(cornerRadius: 5)
                    .fill(p.accent)
                    .frame(height: 11)
                    .padding(.top, 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.base)

            VStack(alignment: .leading, spacing: 2) {
                Text(flavour.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.text)
                Text(flavour.note)
                    .font(.caption2)
                    .foregroundStyle(p.dim)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                // The chosen one is ringed in its own accent, so the mark reads
                // as part of the theme rather than as the app's opinion of it.
                .stroke(chosen ? p.accent : .clear, lineWidth: 3)
        )
    }
}
