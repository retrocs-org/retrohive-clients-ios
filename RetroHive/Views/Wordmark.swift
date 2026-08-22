import SwiftUI

/// The RetroHive wordmark: three bars and the name.
///
/// Drawn rather than shipped as a PNG. Three rounded rectangles and a piece of
/// text cost nothing, scale to any size without a second asset, and take the
/// foreground colour from wherever they are placed — so the same view works on
/// the pale sign-in screen and against a dark one without a second file and a
/// rule for choosing between them.
///
/// The three colours are the ones on the app icon, in the same order: they are
/// the red, green and blue of a scanline, which is what the icon is a picture of.
struct Wordmark: View {
    @Environment(\.palette) private var palette
    var size: CGFloat = 34
    /// Bars only, for a toolbar where the name is already in the title.
    var showsName = true

    private let bars: [Color] = [
        Color(red: 0.95, green: 0.45, blue: 0.55),
        Color(red: 0.55, green: 0.85, blue: 0.65),
        Color(red: 0.55, green: 0.72, blue: 0.95),
    ]

    var body: some View {
        HStack(spacing: size * 0.28) {
            HStack(spacing: size * 0.10) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, colour in
                    RoundedRectangle(cornerRadius: size * 0.06, style: .continuous)
                        .fill(colour)
                        .frame(width: size * 0.16, height: size)
                }
            }

            if showsName {
                // Two weights, one word. "Retro" is the qualifier and "Vault" is
                // the thing, and the join is where the eye should land.
                (Text("Retro").fontWeight(.semibold) + Text("Hive").fontWeight(.heavy))
                    .font(.system(size: size * 0.72, design: .rounded))
                    .foregroundStyle(palette.text)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("RetroHive")
    }
}
