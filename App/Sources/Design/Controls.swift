import AppKit
import SwiftUI

// Strongroom's controls. They keep native roles (buttons, toggles, text fields) so VoiceOver and the
// keyboard work as usual; only the drawing is Strongroom's.

// MARK: - Buttons

struct SRButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive, plate, platePrimary }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        SRButtonBody(configuration: configuration, kind: kind, compact: compact)
    }
}

private struct SRButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: SRButtonStyle.Kind
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        configuration.label
            .textStyle(kind == .quiet ? .label : .bodyStrong)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? Space.s : Space.m)
            .frame(minHeight: compact ? 24 : Metrics.controlHeight)
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(border, lineWidth: Metrics.hairline))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.control + 3)
                    .strokeBorder(isFocused ? focusColor : .clear, lineWidth: Metrics.focusRing)
                    .padding(-3)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(Motion.respecting(reduceMotion, Motion.quick), value: hovering)
    }

    private var onPlate: Bool { kind == .plate || kind == .platePrimary }
    private var focusColor: Color { onPlate ? Palette.plateFocus : Palette.focus }

    private var foreground: Color {
        switch kind {
        case .primary: Palette.onBrass
        case .platePrimary: Palette.onPlateBrass
        case .secondary: Palette.ink
        case .quiet: hovering ? Palette.ink : Palette.ink2
        case .destructive: Palette.onDanger
        case .plate: Palette.plateInk
        }
    }

    private var fill: Color {
        let pressed = configuration.isPressed
        switch kind {
        case .primary: return Palette.brass.opacity(pressed ? 0.8 : (hovering ? 0.92 : 1))
        case .platePrimary: return Palette.plateBrass.opacity(pressed ? 0.8 : (hovering ? 0.92 : 1))
        case .secondary: return pressed ? Palette.selection : (hovering ? Palette.raised : Palette.field)
        case .quiet: return pressed ? Palette.selection : (hovering ? Palette.raised : .clear)
        case .destructive: return Palette.danger.opacity(pressed ? 0.8 : 1)
        case .plate: return pressed ? Palette.plateRule : (hovering ? Palette.plateRaised : .clear)
        }
    }

    private var border: Color {
        switch kind {
        case .secondary: Palette.control
        case .plate: Palette.plateControl
        default: .clear
        }
    }
}

/// A square glyph button for strips and rows. Always has a spoken label and a tooltip.
struct GlyphButton: View {
    let glyph: Glyph
    let label: String
    var onPlate = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlyphView(glyph: glyph, size: 16, color: onPlate ? Palette.plateInk : Palette.ink)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(GlyphButtonStyle(onPlate: onPlate))
        .help(label)
        .accessibilityLabel(label)
    }
}

struct GlyphButtonStyle: ButtonStyle {
    var onPlate = false
    var isOn = false
    func makeBody(configuration: Configuration) -> some View {
        GlyphButtonBody(configuration: configuration, onPlate: onPlate, isOn: isOn)
    }
}

private struct GlyphButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let onPlate: Bool
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var hovering = false

    var body: some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Radius.control + 2)
                .strokeBorder(isFocused ? (onPlate ? Palette.plateFocus : Palette.focus) : .clear, lineWidth: Metrics.focusRing)
                .padding(-2))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }

    private var fill: Color {
        if onPlate { return configuration.isPressed ? Palette.plateRule : (hovering ? Palette.plateRaised : .clear) }
        if isOn || configuration.isPressed { return Palette.selection }
        return hovering ? Palette.raised : .clear
    }
}

/// A plain text link, for secondary paths ("Use the recovery key").
struct LinkButtonStyle: ButtonStyle {
    var onPlate = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.label)
            .underline(true, color: (onPlate ? Palette.plateBrassText : Palette.brassText).opacity(0.6))
            .foregroundStyle(onPlate ? Palette.plateBrassText : Palette.brassText)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - Text fields

/// A text or password field in Strongroom's look: field fill, control outline, a 2 pt focus ring.
struct SRField: View {
    let label: String
    @Binding var text: String
    var secure = false
    var prompt: String = ""
    var onPlate = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if secure {
                SecureField(label, text: $text, prompt: Text(prompt).foregroundStyle(onPlate ? Palette.plateInk2 : Palette.ink3))
            } else {
                TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(onPlate ? Palette.plateInk2 : Palette.ink3))
            }
        }
        .textFieldStyle(.plain)
        .labelsHidden()
        .textStyle(.body)
        .foregroundStyle(onPlate ? Palette.plateInk : Palette.ink)
        .focused($focused)
        .onSubmit(onSubmit)
        .padding(.horizontal, Space.s + 2)
        .frame(height: Metrics.controlHeight + 2)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(onPlate ? Palette.plateRaised : Palette.field))
        .overlay(RoundedRectangle(cornerRadius: Radius.control)
            .strokeBorder(focused ? (onPlate ? Palette.plateFocus : Palette.focus) : (onPlate ? Palette.plateControl : Palette.control),
                          lineWidth: focused ? Metrics.focusRing : Metrics.hairline))
        .accessibilityLabel(label)
    }
}

