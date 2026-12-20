import SwiftUI

/// Apple has no drum, bass or single-guitar symbol, so these three are drawn here in line art.
enum PartGlyph {
    case drums, bass, guitar

    static func of(_ k: StemKind) -> PartGlyph? {
        switch k {
        case .drums, .kick, .snare, .toms, .hihat, .cymbals, .drumsRest: return .drums
        case .bass: return .bass
        case .guitar: return .guitar
        default: return nil
        }
    }

    var shape: AnyShape {
        switch self {
        case .drums: return AnyShape(DrumGlyph())
        case .bass: return AnyShape(BassGlyph())
        case .guitar: return AnyShape(GuitarGlyph())
        }
    }
}

/// A part's icon: the drawn glyph where Apple has none, otherwise the part's SF Symbol.
struct PartIcon: View {
    let kind: StemKind
    var size: CGFloat = 15

    var body: some View {
        Group {
            if let g = PartGlyph.of(kind) {
                g.shape.stroke(style: StrokeStyle(lineWidth: size / 10, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
            } else {
                Image(systemName: kind.symbol).font(.system(size: size, weight: .medium))
            }
        }
        .accessibilityHidden(true) // the part's name is always shown next to it
    }
}

/// A snare seen from the side, with two sticks.
struct DrumGlyph: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let top = CGRect(x: r.minX, y: r.minY + r.height * 0.3, width: r.width, height: r.height * 0.3)
        p.addEllipse(in: top)
        p.move(to: CGPoint(x: r.minX, y: top.midY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - r.height * 0.14))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - r.height * 0.14), control: CGPoint(x: r.midX, y: r.maxY + r.height * 0.14))
        p.addLine(to: CGPoint(x: r.maxX, y: top.midY))
        p.move(to: CGPoint(x: r.minX + r.width * 0.12, y: r.minY)); p.addLine(to: CGPoint(x: r.midX - 1, y: top.midY))
        p.move(to: CGPoint(x: r.maxX - r.width * 0.12, y: r.minY)); p.addLine(to: CGPoint(x: r.midX + 1, y: top.midY))
        return p
    }
}

/// An electric bass: small double-cutaway body, long neck, four tuning pegs.
struct BassGlyph: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var p = Path()
        p.move(to: pt(0.42, 0.58)) // body: two horns either side of the neck, round bottom
        p.addQuadCurve(to: pt(0.24, 0.40), control: pt(0.30, 0.56))
        p.addQuadCurve(to: pt(0.20, 0.80), control: pt(0.08, 0.58))
        p.addQuadCurve(to: pt(0.80, 0.80), control: pt(0.50, 1.06))
        p.addQuadCurve(to: pt(0.72, 0.46), control: pt(0.92, 0.62))
        p.addQuadCurve(to: pt(0.58, 0.58), control: pt(0.64, 0.50))
        p.move(to: pt(0.42, 0.58)); p.addLine(to: pt(0.42, 0.20)) // long neck
        p.move(to: pt(0.58, 0.58)); p.addLine(to: pt(0.58, 0.20))
        p.move(to: pt(0.42, 0.20)); p.addLine(to: pt(0.38, 0.01)); p.addLine(to: pt(0.62, 0.01)); p.addLine(to: pt(0.58, 0.20))
        for y in [0.05, 0.155] as [CGFloat] { // tuning pegs, two each side
            p.move(to: pt(0.39, y)); p.addLine(to: pt(0.27, y))
            p.move(to: pt(0.61, y)); p.addLine(to: pt(0.73, y))
        }
        return p
    }
}

/// An acoustic guitar: figure-eight body with a sound hole and a short neck.
struct GuitarGlyph: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, cx = r.midX
        let lower = (y: r.minY + h * 0.68, r: w * 0.30), upper = (y: r.minY + h * 0.44, r: w * 0.22)
        // Where the two bouts meet, so the outline is one line around both.
        let d = lower.y - upper.y
        let a = (d * d + upper.r * upper.r - lower.r * lower.r) / (2 * d)
        let half = (upper.r * upper.r - a * a).squareRoot()
        let below = atan2(upper.y + a - lower.y, half), above = atan2(a, half)
        var p = Path()
        let n = 28
        for i in 0...n { // the lower bout, right around the bottom to the left
            let t = below + (CGFloat.pi - 2 * below) * CGFloat(i) / CGFloat(n)
            let q = CGPoint(x: cx + lower.r * cos(t), y: lower.y + lower.r * sin(t))
            i == 0 ? p.move(to: q) : p.addLine(to: q)
        }
        for i in 0...n { // the upper bout, left over the top to the right
            let t = (CGFloat.pi - above) + (CGFloat.pi + 2 * above) * CGFloat(i) / CGFloat(n)
            p.addLine(to: CGPoint(x: cx + upper.r * cos(t), y: upper.y + upper.r * sin(t)))
        }
        p.closeSubpath()
        p.addEllipse(in: CGRect(x: cx - w * 0.08, y: lower.y - lower.r * 0.42 - w * 0.08, width: w * 0.16, height: w * 0.16))
        p.move(to: CGPoint(x: cx, y: upper.y - upper.r)); p.addLine(to: CGPoint(x: cx, y: r.minY + h * 0.06))
        return p
    }
}
