import SwiftUI

/// The three dark Catppuccin flavours, and which one this device wears.
///
/// The web client has been Mocha from the start - the hex values in its
/// stylesheet are the flavour, not something chosen to resemble it - so Mocha is
/// the default here and the three applications look like one.
///
/// Only the dark three. Latte is the light flavour and would need every screen
/// checked against it: a list of covers, a segmented control, a dimmed stock
/// photograph. Shipping it untested to fill out a menu would be offering a theme
/// nobody had looked at.
enum Flavour: String, CaseIterable, Identifiable, Sendable {
    // Catppuccin, then three others that are published schemes with canonical
    // values rather than approximations of a look. A theme invented here would
    // be a fourth thing to maintain and nobody's idea of Nord.
    case latte, frappe, macchiato, mocha
    case nord, gruvbox, solarized
    case dracula, tokyoNight, rosePine, rosePineDawn, everforest, oneDark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .latte:     return "Latte"
        case .frappe:    return "Frappé"
        case .macchiato: return "Macchiato"
        case .mocha:     return "Mocha"
        case .nord:      return "Nord"
        case .gruvbox:   return "Gruvbox"
        case .solarized: return "Solarized"
        case .dracula:      return "Dracula"
        case .tokyoNight:   return "Tokyo Night"
        case .rosePine:     return "Rosé Pine"
        case .rosePineDawn: return "Dawn"
        case .everforest:   return "Everforest"
        case .oneDark:      return "One Dark"
        }
    }

    /// Which family it belongs to, for grouping the picker.
    ///
    /// Four flavours of one scheme and three others in a single flat list reads
    /// as seven unrelated choices; the Catppuccin four are variants of one
    /// thing and worth saying so.
    var family: String {
        switch self {
        case .latte, .frappe, .macchiato, .mocha: return "Catppuccin"
        case .nord:      return "Nord"
        case .gruvbox:   return "Gruvbox"
        case .solarized: return "Solarized"
        // Rosé Pine ships a dark and a light under one name, the way Catppuccin
        // ships four - so they are grouped rather than listed as two schemes
        // that happen to share a word.
        case .rosePine, .rosePineDawn: return "Rosé Pine"
        case .dracula:    return "Dracula"
        case .tokyoNight: return "Tokyo Night"
        case .everforest: return "Everforest"
        case .oneDark:    return "One Dark"
        }
    }

    /// What each is like, in the few words somebody choosing needs.
    var note: String {
        switch self {
        case .latte:     return "Light"
        case .frappe:    return "Softest dark"
        case .macchiato: return "Between the two"
        case .mocha:     return "Darkest"
        case .nord:      return "Arctic, blue-grey"
        case .gruvbox:   return "Warm, retro"
        case .solarized: return "The old standard"
        case .dracula:      return "Purple, high contrast"
        case .tokyoNight:   return "Near-navy, blue"
        case .rosePine:     return "Muted, dusky"
        case .rosePineDawn: return "Light, warm"
        case .everforest:   return "Green-grey, gentle"
        case .oneDark:      return "The editor one"
        }
    }

    var palette: Palette {
        switch self {
        case .latte:     return .latte
        case .frappe:    return .frappe
        case .macchiato: return .macchiato
        case .mocha:     return .mocha
        case .nord:      return .nord
        case .gruvbox:   return .gruvbox
        case .solarized: return .solarized
        case .dracula:      return .dracula
        case .tokyoNight:   return .tokyoNight
        case .rosePine:     return .rosePine
        case .rosePineDawn: return .rosePineDawn
        case .everforest:   return .everforest
        case .oneDark:      return .oneDark
        }
    }

    /// Which way round the system controls should be drawn.
    ///
    /// Not cosmetic: `.dark` on a light palette gives white system text on a
    /// near-white page, and the scheme is what a date picker, a keyboard and a
    /// context menu read - none of which take their colours from the palette.
    var scheme: ColorScheme { isLight ? .light : .dark }

    /// Whether this palette is light, for the few decisions that cannot be made
    /// with a colour alone.
    ///
    /// A list rather than `== .latte`. That was true while Latte was the only
    /// light one, and became wrong the moment a second was added - and wrong
    /// here means white system text on a near-white page, in a keyboard and a
    /// context menu that take no colours from the palette.
    var isLight: Bool {
        switch self {
        case .latte, .rosePineDawn: return true
        default: return false
        }
    }
}

