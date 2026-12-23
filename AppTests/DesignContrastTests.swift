import Foundation
import Testing
@testable import Strongroom

/// WCAG contrast of every text and control colour on every surface it can sit on, in Light, Dark and
/// Increase Contrast. docs/design-system.md records the same table.
@Suite struct DesignContrastTests {
    static func luminance(_ hex: UInt32) -> Double {
        func channel(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((hex >> 16) & 0xff) + 0.7152 * channel((hex >> 8) & 0xff) + 0.0722 * channel(hex & 0xff)
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    typealias S = Palette.Spec
    static let surfaces: [(String, ColorSpec)] = [("ground", S.ground), ("panel", S.panel), ("raised", S.raised),
                                                   ("field", S.field), ("selection", S.selection)]
    static var modes: [(String, KeyPath<ColorSpec, UInt32>)] { [("light", \.light), ("dark", \.dark), ("light HC", \.lightHC), ("dark HC", \.darkHC)] }

    @Test(arguments: [("ink", S.ink), ("ink2", S.ink2), ("ink3", S.ink3), ("brassText", S.brassText), ("danger", S.danger), ("ok", S.ok)])
    func textReachesAA(name: String, spec: ColorSpec) {
        for (mode, kp) in Self.modes {
            for (surface, s) in Self.surfaces {
                let r = Self.ratio(spec[keyPath: kp], s[keyPath: kp])
                #expect(r >= 4.5, "\(name) on \(surface) (\(mode)) is \(r)")
            }
        }
    }

    @Test(arguments: [("control", S.control), ("focus", S.focus), ("brass", S.brass)])
    func controlsReachThreeToOne(name: String, spec: ColorSpec) {
        for (mode, kp) in Self.modes {
            for (surface, s) in Self.surfaces {
                let r = Self.ratio(spec[keyPath: kp], s[keyPath: kp])
                #expect(r >= 3, "\(name) on \(surface) (\(mode)) is \(r)")
            }
        }
    }

    @Test func labelsOnFilledButtons() {
        for (_, kp) in Self.modes {
            #expect(Self.ratio(S.onBrass[keyPath: kp], S.brass[keyPath: kp]) >= 4.5)
            #expect(Self.ratio(S.onDanger[keyPath: kp], S.danger[keyPath: kp]) >= 4.5)
        }
    }

    @Test func doorPlate() {
        for (_, kp) in Self.modes {
            for surface in [S.plate, S.plateRaised] {
                for text in [S.plateInk, S.plateInk2, S.plateBrassText, S.plateDanger] {
                    #expect(Self.ratio(text[keyPath: kp], surface[keyPath: kp]) >= 4.5)
                }
                for control in [S.plateControl, S.plateFocus, S.plateBrass] {
                    #expect(Self.ratio(control[keyPath: kp], surface[keyPath: kp]) >= 3)
                }
            }
            #expect(Self.ratio(S.onPlateBrass[keyPath: kp], S.plateBrass[keyPath: kp]) >= 4.5)
        }
    }
}
