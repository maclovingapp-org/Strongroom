import AppKit
import CoreText
import SwiftUI

// Strongroom's design tokens: colours by role, type scale, spacing, radii and motion.
// Views use these names only, never literal colours, sizes or fonts. docs/design-system.md explains
// every role and records the contrast of each text and control colour on each surface.

// MARK: - Colour

/// One colour role in Light, Dark and their Increase Contrast variants (hex sRGB).
struct ColorSpec: Sendable {
    let light: UInt32
    let dark: UInt32
    let lightHC: UInt32
    let darkHC: UInt32

    init(_ light: UInt32, _ dark: UInt32, hc lightHC: UInt32? = nil, _ darkHC: UInt32? = nil) {
        self.light = light
        self.dark = dark
        self.lightHC = lightHC ?? light
        self.darkHC = darkHC ?? dark
    }

    /// The same colour in every appearance (the locked door plate is always dark).
    static func fixed(_ value: UInt32, hc: UInt32? = nil) -> ColorSpec { ColorSpec(value, value, hc: hc ?? value, hc ?? value) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }

    static func role(_ spec: ColorSpec) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: NSColor(hex: spec.dark)
            case .accessibilityHighContrastAqua: NSColor(hex: spec.lightHC)
            case .accessibilityHighContrastDarkAqua: NSColor(hex: spec.darkHC)
            default: NSColor(hex: spec.light)
            }
        }
    }
}

/// Colour roles. Near-black green and warm paper, one brass accent.
enum Palette {
    enum Spec {
        // Surfaces
        static let ground = ColorSpec(0xF2EFE7, 0x0B1613, hc: 0xF7F5EF, 0x050C0A)      // window
        static let panel = ColorSpec(0xE7E3D8, 0x0F1D19, hc: 0xE4DFD2, 0x0A1512)       // sidebar, strips
        static let raised = ColorSpec(0xFBF9F4, 0x152722, hc: 0xFFFFFF, 0x13241F)      // hover, sheets
        static let field = ColorSpec(0xFFFFFF, 0x0F1D19, hc: 0xFFFFFF, 0x0A1512)       // text fields
        static let selection = ColorSpec(0xEADFC3, 0x2B3424, hc: 0xE3D3AA, 0x34402A)   // selected rows
        // Lines and outlines
        static let rule = ColorSpec(0xCDC6B5, 0x24382F, hc: 0x8D8571, 0x5F7468)        // hairlines (decorative)
        static let control = ColorSpec(0x7D7664, 0x6E7F76, hc: 0x5A5445, 0x93A49B)     // control outlines (3:1)
        static let focus = ColorSpec(0x1F5FA8, 0x7FB2F0, hc: 0x0B4A94, 0xA5CBFA)       // focus rings
        // Text
        static let ink = ColorSpec(0x0F1E19, 0xECE7DB, hc: 0x000000, 0xFFFFFF)
        static let ink2 = ColorSpec(0x3D4B45, 0xB9BFB5, hc: 0x24302B, 0xDCE0D8)
        static let ink3 = ColorSpec(0x505C56, 0x949D94, hc: 0x36423C, 0xC0C8BF)
        // Accent: brass
        static let brass = ColorSpec(0xA07828, 0xD2AC57, hc: 0x8E6A1C, 0xE2C075)       // fills: primary button, bars
        static let onBrass = ColorSpec(0x17130A, 0x17130A, hc: 0xFFFFFF, 0x000000)
        static let brassText = ColorSpec(0x71530F, 0xDDB967, hc: 0x5C430A, 0xEBCB80)
        // Status
        static let danger = ColorSpec(0xA8321F, 0xF08A78, hc: 0x8A2312, 0xFFA898)
        static let onDanger = ColorSpec(0xFFFFFF, 0x1A0805, hc: 0xFFFFFF, 0x000000)
        static let ok = ColorSpec(0x28634A, 0x86CBA6, hc: 0x1D5139, 0xA6E0C0)
        // The door plate (locked vault): always dark, in both appearances.
        static let plate = ColorSpec.fixed(0x08120F, hc: 0x030806)
        static let plateRaised = ColorSpec.fixed(0x12201B, hc: 0x0D1814)
        static let plateRule = ColorSpec.fixed(0x2A3D35, hc: 0x5F7468)
        static let plateInk = ColorSpec.fixed(0xECE7DB, hc: 0xFFFFFF)
        static let plateInk2 = ColorSpec.fixed(0xB9BFB5, hc: 0xDCE0D8)
        static let plateBrass = ColorSpec.fixed(0xD2AC57, hc: 0xE2C075)
        static let plateBrassText = ColorSpec.fixed(0xDDB967, hc: 0xEBCB80)
        static let onPlateBrass = ColorSpec.fixed(0x17130A, hc: 0x000000)
        static let plateControl = ColorSpec.fixed(0x6E7F76, hc: 0x93A49B)
        static let plateDanger = ColorSpec.fixed(0xF08A78, hc: 0xFFA898)
        static let plateFocus = ColorSpec.fixed(0x7FB2F0, hc: 0xA5CBFA)
    }