/// One flavour's colours.
///
/// Named for what they are used for rather than for the colour, which is what
/// makes three palettes interchangeable: `surface` is a card whatever shade the
/// flavour makes it, and a screen written against `red` would have to be
/// rewritten to change flavour.
struct Palette: Sendable {
    let base: Color        // the page
    let mantle: Color      // bars and grouped backgrounds
    let crust: Color       // the deepest, for wells
    let surface: Color     // a card or a field
    let surfaceAlt: Color  // a card on a card
    let line: Color        // borders and rules
    let text: Color        // ordinary text
    let dim: Color         // secondary text
    let faint: Color       // labels, placeholders
    let accent: Color      // the tint: buttons, links, selection
    let accentAlt: Color   // a second accent, for what is chosen
    let warn: Color
    let bad: Color
    let good: Color

    /// Dracula. The official palette - background, current line, foreground,
    /// comment, and the six accents - which is why the purple is exactly that
    /// purple and not a guess at it.
    static let dracula = Palette(
        base:       Color(hex: 0x282a36),
        mantle:     Color(hex: 0x22232e),
        crust:      Color(hex: 0x1d1e26),
        surface:    Color(hex: 0x343746),
        surfaceAlt: Color(hex: 0x44475a),
        line:       Color(hex: 0x4d5066),
        text:       Color(hex: 0xf8f8f2),
        dim:        Color(hex: 0xc8c8d0),
        faint:      Color(hex: 0x6272a4),
        accent:     Color(hex: 0xbd93f9),
        accentAlt:  Color(hex: 0xff79c6),
        warn:       Color(hex: 0xffb86c),
        bad:        Color(hex: 0xff5555),
        good:       Color(hex: 0x50fa7b)
    )

    /// Tokyo Night. Storm's backgrounds against the night palette's accents -
    /// the blue is the scheme's own, and the near-navy base is what separates it
    /// from every other dark theme.
    static let tokyoNight = Palette(
        base:       Color(hex: 0x1a1b26),
        mantle:     Color(hex: 0x16161e),
        crust:      Color(hex: 0x13131a),
        surface:    Color(hex: 0x24283b),
        surfaceAlt: Color(hex: 0x2f334d),
        line:       Color(hex: 0x3b4261),
        text:       Color(hex: 0xc0caf5),
        dim:        Color(hex: 0xa9b1d6),
        faint:      Color(hex: 0x565f89),
        accent:     Color(hex: 0x7aa2f7),
        accentAlt:  Color(hex: 0xbb9af7),
        warn:       Color(hex: 0xe0af68),
        bad:        Color(hex: 0xf7768e),
        good:       Color(hex: 0x9ece6a)
    )

    /// Rosé Pine. "All natural pine, faux fur and a bit of soho vibes" - the
    /// scheme's own words. Base, surface and overlay are its own three
    /// backgrounds, and iris is its accent.
    static let rosePine = Palette(
        base:       Color(hex: 0x191724),
        mantle:     Color(hex: 0x15131f),
        crust:      Color(hex: 0x110f1a),
        surface:    Color(hex: 0x1f1d2e),
        surfaceAlt: Color(hex: 0x26233a),
        line:       Color(hex: 0x403d52),
        text:       Color(hex: 0xe0def4),
        dim:        Color(hex: 0x908caa),
        faint:      Color(hex: 0x6e6a86),
        accent:     Color(hex: 0xc4a7e7),
        accentAlt:  Color(hex: 0xebbcba),
        warn:       Color(hex: 0xf6c177),
        bad:        Color(hex: 0xeb6f92),
        good:       Color(hex: 0x9ccfd8)
    )

    /// Rosé Pine Dawn. The light one, and the third light theme here - Latte is
    /// cool and Solarized is yellow, and this is neither.
    static let rosePineDawn = Palette(
        base:       Color(hex: 0xfaf4ed),
        mantle:     Color(hex: 0xfffaf3),
        crust:      Color(hex: 0xf2e9e1),
        surface:    Color(hex: 0xfffaf3),
        surfaceAlt: Color(hex: 0xf2e9e1),
        line:       Color(hex: 0xdfdad9),
        text:       Color(hex: 0x575279),
        dim:        Color(hex: 0x797593),
        faint:      Color(hex: 0x9893a5),
        accent:     Color(hex: 0x907aa9),
        accentAlt:  Color(hex: 0xd7827e),
        warn:       Color(hex: 0xea9d34),
        bad:        Color(hex: 0xb4637a),
        good:       Color(hex: 0x286983)
    )

