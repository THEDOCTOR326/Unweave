import AppKit
import SwiftUI

/// A lead sheet: each chord written over the word where it changes, section by section.
/// Stretches without words (an intro, a solo, the end of a section) are written as bars.
enum ChordSheet {
    enum Row: Hashable {
        case heading(String)
        case lyric(chords: String, words: String)
        case bars(String)
        case note(String)
    }

    struct DiagramChord: Hashable {
        let label: String
        let shapeRoot: Int    // the shape fretted, after the capo
        let soundingRoot: Int // the chord as it sounds, for piano
        let quality: String
    }

    /// Characters per line in the page's monospaced font.
    static let width = 72

    private typealias Bar = (start: Double, end: Double, label: String)
    private typealias Mark = (t: Double, label: String, atStart: Bool, index: Int)

    static func rows(_ a: Analysis, lyrics: Lyrics?, chords: [ChordSpan], options o: ChordChart.Options) -> [Row] {
        let secs = ChordChart.sections(a)
        let starts = ChordChart.barChords(a, chords: chords, options: o)
        let bars: [Bar] = starts.indices.map { (starts[$0].start, $0 + 1 < starts.count ? starts[$0 + 1].start : a.duration, starts[$0].label) }
        func barRows(_ list: [Bar]) -> [Row] { ChordChart.barLines(list.map(\.label), perLine: o.barsPerLine).map(Row.bars) }
        func chart() -> [Row] {
            secs.flatMap { s -> [Row] in
                let b = bars.filter { ChordChart.owns(s, $0.start) }
                return b.isEmpty ? [] : [.heading(s.label)] + barRows(b)
            }
        }

        let lines = (lyrics?.lines ?? []).filter { !words($0).isEmpty }.sorted { $0.start < $1.start }
        guard !lines.isEmpty else { return chart() }
        guard lines.contains(where: { !$0.words.isEmpty }) else {
            // pasted lyrics are spread evenly over the song, so their timing can't place chords
            return [.note("These lyrics have no timing, so chords aren't placed over the words. The chords follow, bar by bar.")]
                + lines.flatMap { wrap(words($0).map(\.text), []) } + chart()
        }

        let names = chords.map { ChordTheory.label(root: $0.root, quality: $0.quality, transpose: o.transpose, level: o.level, capo: o.capo, flats: o.flats) }
        func playing(_ t: Double) -> Int? {
            guard let i = chords.lastIndex(where: { $0.start <= t }), chords[i].end > t else { return nil }
            return i
        }
        let section = lines.map { l in secs.lastIndex { $0.start - 0.05 <= l.start } ?? 0 }
        var out: [Row] = []
        for (si, sec) in secs.enumerated() {
            let mine = lines.indices.filter { section[$0] == si }.map { lines[$0] }
            let secBars = bars.filter { ChordChart.owns(sec, $0.start) }
            guard !mine.isEmpty else {
                if !secBars.isEmpty { out += [.heading(sec.label)] + barRows(secBars) }
                continue
            }
            // whole bars no line is sung over: before the first line, between lines, after the last
            var gapBars = Array(repeating: [Bar](), count: mine.count + 1)
            for b in secBars {
                if b.end <= mine[0].start + 0.1 { gapBars[0].append(b) }
                else if b.start >= mine[mine.count - 1].end - 0.1 { gapBars[mine.count].append(b) }
                else if let k = (1..<mine.count).first(where: { b.start >= mine[$0 - 1].end - 0.1 && b.end <= mine[$0].start + 0.1 }) {
                    gapBars[k].append(b)
                }
            }
            let covered = gapBars.joined()
            // every chord change lands on one line: over its word, at the start of the next line
            // when it is still playing there, or else after the line before it
            var marks = Array(repeating: [Mark](), count: mine.count)
            for (i, c) in chords.enumerated() where ChordChart.owns(sec, c.start) && !covered.contains(where: { $0.start <= c.start && c.start < $0.end }) {
                if let k = mine.firstIndex(where: { $0.start <= c.start && c.start < $0.end }) {
                    marks[k].append((c.start, names[i], false, i))
                    continue
                }
                guard c.root != nil else { continue } // silence between lines needs no "N.C."
                let next = mine.firstIndex { $0.start > c.start }, prev = mine.lastIndex { $0.end <= c.start }
                if let n = next, playing(mine[n].start) == i || prev == nil { marks[n].append((c.start, names[i], true, i)) }
                else if let p = prev { marks[p].append((c.start, names[i], false, i)) }
            }
            // a section, and a line after bars, restate the chord they start on
            for k in mine.indices where k == 0 || !gapBars[k].isEmpty {
                if let i = playing(mine[k].start), !marks[k].contains(where: { $0.index == i }) {
                    marks[k].append((chords[i].start, names[i], true, i))
                }
            }

            out.append(.heading(sec.label))
            var last: String? = nil
            for (k, line) in mine.enumerated() {
                if !gapBars[k].isEmpty { out += barRows(gapBars[k]); last = nil }
                let ws = words(line)
                var cols: [Int] = [], c = 0
                for w in ws { cols.append(c); c += w.text.count + 1 }
                var placed: [(col: Int, label: String)] = []
                for m in marks[k].sorted(by: { $0.t < $1.t }) where m.label != last {
                    let target: Int
                    if m.atStart { target = 0 }
                    else if m.t >= line.end { target = c } // after the last word
                    else { target = cols[ws.indices.min { abs(ws[$0].start - m.t) < abs(ws[$1].start - m.t) }!] }
                    placed.append((max(target, placed.last.map { $0.col + $0.label.count + 1 } ?? 0), m.label))
                    last = m.label
                }
                out += wrap(ws.map(\.text), placed)
            }
            if !gapBars[mine.count].isEmpty { out += barRows(gapBars[mine.count]) }
        }
        return out
    }

