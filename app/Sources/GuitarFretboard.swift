import SwiftUI

/// One marked spot on the neck.
struct FretDot: Hashable {
    var string: Int
    var fret: Int
    var label: String = ""
    var colour: Color = Theme.accent
    var dim = false
}

enum GuitarColours {
    static let root = Color(nsColor: Palette.fretRoot)
    static let third = Color(nsColor: Palette.fretThird)
    static let fifth = Color(nsColor: Palette.fretFifth)
    static let seventh = Color(nsColor: Palette.fretSeventh)
    static let other = Color(nsColor: Palette.fretOther)
    static let palette: [Color] = [root, third, fifth, seventh] + Palette.fretExtra.map { Color(nsColor: $0) } + [other]

    static func of(_ role: Guitar.Role) -> Color {
        switch role {
        case .root: return root
        case .third: return third
        case .fifth: return fifth
        case .seventh: return seventh
        case .other: return other
        }
    }

    static func of(degree: String) -> Color { of(Guitar.role(degree)) }

    /// Whether a dot's note name is drawn in black (else white).
    static func inkIsBlack(on fill: (Double, Double, Double)) -> Bool { Contrast.ratio((0, 0, 0), fill) > Contrast.ratio((1, 1, 1), fill) }
}

/// Note names for a set of degrees over a root, keyed by pitch class.
func spelledNames(root: Int, degrees: [String]) -> [Int: String] {
    Dictionary(zip(degrees.map { (root + Guitar.semitones($0)) % 12 }, Guitar.spell(root: root, degrees: degrees)), uniquingKeysWith: { a, _ in a })
}

/// Dots for notes of a scale or chord, coloured by what they do and labelled the chosen way.
func dots(_ notes: [Guitar.FretNote], root: Int, degrees: [String], tuning: Guitar.Tuning, labels: LabelMode, dimmed: Set<Guitar.FretNote> = []) -> [FretDot] {
    let names = spelledNames(root: root, degrees: degrees)
    return notes.map { n in
        let pc = (tuning.notes[n.string] + n.fret) % 12
        let text: String
        switch labels {
        case .names: text = names[pc] ?? Guitar.rootNames[pc]
        case .intervals: text = Guitar.intervalName(n.degree)
        case .degrees: text = n.degree == "1" ? "R" : n.degree
        case .none: text = ""
        }
        return FretDot(string: n.string, fret: n.fret, label: text, colour: GuitarColours.of(degree: n.degree), dim: dimmed.contains(n))
    }
}

/// A guitar neck: strings across, frets along, low string at the bottom (mirrored when left-handed).
/// Tapping reports the string and fret under the pointer.
struct FretboardView: View {
    let tuning: Guitar.Tuning
    var frets: Int
    var leftHanded = false
    var vertical = false
    var dots: [FretDot]
    var muted: Set<Int> = []
    var highlightString: Int? = nil
    var ink = Theme.text // the nut; dark when printed on white
    var summary = "Fretboard"
    var onTap: ((Int, Int) -> Void)? = nil

    private let nameSpace: CGFloat = 26, openSpace: CGFloat = 34, edge: CGFloat = 14, numberSpace: CGFloat = 18

    private struct Geo {
        let along: CGFloat, across: CGFloat, nut: CGFloat, fretW: CGFloat, gap: CGFloat, start: CGFloat
    }

    private func geo(_ size: CGSize) -> Geo {
        let along = vertical ? size.height : size.width
        let across = vertical ? size.width : size.height
        let nut = nameSpace + openSpace
        let fretW = (along - nut - edge) / CGFloat(max(1, frets))
        let n = CGFloat(max(1, tuning.notes.count - 1))
        let gap = (across - edge * 2 - numberSpace) / n
        return Geo(along: along, across: across, nut: nut, fretW: fretW, gap: gap, start: edge)
    }

    /// Centre of a string at a distance along the neck.
    private func point(_ g: Geo, string s: Int, along a: CGFloat) -> CGPoint {
        let n = tuning.notes.count
        let acrossPos = vertical ? g.start + CGFloat(s) * g.gap : g.start + CGFloat(n - 1 - s) * g.gap
        var alongPos = a
        if leftHanded { alongPos = g.along - a }
        return vertical ? CGPoint(x: acrossPos, y: alongPos) : CGPoint(x: alongPos, y: acrossPos)
    }

    /// A dot's note name in black or white, whichever the dot's colour needs in this mode.
    private func labelInk(on fill: Color, _ env: EnvironmentValues) -> Color {
        let c = fill.resolve(in: env)
        return GuitarColours.inkIsBlack(on: (Double(c.red), Double(c.green), Double(c.blue))) ? .black : .white
    }

    private func fretCentre(_ g: Geo, _ f: Int) -> CGFloat {
        f == 0 ? nameSpace + openSpace / 2 : g.nut + (CGFloat(f) - 0.5) * g.fretW
    }

    var body: some View {
        Canvas { ctx, size in draw(ctx, size) }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { p in tap(p) }
            .accessibilityElement()
            .accessibilityLabel(summary)
            .accessibilityAddTraits(onTap == nil ? [] : .allowsDirectInteraction)
    }

    private func tap(_ p: CGPoint) {
        guard let onTap else { return }
        // Canvas size is not passed to tap handlers; the tap is resolved against the last drawn size.
        let size = lastSize.value
        guard size.width > 0 else { return }
        let g = geo(size)
        var a = vertical ? p.y : p.x
        let c = vertical ? p.x : p.y
        if leftHanded { a = g.along - a }
        let n = tuning.notes.count
        var s = Int(((c - g.start) / g.gap).rounded())
        s = max(0, min(n - 1, s))
        if !vertical { s = n - 1 - s }
        guard a >= nameSpace else { return }
        let f = a < g.nut ? 0 : min(frets, Int((a - g.nut) / g.fretW) + 1)
        onTap(s, f)
    }