    static let ground = Color(nsColor: .role(Spec.ground))
    static let panel = Color(nsColor: .role(Spec.panel))
    static let raised = Color(nsColor: .role(Spec.raised))
    static let field = Color(nsColor: .role(Spec.field))
    static let selection = Color(nsColor: .role(Spec.selection))
    static let rule = Color(nsColor: .role(Spec.rule))
    static let control = Color(nsColor: .role(Spec.control))
    static let focus = Color(nsColor: .role(Spec.focus))
    static let ink = Color(nsColor: .role(Spec.ink))
    static let ink2 = Color(nsColor: .role(Spec.ink2))
    static let ink3 = Color(nsColor: .role(Spec.ink3))
    static let brass = Color(nsColor: .role(Spec.brass))
    static let onBrass = Color(nsColor: .role(Spec.onBrass))
    static let brassText = Color(nsColor: .role(Spec.brassText))
    static let danger = Color(nsColor: .role(Spec.danger))
    static let onDanger = Color(nsColor: .role(Spec.onDanger))
    static let ok = Color(nsColor: .role(Spec.ok))
    static let plate = Color(nsColor: .role(Spec.plate))
    static let plateRaised = Color(nsColor: .role(Spec.plateRaised))
    static let plateRule = Color(nsColor: .role(Spec.plateRule))
    static let plateInk = Color(nsColor: .role(Spec.plateInk))
    static let plateInk2 = Color(nsColor: .role(Spec.plateInk2))
    static let plateBrass = Color(nsColor: .role(Spec.plateBrass))
    static let plateBrassText = Color(nsColor: .role(Spec.plateBrassText))
    static let onPlateBrass = Color(nsColor: .role(Spec.onPlateBrass))
    static let plateControl = Color(nsColor: .role(Spec.plateControl))
    static let plateDanger = Color(nsColor: .role(Spec.plateDanger))
    static let plateFocus = Color(nsColor: .role(Spec.plateFocus))
}

// MARK: - Type

/// Archivo (SIL OFL), a variable font with weight and width axes, bundled in Resources/Fonts.
/// Titles use its wide widths; body text the normal width. No SF in the app's own interface.
enum Typeface {
    private static let wght: Int = 0x7767_6874 // 'wght'
    private static let wdth: Int = 0x7764_7468 // 'wdth'
    nonisolated(unsafe) private static var postScriptName: String?
    nonisolated(unsafe) private static var cache: [String: NSFont] = [:]
    private static let lock = NSLock()

    /// Registers the bundled font for this process. Call once at launch.
    static func register() {
        guard let url = Bundle.main.url(forResource: "Archivo-Variable", withExtension: "ttf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        if let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
           let first = descs.first,
           let name = CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String {
            postScriptName = name
        }
    }

    /// Archivo at a size, weight (100 to 900) and width (62 to 125, 100 is normal).
    static func nsFont(size: CGFloat, weight: CGFloat, width: CGFloat = 100, tabular: Bool = false) -> NSFont {
        let key = "\(size)-\(weight)-\(width)-\(tabular)"
        lock.lock(); defer { lock.unlock() }
        if let f = cache[key] { return f }
        guard let name = postScriptName, let base = NSFont(name: name, size: size) else {
            return .systemFont(ofSize: size)
        }
        var attributes: [NSFontDescriptor.AttributeName: Any] = [
            .variation: [NSNumber(value: wght): weight, NSNumber(value: wdth): width],
        ]
        if tabular {
            attributes[.featureSettings] = [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                                             NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector]]
        }
        let font = NSFont(descriptor: base.fontDescriptor.addingAttributes(attributes), size: size) ?? base
        cache[key] = font
        return font
    }
}

/// The type scale. Sizes are multiplied by the person's text size setting.
enum TextStyle: CaseIterable {
    case display, title, heading, body, bodyStrong, label, caption, numeric, key

    var size: CGFloat {
        switch self {
        case .display: 34
        case .title: 22
        case .heading: 15
        case .body, .bodyStrong, .numeric: 13
        case .label: 12
        case .caption: 11
        case .key: 17
        }
    }

    var weight: CGFloat {
        switch self {
        case .display: 720
        case .title: 680
        case .heading: 640
        case .body: 400
        case .bodyStrong: 600
        case .label: 520
        case .caption: 460
        case .numeric: 450
        case .key: 560
        }
    }

    var width: CGFloat {
        switch self {
        case .display: 125
        case .title: 122
        case .heading: 112
        case .key: 110
        default: 100
        }
    }

    var tabular: Bool { self == .numeric || self == .key }
    var tracking: CGFloat { self == .key ? 1.2 : (self == .display ? -0.2 : 0) }
}

private struct TextScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    /// 1, 1.15 or 1.3: the "Text size" setting.
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

private struct StyledFont: ViewModifier {
    let style: TextStyle
    @Environment(\.textScale) private var scale
    func body(content: Content) -> some View {
        content
            .font(Font(Typeface.nsFont(size: (style.size * scale).rounded(), weight: style.weight, width: style.width, tabular: style.tabular)))
            .tracking(style.tracking)
    }
}

extension View {
    func textStyle(_ style: TextStyle) -> some View { modifier(StyledFont(style: style)) }
}

// MARK: - Space, shape, motion

enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
}

enum Radius {
    /// Buttons, fields, rows.
    static let control: CGFloat = 5
    /// Sheets, panels, tiles.
    static let panel: CGFloat = 8
}

enum Metrics {
    static let hairline: CGFloat = 1
    static let controlHeight: CGFloat = 30
    static let rowHeight: CGFloat = 30
    static let stripHeight: CGFloat = 48
    static let sidebarWidth: CGFloat = 232
    static let focusRing: CGFloat = 2
    static let selectionBar: CGFloat = 3
    static let tile: CGFloat = 112
    static let minWindow = CGSize(width: 760, height: 480)
}

enum Motion {
    /// Hover and press feedback.
    static let quick = Animation.easeOut(duration: 0.12)
    /// The bolts of the door plate sliding.
    static let bolts = Animation.easeInOut(duration: 0.32)
    /// Panels and progress appearing.
    static let reveal = Animation.easeOut(duration: 0.2)

    /// The animation, or none when Reduce Motion is on.
    static func respecting(_ reduce: Bool, _ animation: Animation) -> Animation? { reduce ? nil : animation }
}