    /// A line's words with when each is sung. A line edited by hand has lost its word times,
    /// so its words are spread over the line's time by their place in it.
    static func words(_ l: LyricLine) -> [(start: Double, text: String)] {
        let timed = l.words.map { ($0.start, $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.1.isEmpty }
        if !timed.isEmpty { return timed }
        let parts = l.text.split(whereSeparator: \.isWhitespace).map(String.init)
        let total = Double(max(1, parts.reduce(-1) { $0 + $1.count + 1 }))
        var col = 0
        return parts.map { p in
            defer { col += p.count + 1 }
            return (l.start + (l.end - l.start) * Double(col) / total, p)
        }
    }

    /// Splits a line at word breaks to fit `width`, taking each chord along with the word under it.
    static func wrap(_ words: [String], _ placed: [(col: Int, label: String)]) -> [Row] {
        var cols: [Int] = [], c = 0
        for w in words { cols.append(c); c += w.count + 1 }
        var ranges: [Range<Int>] = [], s = 0
        for i in words.indices where i > s && cols[i] + words[i].count - cols[s] > width { ranges.append(s..<i); s = i }
        if s < words.count { ranges.append(s..<words.count) }
        return ranges.enumerated().map { r, range in
            let base = cols[range.lowerBound], end = r + 1 < ranges.count ? cols[range.upperBound] : Int.max
            var chordLine = ""
            for p in placed where p.col >= base && p.col < end {
                chordLine += String(repeating: " ", count: max(0, p.col - base - chordLine.count)) + p.label
            }
            return .lyric(chords: chordLine, words: words[range].joined(separator: " "))
        }
    }

    /// Each chord the song uses, once, in order of first use. Piano ignores the capo.
    static func diagramChords(_ chords: [ChordSpan], options o: ChordChart.Options) -> [DiagramChord] {
        let capo = o.instrument == "piano" ? 0 : o.capo
        var seen = Set<String>(), out: [DiagramChord] = []
        for c in chords {
            guard let r = c.root, let q = c.quality else { continue }
            let label = ChordTheory.label(root: r, quality: q, transpose: o.transpose, level: o.level, capo: capo, flats: o.flats)
            guard seen.insert(label).inserted else { continue }
            out.append(DiagramChord(label: label, shapeRoot: ((r + o.transpose - capo) % 12 + 12) % 12,
                                    soundingRoot: ((r + o.transpose) % 12 + 12) % 12, quality: ChordTheory.simplify(q, o.level)))
        }
        return out
    }

    /// Fills pages in order up to `budget`; a heading never ends a page, it moves to the next with what follows it.
    static func paginate(_ heights: [CGFloat], budget: CGFloat, headings: Set<Int> = []) -> [Range<Int>] {
        var pages: [Range<Int>] = [], start = 0, used: CGFloat = 0
        for (i, h) in heights.enumerated() {
            if used + h > budget && i > start {
                let cut = headings.contains(i - 1) && i - 1 > start ? i - 1 : i
                pages.append(start..<cut)
                start = cut
                used = heights[cut..<i].reduce(0, +)
            }
            used += h
        }
        if start < heights.count { pages.append(start..<heights.count) }
        return pages
    }
}

// MARK: PDF pages

extension ChordChart {
    /// The chart, bar by bar, then a page of the song's chord diagrams.
    @MainActor
    static func chartPDF(title: String, analysis a: Analysis, chords: [ChordSpan], options o: Options, settings: GuitarSettings) -> Data {
        SheetPDF.render(SheetPDF.rowPages(ChordSheet.rows(a, lyrics: nil, chords: chords, options: o), kind: "Chord chart")
                        + SheetPDF.diagramPages(chords, options: o, settings: settings),
                        title: title, meta: meta(a, o))
    }

