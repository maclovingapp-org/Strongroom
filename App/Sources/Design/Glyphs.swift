import SwiftUI

/// Strongroom's own icon set, drawn on a 16-unit grid with one 1.5-unit stroke, square ends and mitred
/// corners. Used everywhere in the app's windows instead of SF Symbols.
enum Glyph: String, CaseIterable, Sendable {
    case vault, folder, newFolder, file, alias, lock, lockOpen, plus, search, list, grid
    case chevronLeft, chevronRight, chevronDown, chevronUp, arrowUp
    case trash, rename, move, eye, openExternal, shield, key, fingerprint, warning, check, close
    case addFiles, export, settings, more, print, copy, refresh, disk

    /// Stroked outline and filled details, in grid units (0...16, y down).
    var paths: (stroke: Path, fill: Path) {
        var s = Path()
        var f = Path()
        func line(_ pts: (CGFloat, CGFloat)...) {
            guard let first = pts.first else { return }
            s.move(to: CGPoint(x: first.0, y: first.1))
            for p in pts.dropFirst() { s.addLine(to: CGPoint(x: p.0, y: p.1)) }
        }
        func closed(_ pts: (CGFloat, CGFloat)...) {
            guard let first = pts.first else { return }
            s.move(to: CGPoint(x: first.0, y: first.1))
            for p in pts.dropFirst() { s.addLine(to: CGPoint(x: p.0, y: p.1)) }
            s.closeSubpath()
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { s.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat = 1.1) { f.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        func arc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ a: Double, _ b: Double, clockwise: Bool = false) {
            s.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: .degrees(a), endAngle: .degrees(b), clockwise: clockwise)
        }

        switch self {
        case .vault:
            circle(8, 8, 5.25)
            line((0.75, 8), (2.75, 8)); line((13.25, 8), (15.25, 8))
            dot(8, 7, 1.4)
            closed((7.4, 7.5), (8.6, 7.5), (9.1, 10.6), (6.9, 10.6))
        case .folder:
            closed((1.5, 3.5), (6, 3.5), (7.5, 5), (14.5, 5), (14.5, 13), (1.5, 13))
        case .newFolder:
            closed((1.5, 3.5), (6, 3.5), (7.5, 5), (14.5, 5), (14.5, 13), (1.5, 13))
            line((8, 7), (8, 11)); line((6, 9), (10, 9))
        case .file:
            closed((3.5, 1.5), (9.5, 1.5), (12.5, 4.5), (12.5, 14.5), (3.5, 14.5))
            line((9.5, 1.5), (9.5, 4.5), (12.5, 4.5))
        case .alias:
            closed((3.5, 1.5), (9.5, 1.5), (12.5, 4.5), (12.5, 14.5), (3.5, 14.5))
            line((6, 12), (10, 8)); line((7, 8), (10, 8), (10, 11))
        case .lock:
            closed((3, 7.5), (13, 7.5), (13, 14.5), (3, 14.5))
            s.move(to: CGPoint(x: 5, y: 7.5)); s.addLine(to: CGPoint(x: 5, y: 5)); arc(8, 5, 3, 180, 0); s.addLine(to: CGPoint(x: 11, y: 7.5))
            dot(8, 11, 1.1)
        case .lockOpen:
            closed((3, 7.5), (13, 7.5), (13, 14.5), (3, 14.5))
            s.move(to: CGPoint(x: 11, y: 7.5)); s.addLine(to: CGPoint(x: 11, y: 4)); arc(8, 4, 3, 0, 180, clockwise: true); s.addLine(to: CGPoint(x: 5, y: 4.75))
            dot(8, 11, 1.1)
        case .plus:
            line((8, 2.5), (8, 13.5)); line((2.5, 8), (13.5, 8))
        case .search:
            circle(7, 7, 4.5); line((10.3, 10.3), (14.25, 14.25))
        case .list:
            for y in [4.0, 8.0, 12.0] { line((5.5, y), (14.5, y)); dot(2.5, y, 0.9) }
        case .grid:
            for (x, y) in [(2.0, 2.0), (9.0, 2.0), (2.0, 9.0), (9.0, 9.0)] { closed((x, y), (x + 5, y), (x + 5, y + 5), (x, y + 5)) }
        case .chevronLeft: line((10, 3), (5, 8), (10, 13))
        case .chevronRight: line((6, 3), (11, 8), (6, 13))
        case .chevronDown: line((3, 6), (8, 11), (13, 6))
        case .chevronUp: line((3, 10), (8, 5), (13, 10))
        case .arrowUp:
            line((8, 14), (8, 3)); line((3.5, 7.5), (8, 3), (12.5, 7.5))
        case .trash:
            line((1.75, 4), (14.25, 4)); line((6, 4), (6, 1.75), (10, 1.75), (10, 4))
            line((3.5, 4), (4.5, 14.5), (11.5, 14.5), (12.5, 4))
            line((6.75, 7), (6.75, 11.75)); line((9.25, 7), (9.25, 11.75))
        case .rename:
            closed((2.5, 13.5), (3, 10.5), (10.75, 2.75), (13.25, 5.25), (5.5, 13))
            line((9.25, 4.25), (11.75, 6.75))
        case .move:
            line((8, 2.5), (14.5, 2.5), (14.5, 13.5), (8, 13.5))
            line((1.5, 8), (10.5, 8)); line((7.25, 4.75), (10.5, 8), (7.25, 11.25))
        case .eye:
            s.move(to: CGPoint(x: 1.25, y: 8))
            s.addQuadCurve(to: CGPoint(x: 14.75, y: 8), control: CGPoint(x: 8, y: 1.25))
            s.addQuadCurve(to: CGPoint(x: 1.25, y: 8), control: CGPoint(x: 8, y: 14.75))
            s.closeSubpath()
            circle(8, 8, 2.1)
        case .openExternal:
            line((7, 3.5), (2.5, 3.5), (2.5, 13.5), (12.5, 13.5), (12.5, 9))
            line((9, 2.5), (13.5, 2.5), (13.5, 7)); line((13.5, 2.5), (7.5, 8.5))
        case .shield:
            s.move(to: CGPoint(x: 8, y: 1.5))
            s.addLine(to: CGPoint(x: 13.5, y: 3.5)); s.addLine(to: CGPoint(x: 13.5, y: 8))
            s.addCurve(to: CGPoint(x: 8, y: 14.5), control1: CGPoint(x: 13.5, y: 11.5), control2: CGPoint(x: 11, y: 13.5))
            s.addCurve(to: CGPoint(x: 2.5, y: 8), control1: CGPoint(x: 5, y: 13.5), control2: CGPoint(x: 2.5, y: 11.5))
            s.addLine(to: CGPoint(x: 2.5, y: 3.5)); s.closeSubpath()
            line((5.5, 8), (7.3, 9.8), (10.5, 6.3))
        case .key:
            circle(4.75, 8, 3); line((7.75, 8), (14.75, 8)); line((12, 8), (12, 10.75)); line((14.75, 8), (14.75, 10.25))
        case .fingerprint:
            s.move(to: CGPoint(x: 6, y: 14.5)); s.addLine(to: CGPoint(x: 6, y: 9.5)); arc(8, 9.5, 2, 180, 0); s.addLine(to: CGPoint(x: 10, y: 12))
            s.move(to: CGPoint(x: 3.25, y: 12.5)); s.addLine(to: CGPoint(x: 3.25, y: 9.5)); arc(8, 9.5, 4.75, 180, 0); s.addLine(to: CGPoint(x: 12.75, y: 14))
            s.move(to: CGPoint(x: 1.25, y: 8.25)); arc(8, 9.5, 6.85, 191, 349)
        case .warning:
            closed((8, 1.75), (14.75, 14), (1.25, 14)); line((8, 6), (8, 9.75)); dot(8, 11.9, 1)
        case .check: line((2.75, 8.5), (6.25, 12), (13.25, 4.25))
        case .close: line((3.5, 3.5), (12.5, 12.5)); line((12.5, 3.5), (3.5, 12.5))
        case .addFiles:
            line((1.5, 9.5), (1.5, 14.25), (14.5, 14.25), (14.5, 9.5))
            line((8, 1.5), (8, 10.5)); line((4.5, 7), (8, 10.5), (11.5, 7))
        case .export:
            line((1.5, 9.5), (1.5, 14.25), (14.5, 14.25), (14.5, 9.5))
            line((8, 11), (8, 1.75)); line((4.5, 5.25), (8, 1.75), (11.5, 5.25))
        case .settings:
            line((1.5, 4.5), (14.5, 4.5)); line((1.5, 11.5), (14.5, 11.5))
            f.addEllipse(in: CGRect(x: 3, y: 2.5, width: 4, height: 4))
            f.addEllipse(in: CGRect(x: 9, y: 9.5, width: 4, height: 4))
        case .more:
            dot(3.25, 8, 1.3); dot(8, 8, 1.3); dot(12.75, 8, 1.3)
        case .print:
            line((4, 6), (4, 1.75), (12, 1.75), (12, 6))
            line((4, 12), (1.75, 12), (1.75, 6), (14.25, 6), (14.25, 12), (12, 12))
            closed((4, 9.25), (12, 9.25), (12, 14.5), (4, 14.5))
        case .copy:
            closed((5, 5), (14.5, 5), (14.5, 14.5), (5, 14.5))
            line((11, 5), (11, 1.5), (1.5, 1.5), (1.5, 11), (5, 11))
        case .refresh:
            arc(8, 8, 5.5, -40, 250)
            line((10.5, 2.25), (12.25, 4.6), (9.4, 5.6))
        case .disk:
            closed((1.75, 4), (14.25, 4), (14.25, 12), (1.75, 12)); line((1.75, 9), (14.25, 9)); dot(11.75, 10.5, 0.9)
        }
        return (s, f)
    }
}

/// A glyph at a size, in a colour. Decorative by default: give the surrounding control the label.
struct GlyphView: View {
    let glyph: Glyph
    var size: CGFloat = 16
    var color: Color = Palette.ink

    var body: some View {
        let scale = size / 16
        let t = CGAffineTransform(scaleX: scale, y: scale)
        let (stroke, fill) = glyph.paths
        ZStack {
            stroke.applying(t)
                .stroke(color, style: StrokeStyle(lineWidth: max(1, 1.5 * scale), lineCap: .butt, lineJoin: .miter))
            fill.applying(t).fill(color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