    /// Everforest Dark, medium. Green-grey backgrounds and low-saturation
    /// accents - it is the one designed to be easy on the eyes rather than the
    /// one designed to look like anything.
    static let everforest = Palette(
        base:       Color(hex: 0x2d353b),
        mantle:     Color(hex: 0x272e33),
        crust:      Color(hex: 0x232a2e),
        surface:    Color(hex: 0x343f44),
        surfaceAlt: Color(hex: 0x3d484d),
        line:       Color(hex: 0x4f585e),
        text:       Color(hex: 0xd3c6aa),
        dim:        Color(hex: 0xa7ac9e),
        faint:      Color(hex: 0x859289),
        accent:     Color(hex: 0xa7c080),
        accentAlt:  Color(hex: 0x83c092),
        warn:       Color(hex: 0xdbbc7f),
        bad:        Color(hex: 0xe67e80),
        good:       Color(hex: 0x7fbbb3)
    )

    /// One Dark. Atom's, and the one most people have seen without knowing its
    /// name - which is a reason to have it rather than against it.
    static let oneDark = Palette(
        base:       Color(hex: 0x282c34),
        mantle:     Color(hex: 0x23272e),
        crust:      Color(hex: 0x1e2227),
        surface:    Color(hex: 0x31363f),
        surfaceAlt: Color(hex: 0x3e4451),
        line:       Color(hex: 0x4b5263),
        text:       Color(hex: 0xabb2bf),
        dim:        Color(hex: 0x9199a8),
        faint:      Color(hex: 0x5c6370),
        accent:     Color(hex: 0x61afef),
        accentAlt:  Color(hex: 0xc678dd),
        warn:       Color(hex: 0xe5c07b),
        bad:        Color(hex: 0xe06c75),
        good:       Color(hex: 0x98c379)
    )

    /// Nord. Polar Night for the backgrounds, Snow Storm for the text, Frost
    /// for the accent - the scheme's own names for its own groups, which is why
    /// the greys are cool rather than neutral.
    static let nord = Palette(
        base:       Color(hex: 0x2e3440),
        mantle:     Color(hex: 0x292e39),
        crust:      Color(hex: 0x242933),
        surface:    Color(hex: 0x3b4252),
        surfaceAlt: Color(hex: 0x434c5e),
        line:       Color(hex: 0x4c566a),
        text:       Color(hex: 0xeceff4),
        dim:        Color(hex: 0xd8dee9),
        faint:      Color(hex: 0x9aa5b8),
        accent:     Color(hex: 0x88c0d0),
        accentAlt:  Color(hex: 0x8fbcbb),
        warn:       Color(hex: 0xebcb8b),
        bad:        Color(hex: 0xbf616a),
        good:       Color(hex: 0xa3be8c)
    )

    /// Gruvbox Dark, medium contrast. The warm one - the backgrounds are brown
    /// rather than grey, which is the whole point of it and the reason it does
    /// not look like a variant of anything else here.
    static let gruvbox = Palette(
        base:       Color(hex: 0x282828),
        mantle:     Color(hex: 0x1d2021),
        crust:      Color(hex: 0x141617),
        surface:    Color(hex: 0x3c3836),
        surfaceAlt: Color(hex: 0x504945),
        line:       Color(hex: 0x665c54),
        text:       Color(hex: 0xebdbb2),
        dim:        Color(hex: 0xd5c4a1),
        faint:      Color(hex: 0xa89984),
        accent:     Color(hex: 0xd3869b),
        accentAlt:  Color(hex: 0x8ec07c),
        warn:       Color(hex: 0xfabd2f),
        bad:        Color(hex: 0xfb4934),
        good:       Color(hex: 0xb8bb26)
    )

    /// Solarized Dark. The oldest of these by a decade, and the one whose
    /// values were chosen for measured contrast rather than by eye - which is
    /// why its text is deliberately not white.
    static let solarized = Palette(
        base:       Color(hex: 0x002b36),
        mantle:     Color(hex: 0x00252e),
        crust:      Color(hex: 0x001f27),
        surface:    Color(hex: 0x073642),
        surfaceAlt: Color(hex: 0x0b4653),
        line:       Color(hex: 0x18606f),
        text:       Color(hex: 0xeee8d5),
        dim:        Color(hex: 0x93a1a1),
        faint:      Color(hex: 0x839496),
        accent:     Color(hex: 0x2aa198),
        accentAlt:  Color(hex: 0x859900),
        warn:       Color(hex: 0xb58900),
        bad:        Color(hex: 0xdc322f),
        good:       Color(hex: 0x859900)
    )