    /// Lyrics with the chords over them, a page of the song's chord diagrams, and the scales that suit its key.
    @MainActor
    static func reportPDF(title: String, analysis a: Analysis, chords: [ChordSpan], lyrics: Lyrics?, options o: Options,
                          settings: GuitarSettings) -> Data {
        let sung = (lyrics?.lines ?? []).contains { !ChordSheet.words($0).isEmpty }
        let rows = (sung ? [] : [ChordSheet.Row.note("This song has no lyrics yet. Transcribe or paste them in the Lyrics tab to see them here with the chords.")])
            + ChordSheet.rows(a, lyrics: lyrics, chords: chords, options: o)
        return SheetPDF.render(SheetPDF.rowPages(rows, kind: sung ? "Lyrics and chords" : "Chord chart")
                        + SheetPDF.diagramPages(chords, options: o, settings: settings)
                        + SheetPDF.scalePages(a, chords: chords, options: o, settings: settings),
                        title: title, meta: meta(a, o))
    }
}

/// One letter-size template for every exported page: the song's title and details on top,
/// the page's subject on the right, the page number at the foot. Only the song's own details change.
@MainActor
enum SheetPDF {
    typealias Page = (kind: String, content: AnyView)
    static let size = CGSize(width: 612, height: 792)
    static let inner: CGFloat = 504 // width between the margins
    static let budget: CGFloat = 590 // height for the page's content
    static let chordInk = Color(red: 0.04, green: 0.33, blue: 0.75)
    static func mono(_ weight: Font.Weight = .regular) -> Font { .system(size: 11, weight: weight, design: .monospaced) }