    private let lastSize = SizeBox()

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        lastSize.value = size
        let g = geo(size)
        let n = tuning.notes.count
        // inlays
        for f in [3, 5, 7, 9, 12, 15, 17, 19, 21, 24] where f <= frets {
            let mid = fretCentre(g, f)
            let spots: [CGFloat] = (f % 12 == 0) ? [CGFloat(n - 1) * 0.25, CGFloat(n - 1) * 0.75] : [CGFloat(n - 1) / 2]
            for sp in spots {
                let lowS = Int(sp.rounded(.down))
                let a = point(g, string: lowS, along: mid), b = point(g, string: min(n - 1, lowS + 1), along: mid)
                let frac = sp - CGFloat(lowS)
                let p = CGPoint(x: a.x + (b.x - a.x) * frac, y: a.y + (b.y - a.y) * frac)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Theme.border))
            }
        }
        // frets and nut
        for f in 0...frets {
            let a = g.nut + CGFloat(f) * g.fretW
            var path = Path()
            path.move(to: point(g, string: 0, along: a))
            path.addLine(to: point(g, string: n - 1, along: a))
            ctx.stroke(path, with: .color(f == 0 ? ink : Theme.borderInput), lineWidth: f == 0 ? 4 : 1.2)
            if f > 0 {
                var num = point(g, string: vertical ? n - 1 : 0, along: fretCentre(g, f))
                if vertical { num.x += 16 } else { num.y += 16 }
                ctx.draw(Text("\(f)").font(.system(size: 9)).foregroundColor(Theme.muted), at: num)
            }
        }
        // strings and their names
        for s in 0..<n {
            var path = Path()
            path.move(to: point(g, string: s, along: nameSpace))
            path.addLine(to: point(g, string: s, along: g.nut + CGFloat(frets) * g.fretW))
            let hl = highlightString == s
            ctx.stroke(path, with: .color(hl ? Theme.accent : Theme.muted.opacity(0.8)), lineWidth: hl ? 2.5 : 0.8 + CGFloat(n - 1 - s) * 0.25)
            let name = Guitar.rootNames[tuning.notes[s] % 12]
            ctx.draw(Text(muted.contains(s) ? "×" : name).font(.system(size: 11, weight: .medium)).foregroundColor(hl ? Theme.accentText : Theme.muted),
                     at: point(g, string: s, along: nameSpace / 2))
        }
        // dots
        let r = min(12, max(7, min(g.fretW, g.gap) * 0.42))
        for d in dots where d.fret >= 0 && d.fret <= frets && d.string < n {
            let p = point(g, string: d.string, along: fretCentre(g, d.fret))
            let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
            if d.dim {
                ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 1, dy: 1)), with: .color(d.colour.opacity(0.55)), lineWidth: 1.2)
                ctx.fill(Path(ellipseIn: rect), with: .color(Theme.bg.opacity(0.6)))
            } else {
                ctx.fill(Path(ellipseIn: rect), with: .color(d.colour))
            }
            if !d.label.isEmpty {
                ctx.draw(Text(d.label).font(.system(size: r > 10 ? 10 : 8.5, weight: .semibold))
                    .foregroundColor(d.dim ? d.colour.opacity(0.8) : labelInk(on: d.colour, ctx.environment)), at: p)
            }
        }
    }
}

/// Holds the canvas size between drawing and tapping without causing a redraw.
final class SizeBox { var value: CGSize = .zero }

/// A chord box for a voicing: strings in playing order (mirrored when left-handed).
struct ChordBox: View {
    let voicing: Guitar.Voicing
    var leftHanded = false
    var name: String? = nil

    var body: some View {
        let hi = voicing.frets.max() ?? 0
        let base = hi <= 4 ? 1 : max(1, voicing.lowest)
        let frets = leftHanded ? Array(voicing.frets.reversed()) : voicing.frets
        let fingers = leftHanded ? Array(voicing.fingers.reversed()) : voicing.fingers
        VStack(spacing: 4) {
            if let name { Text(name).font(.system(size: 13, weight: .semibold)) }
            GuitarDiagram(shape: ChordTheory.GuitarShape(frets: frets, baseFret: base), fingers: fingers)
                .frame(width: CGFloat(max(4, frets.count)) * 14 + 24, height: 92)
        }
        .accessibilityElement()
        .accessibilityLabel("\(name ?? "Chord") shape, frets \(voicing.frets.map { $0 < 0 ? "x" : String($0) }.joined(separator: " "))")
    }
}

/// Colour key shown under fretboards that colour by function.
struct RoleLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach([("Root", GuitarColours.root), ("3rd", GuitarColours.third), ("5th", GuitarColours.fifth), ("7th", GuitarColours.seventh), ("Other", GuitarColours.other)], id: \.0) { item in
                HStack(spacing: 5) {
                    Circle().fill(item.1).frame(width: 9, height: 9)
                    Text(item.0).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

/// Key picker used across the Guitar window.
struct KeyPicker: View {
    @Binding var root: Int
    var body: some View {
        Picker("Key", selection: $root) {
            ForEach(0..<12, id: \.self) { Text(Guitar.pickerNames[$0]).tag($0) }
        }
        .frame(width: 130)
    }
}

extension Guitar.Voicing {
    func pitches(_ t: Guitar.Tuning) -> [Int] { frets.enumerated().filter { $0.element >= 0 }.map { t.notes[$0.offset] + $0.element } }
}