/// A field label above a field.
struct FieldLabel: View {
    let text: String
    var onPlate = false
    var body: some View {
        Text(text).textStyle(.label).foregroundStyle(onPlate ? Palette.plateInk2 : Palette.ink2)
    }
}

// MARK: - Toggles and choices

/// A switch: an outlined track with an ink knob when off, a brass track when on, with the word beside it.
struct SRSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        SRSwitchBody(configuration: configuration)
    }
}

private struct SRSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                configuration.label.textStyle(.body).foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Palette.brass : Palette.field)
                    Capsule().strokeBorder(configuration.isOn ? Color.clear : Palette.control, lineWidth: Metrics.hairline)
                    Circle().fill(configuration.isOn ? Palette.onBrass : Palette.ink2)
                        .frame(width: 12, height: 12).padding(.horizontal, 3)
                }
                .frame(width: 32, height: 18)
                .overlay(Capsule().strokeBorder(isFocused ? Palette.focus : .clear, lineWidth: Metrics.focusRing).padding(-3))
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .animation(Motion.respecting(reduceMotion, Motion.quick), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Two to five side-by-side options in one track.
struct SRSegmented<Value: Hashable>: View {
    let label: String
    let options: [(Value, String, Glyph?)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let (value, title, glyph) = options[i]
                Button { selection = value } label: {
                    Group {
                        if let glyph {
                            GlyphView(glyph: glyph, size: 14, color: selection == value ? Palette.onBrass : Palette.ink)
                                .frame(width: 28, height: 24)
                        } else {
                            Text(title).textStyle(.label)
                                .foregroundStyle(selection == value ? Palette.onBrass : Palette.ink)
                                .padding(.horizontal, Space.s + 2).frame(height: 24)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: Radius.control - 1).fill(selection == value ? Palette.brass : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(title)
                .accessibilityLabel(title)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Radius.control + 1).fill(Palette.field))
        .overlay(RoundedRectangle(cornerRadius: Radius.control + 1).strokeBorder(Palette.control, lineWidth: Metrics.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A short exclusive list (radio rows) for settings.
struct SRChoiceList<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(options.indices, id: \.self) { i in
                let (value, title) = options[i]
                Button { selection = value } label: {
                    HStack(spacing: Space.s) {
                        ZStack {
                            Circle().strokeBorder(selection == value ? Palette.brass : Palette.control, lineWidth: selection == value ? 5 : Metrics.hairline)
                                .background(Circle().fill(Palette.field))
                        }
                        .frame(width: 16, height: 16)
                        Text(title).textStyle(.body).foregroundStyle(Palette.ink)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
    }
}

// MARK: - Progress

/// A measured bar: brass on a hairline track. Never indeterminate when the total is known.
struct SRProgressBar: View {
    let fraction: Double
    var onPlate = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(onPlate ? Palette.plateRule : Palette.rule)
                Rectangle().fill(onPlate ? Palette.plateBrass : Palette.brass)
                    .frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: 4)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

// MARK: - Surfaces

/// The frame of every sheet: a heading in wide type, content, and a footer of buttons on the right.
struct SheetFrame<Content: View, Footer: View>: View {
    let title: String
    var subtitle: String?
    var width: CGFloat = 460
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).textStyle(.title).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).textStyle(.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, Space.xl).padding(.top, Space.xl).padding(.bottom, Space.l)
            content.padding(.horizontal, Space.xl)
            Rectangle().fill(Palette.rule).frame(height: Metrics.hairline).padding(.top, Space.xl)
            HStack(spacing: Space.s) { footer }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
        }
        .frame(width: width)
        .background(Palette.ground)
    }
}

/// A small heading over a group of settings or facts.
struct SectionHeading: View {
    let text: String
    var body: some View {
        Text(text).textStyle(.heading).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
    }
}

/// A full-width hairline.
struct Hairline: View {
    var onPlate = false
    var body: some View { Rectangle().fill(onPlate ? Palette.plateRule : Palette.rule).frame(height: Metrics.hairline) }
}

/// An inline message with a glyph: errors, warnings and confirmations.
struct Notice: View {
    enum Tone { case error, warning, ok, info }
    let tone: Tone
    let text: String
    var onPlate = false

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            GlyphView(glyph: glyph, size: 14, color: color).padding(.top, 1)
            Text(text).textStyle(.label).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var glyph: Glyph {
        switch tone { case .error, .warning: .warning; case .ok: .check; case .info: .shield }
    }

    private var color: Color {
        switch tone {
        case .error: onPlate ? Palette.plateDanger : Palette.danger
        case .warning: onPlate ? Palette.plateBrassText : Palette.brassText
        case .ok: Palette.ok
        case .info: onPlate ? Palette.plateInk2 : Palette.ink2
        }
    }
}

extension View {
    /// The window's solid ground (never translucent).
    func groundBackground() -> some View { background(Palette.ground) }
}