    /// Catppuccin Latte, the light flavour.
    ///
    /// The names still mean what they mean - `base` is the page, `crust` is the
    /// deepest - so in a light flavour `crust` is the *darkest* of the three
    /// greys rather than the lightest. A palette named for use rather than for
    /// colour is what lets this be the same shape as the other three.
    static let latte = Palette(
        base:       Color(hex: 0xeff1f5),
        mantle:     Color(hex: 0xe6e9ef),
        crust:      Color(hex: 0xdce0e8),
        surface:    Color(hex: 0xffffff),
        surfaceAlt: Color(hex: 0xe6e9ef),
        line:       Color(hex: 0xbcc0cc),
        text:       Color(hex: 0x4c4f69),
        dim:        Color(hex: 0x5c5f77),
        faint:      Color(hex: 0x8c8fa1),
        accent:     Color(hex: 0x8839ef),
        accentAlt:  Color(hex: 0x179299),
        warn:       Color(hex: 0xdf8e1d),
        bad:        Color(hex: 0xd20f39),
        good:       Color(hex: 0x40a02b)
    )

    static let mocha = Palette(
        base:       Color(hex: 0x1e1e2e),
        mantle:     Color(hex: 0x181825),
        crust:      Color(hex: 0x11111b),
        surface:    Color(hex: 0x262637),
        surfaceAlt: Color(hex: 0x313244),
        line:       Color(hex: 0x3b3b52),
        text:       Color(hex: 0xcdd6f4),
        dim:        Color(hex: 0xa6adc8),
        faint:      Color(hex: 0x7f849c),
        accent:     Color(hex: 0xcba6f7),
        accentAlt:  Color(hex: 0x94e2d5),
        warn:       Color(hex: 0xf9e2af),
        bad:        Color(hex: 0xf38ba8),
        good:       Color(hex: 0xa6e3a1)
    )

    static let macchiato = Palette(
        base:       Color(hex: 0x24273a),
        mantle:     Color(hex: 0x1e2030),
        crust:      Color(hex: 0x181926),
        surface:    Color(hex: 0x363a4f),
        surfaceAlt: Color(hex: 0x494d64),
        line:       Color(hex: 0x5b6078),
        text:       Color(hex: 0xcad3f5),
        dim:        Color(hex: 0xb8c0e0),
        faint:      Color(hex: 0x8087a2),
        accent:     Color(hex: 0xc6a0f6),
        accentAlt:  Color(hex: 0x8bd5ca),
        warn:       Color(hex: 0xeed49f),
        bad:        Color(hex: 0xed8796),
        good:       Color(hex: 0xa6da95)
    )

    static let frappe = Palette(
        base:       Color(hex: 0x303446),
        mantle:     Color(hex: 0x292c3c),
        crust:      Color(hex: 0x232634),
        surface:    Color(hex: 0x414559),
        surfaceAlt: Color(hex: 0x51576d),
        line:       Color(hex: 0x626880),
        text:       Color(hex: 0xc6d0f5),
        dim:        Color(hex: 0xb5bfe2),
        faint:      Color(hex: 0x838ba7),
        accent:     Color(hex: 0xca9ee6),
        accentAlt:  Color(hex: 0x81c8be),
        warn:       Color(hex: 0xe5c890),
        bad:        Color(hex: 0xe78284),
        good:       Color(hex: 0xa6d189)
    )
}

extension Color {
    /// From the six-digit form the palettes are written in, which is how
    /// Catppuccin publishes them - so a value can be checked against the
    /// upstream table by eye rather than converted first.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red:   Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue:  Double(hex & 0xff) / 255,
            opacity: 1
        )
    }
}

/// The palette any view can reach without being handed one.
///
/// An environment value rather than a parameter: every screen needs it and
/// threading it through each initialiser would be an argument nobody reads,
/// added to views that otherwise take what they are about.
private struct PaletteKey: EnvironmentKey {
    static let defaultValue: Palette = .mocha
}

/// The flavour, applied to a sheet.
///
/// A sheet is its own presentation context: it does not inherit the environment
/// of the view that presented it. So a palette injected once at the root reaches
/// every ordinary screen and none of the sheets - which is a bug that only shows
/// after somebody changes theme, because until then the default happens to be
/// right.
///
/// One modifier rather than three lines repeated at nine call sites, and a name
/// that says what it is for.
struct SheetTheme: ViewModifier {
    @EnvironmentObject private var session: Session

    func body(content: Content) -> some View {
        content
            .environment(\.palette, session.flavour.palette)
            .preferredColorScheme(session.flavour.scheme)
            .tint(session.flavour.palette.accent)
            .background(session.flavour.palette.base.ignoresSafeArea())
    }
}

extension View {
    /// Carry the chosen flavour into a sheet.
    func themedSheet() -> some View { modifier(SheetTheme()) }
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}