    static func render(_ pages: [Page], title: String, meta: String) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        // paper is white whatever the app's appearance
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            for (n, page) in pages.enumerated() {
                ImageRenderer(content: Sheet(title: title, meta: meta, kind: page.kind, number: n + 1, count: pages.count, content: page.content))
                    .render { _, draw in
                        ctx.beginPDFPage(nil)
                        draw(ctx)
                        ctx.endPDFPage()
                    }
            }
        }
        ctx.closePDF()
        return data as Data
    }

    static func height(_ r: ChordSheet.Row) -> CGFloat {
        switch r {
        case .heading: 28
        case .lyric: 32
        case .bars: 18
        case .note: 30
        }
    }

    static func rowPages(_ rows: [ChordSheet.Row], kind: String) -> [Page] {
        let headings = Set(rows.indices.filter { if case .heading = rows[$0] { return true }; return false })
        return ChordSheet.paginate(rows.map(height), budget: budget, headings: headings).map { range in
            (kind, AnyView(VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(range), id: \.self) { i in row(rows[i]).frame(height: height(rows[i]), alignment: .topLeading) }
            }))
        }
    }

    @ViewBuilder static func row(_ r: ChordSheet.Row) -> some View {
        switch r {
        case .heading(let s):
            Text(s).font(.system(size: 12, weight: .bold)).padding(.top, 10)
        case .lyric(let chords, let words):
            VStack(alignment: .leading, spacing: 2) {
                Text(chords).font(mono(.bold)).foregroundStyle(chordInk).frame(height: 13, alignment: .leading)
                Text(words).font(mono()).frame(height: 13, alignment: .leading)
            }
            .lineLimit(1).fixedSize()
        case .bars(let s):
            Text(s).font(mono()).lineLimit(1).fixedSize()
        case .note(let s):
            Text(s).font(.system(size: 10).italic()).foregroundStyle(.gray)
        }
    }

    static func diagramPages(_ chords: [ChordSpan], options o: ChordChart.Options, settings: GuitarSettings) -> [Page] {
        let list = ChordSheet.diagramChords(chords, options: o)
        guard !list.isEmpty else { return [] }
        let name = o.instrument == "bass" ? "Bass, \(settings.bassStrings) strings" : o.instrument.capitalized
        let cell: CGSize = switch o.instrument {
        case "piano": CGSize(width: 168, height: 96)
        case "bass": CGSize(width: settings.bassStrings == 5 ? 84 : 72, height: 132)
        case "ukulele": CGSize(width: 84, height: 132)
        default: CGSize(width: 100, height: 132)
        }
        let perRow = max(1, Int(inner / cell.width))
        let rows = stride(from: 0, to: list.count, by: perRow).map { Array(list[$0..<min($0 + perRow, list.count)]) }
        return ChordSheet.paginate(rows.map { _ in cell.height }, budget: budget).map { range in
            ("Chord diagrams · \(name)", AnyView(VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(range), id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(rows[r], id: \.self) { c in
                            VStack(spacing: 4) {
                                Text(c.label).font(.system(size: 12, weight: .bold))
                                ChordDiagram(instrument: o.instrument, root: c.shapeRoot, soundingRoot: c.soundingRoot,
                                             quality: c.quality, bassStrings: settings.bassStrings)
                            }
                            .frame(width: cell.width, height: cell.height, alignment: .top)
                        }
                    }
                }
            }))
        }
    }

    static func scalePages(_ a: Analysis, chords: [ChordSpan], options o: ChordChart.Options, settings: GuitarSettings) -> [Page] {
        let shift = ((o.transpose % 12) + 12) % 12 // follows Key Up / Key Down, like the Scales strip
        let root = (a.key.root + shift) % 12
        let notes = Set(GuitarModel.songNotes(chords).map { ($0 + shift) % 12 })
        let list = Guitar.suggestedScales(root: root, minor: a.key.mode != "major", songNotes: notes)
        let bass = settings.instrument == .bass
        let tuning = bass ? Guitar.bassTuning(strings: settings.bassStrings) : settings.tuning
        let kind = "Scales for \(ChordChart.keyName(a.key, transpose: o.transpose, flats: o.flats)) · "
            + (bass ? "Bass, \(settings.bassStrings) strings" : "Guitar")
        let block: CGFloat = 192
        return ChordSheet.paginate(list.map { _ in block }, budget: budget).map { range in
            (kind, AnyView(VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(range), id: \.self) { i in
                    let pick = list[i]
                    let pcs = pick.scale.degrees.map { (pick.root + Guitar.semitones($0)) % 12 }
                    let names = Guitar.spell(root: pick.root, degrees: pick.scale.degrees)
                    let outside = pick.outside.compactMap { pc in pcs.firstIndex(of: pc).map { names[$0] } }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(names[0]) \(pick.scale.name)").font(.system(size: 13, weight: .bold))
                        Text("\(names.joined(separator: " · "))   \(pick.why)").font(.system(size: 10)).foregroundStyle(.gray)
                        if !notes.isEmpty {
                            Text(outside.isEmpty ? "Every note is in the song's chords" : "Not in the song's chords: \(outside.joined(separator: ", "))")
                                .font(.system(size: 10)).foregroundStyle(.gray)
                        }
                        FretboardView(tuning: tuning, frets: settings.frets, leftHanded: settings.leftHanded,
                                      dots: dots(Guitar.wholeNeck(root: pick.root, degrees: pick.scale.degrees, tuning: tuning, frets: settings.frets),
                                                 root: pick.root, degrees: pick.scale.degrees, tuning: tuning, labels: settings.labels),
                                      ink: .black, summary: "\(names[0]) \(pick.scale.name)")
                            .frame(width: inner, height: 126)
                    }
                    .frame(height: block, alignment: .topLeading)
                }
            }))
        }
    }
}

/// The page itself.
private struct Sheet: View {
    let title: String, meta: String, kind: String, number: Int, count: Int
    let content: AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
                Spacer(minLength: 16)
                Text(kind).font(.system(size: 10, weight: .semibold)).foregroundStyle(.gray).lineLimit(1)
            }
            Text(meta).font(.system(size: 11)).foregroundStyle(.gray).padding(.top, 3)
            Rectangle().fill(Color.gray.opacity(0.5)).frame(height: 0.5).padding(.top, 10).padding(.bottom, 6)
            content.frame(width: SheetPDF.inner, height: SheetPDF.budget, alignment: .topLeading)
            Spacer(minLength: 0)
            Rectangle().fill(Color.gray.opacity(0.5)).frame(height: 0.5)
            HStack {
                Text(ChordChart.footnote)
                Spacer()
                Text("Page \(number) of \(count)")
            }
            .font(.system(size: 8.5)).foregroundStyle(.gray).padding(.top, 6)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, (SheetPDF.size.width - SheetPDF.inner) / 2).padding(.vertical, 40)
        .frame(width: SheetPDF.size.width, height: SheetPDF.size.height)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}
