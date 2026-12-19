import AppKit
import UniformTypeIdentifiers

/// A bar-by-bar chord chart of the whole song, grouped by section, in the key, capo and chord
/// style the player has chosen. Saved as plain text or a printable PDF.
enum ChordChart {
    struct Options {
        var transpose = 0
        var capo = 0
        var level = ChordLevel.full
        var flats = false
        var barsPerLine = 4
    }

    static func text(title: String, analysis a: Analysis, chords: [ChordSpan], options o: Options) -> String {
        var out: [String] = [title]
        var meta = "Key: " + keyName(a.key, transpose: o.transpose, flats: o.flats)
        meta += " · \(Int(a.bpm.rounded())) BPM · \(a.beatsPerBar)/4"
        if o.transpose != 0 { meta += " · transposed \(o.transpose > 0 ? "+" : "")\(o.transpose)" }
        if o.capo > 0 { meta += " · capo \(o.capo) (shapes shown)" }
        out.append(meta)
        out.append("")

        let bars = barChords(a, chords: chords, options: o)
        let sections = a.sections.isEmpty ? [SectionSpan(start: 0, end: a.duration, label: "Song")] : a.sections
        for sec in sections {
            let inSec = bars.filter { $0.start >= sec.start - 0.05 && $0.start < sec.end - 0.05 }
            guard !inSec.isEmpty else { continue }
            out.append("[\(sec.label)]")
            let width = max(6, (inSec.map(\.label.count).max() ?? 4) + 2)
            for row in stride(from: 0, to: inSec.count, by: o.barsPerLine) {
                let cells = inSec[row..<min(row + o.barsPerLine, inSec.count)].map { " " + $0.label.padding(toLength: width - 1, withPad: " ", startingAt: 0) }
                out.append("|" + cells.joined(separator: "|") + "|")
            }
            out.append("")
        }
        out.append("Made with Unweave. Chords are detected from the recording; check them by ear.")
        return out.joined(separator: "\n")
    }

    /// One label per bar: the chord that fills the bar, or the two that split it ("C  G").
    static func barChords(_ a: Analysis, chords: [ChordSpan], options o: Options) -> [(start: Double, label: String)] {
        var edges = a.downbeats.filter { $0 < a.duration }
        guard !edges.isEmpty else { return [] }
        edges.append(a.duration)
        let bar = a.downbeats.count > 1 ? zip(a.downbeats.dropFirst(), a.downbeats).map { $0 - $1 }.sorted()[(a.downbeats.count - 1) / 2] : 2
        var result: [(Double, String)] = []
        for i in 0..<(edges.count - 1) {
            let b0 = edges[i], b1 = edges[i + 1]
            // the ring-out after the last downbeat is not a bar
            guard b1 - b0 > 0.2, !(i == edges.count - 2 && b1 - b0 < 0.5 * bar) else { continue }
            var parts: [(String, Double)] = []
            for c in chords where c.end > b0 && c.start < b1 {
                let share = (min(c.end, b1) - max(c.start, b0)) / (b1 - b0)
                guard share >= 0.2 else { continue }
                let name = ChordTheory.label(root: c.root, quality: c.quality, transpose: o.transpose, level: o.level, capo: o.capo, flats: o.flats)
                if parts.last?.0 == name { parts[parts.count - 1].1 += share } else { parts.append((name, share)) }
            }
            let label: String
            if parts.isEmpty { label = "N.C." }
            else if let main = parts.first(where: { $0.1 >= 0.75 }) { label = main.0 }
            else { label = parts.prefix(2).map(\.0).joined(separator: "  ") }
            result.append((b0, label))
        }
        return result
    }

    // MARK: MusicXML (opens in notation apps and chart apps that import MusicXML)

    /// Chord changes inside each bar, placed on the nearest beat.
    static func barHarmony(_ a: Analysis, chords: [ChordSpan], options o: Options)
        -> [(start: Double, changes: [(beat: Int, root: Int?, quality: String?)])] {
        var edges = a.downbeats.filter { $0 < a.duration }
        guard !edges.isEmpty else { return [] }
        edges.append(a.duration)
        let beats = max(1, a.beatsPerBar)
        let bar = a.downbeats.count > 1 ? zip(a.downbeats.dropFirst(), a.downbeats).map { $0 - $1 }.sorted()[(a.downbeats.count - 1) / 2] : 2
        var out: [(Double, [(Int, Int?, String?)])] = []
        for i in 0..<(edges.count - 1) {
            let b0 = edges[i], b1 = edges[i + 1]
            guard b1 - b0 > 0.2, !(i == edges.count - 2 && b1 - b0 < 0.5 * bar) else { continue }
            var changes: [(Int, Int?, String?)] = []
            for c in chords where c.end > b0 && c.start < b1 {
                let share = (min(c.end, b1) - max(c.start, b0)) / (b1 - b0)
                guard share >= 0.2 || c.start <= b0 else { continue }
                let root = c.root.map { (($0 + o.transpose) % 12 + 12) % 12 }
                let quality = c.quality.map { ChordTheory.simplify($0, o.level) }
                let beat = min(beats - 1, max(0, Int(((max(c.start, b0) - b0) / (b1 - b0) * Double(beats)).rounded())))
                if let last = changes.last, last.1 == root, last.2 == quality { continue }
                if let last = changes.last, last.0 == beat { changes[changes.count - 1] = (beat, root, quality) } else { changes.append((beat, root, quality)) }
            }
            if changes.isEmpty { changes = [(0, nil, nil)] }
            changes[0].0 = 0
            out.append((b0, changes))
        }
        return out.map { (start: $0.0, changes: $0.1.map { (beat: $0.0, root: $0.1, quality: $0.2) }) }
    }

    static func musicXML(title: String, analysis a: Analysis, chords: [ChordSpan], options o: Options) -> String {
        let kinds = ["maj": "major", "min": "minor", "7": "dominant", "maj7": "major-seventh", "m7": "minor-seventh",
                     "dim": "diminished", "sus4": "suspended-fourth", "sus2": "suspended-second", "aug": "augmented"]
        let names = o.flats ? ChordTheory.flats : ChordTheory.sharps
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        func harmony(_ root: Int?, _ quality: String?) -> String {
            guard let r = root, let q = quality else {
                return "<harmony><root><root-step>C</root-step></root><kind text=\"N.C.\">none</kind></harmony>"
            }
            let n = names[r]
            let alter = n.count > 1 ? (n.hasSuffix("#") ? "<root-alter>1</root-alter>" : "<root-alter>-1</root-alter>") : ""
            return "<harmony><root><root-step>\(n.prefix(1))</root-step>\(alter)</root><kind text=\"\(esc(ChordTheory.suffix[q] ?? ""))\">\(kinds[q] ?? "major")</kind></harmony>"
        }
        func rests(_ length: Int) -> String {
            var left = length, out = ""
            while left > 0 {
                let (d, type, dot) = left >= 4 ? (4, "whole", false) : left == 3 ? (3, "half", true) : left == 2 ? (2, "half", false) : (1, "quarter", false)
                out += "<note><rest/><duration>\(d)</duration><type>\(type)</type>\(dot ? "<dot/>" : "")</note>"
                left -= d
            }
            return out
        }
        // key signature: count of sharps (+) or flats (-) of the major key, or of the relative major
        let tonic = ((a.key.root + o.transpose) % 12 + 12) % 12
        let major = a.key.mode == "major" ? tonic : (tonic + 3) % 12
        let sharpFifths = [0, 7, 2, 9, 4, 11, 6, 1, 8, 3, 10, 5] // pitch class of the key with i sharps
        var fifths = sharpFifths.firstIndex(of: major) ?? 0
        if fifths > 6 || (fifths == 6 && o.flats) { fifths -= 12 }

        let beats = max(1, a.beatsPerBar)
        let bars = barHarmony(a, chords: chords, options: o)
        let sections = a.sections
        var measures: [String] = []
        var lastSection: Int? = nil
        for (i, bar) in bars.enumerated() {
            var m = "<measure number=\"\(i + 1)\">"
            if i == 0 {
                m += "<attributes><divisions>1</divisions><key><fifths>\(fifths)</fifths><mode>\(a.key.mode == "major" ? "major" : "minor")</mode></key>"
                m += "<time><beats>\(beats)</beats><beat-type>4</beat-type></time><clef><sign>G</sign><line>2</line></clef></attributes>"
                let bpm = Int(a.bpm.rounded())
                m += "<direction placement=\"above\"><direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>\(bpm)</per-minute></metronome></direction-type><sound tempo=\"\(bpm)\"/></direction>"
            }
            if let si = sections.lastIndex(where: { $0.start <= bar.start + 0.05 }), si != lastSection {
                lastSection = si
                m += "<direction placement=\"above\"><direction-type><rehearsal>\(esc(sections[si].label))</rehearsal></direction-type></direction>"
            }
            if bar.changes.count == 1 {
                m += harmony(bar.changes[0].root, bar.changes[0].quality)
                m += "<note><rest measure=\"yes\"/><duration>\(beats)</duration></note>"
            } else {
                for (j, c) in bar.changes.enumerated() {
                    let next = j + 1 < bar.changes.count ? bar.changes[j + 1].beat : beats
                    m += harmony(c.root, c.quality) + rests(next - c.beat)
                }
            }
            if i == bars.count - 1 { m += "<barline location=\"right\"><bar-style>light-heavy</bar-style></barline>" }
            measures.append(m + "</measure>")
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
        <score-partwise version="4.0">
        <work><work-title>\(esc(title))</work-title></work>
        <identification><encoding><software>Unweave</software></encoding></identification>
        <part-list><score-part id="P1"><part-name>Chords</part-name></score-part></part-list>
        <part id="P1">
        \(measures.joined(separator: "\n"))
        </part>
        </score-partwise>

        """
    }

    static func keyName(_ k: KeyInfo, transpose: Int, flats: Bool) -> String {
        let names = flats ? ChordTheory.flats : ChordTheory.sharps
        return names[((k.root + transpose) % 12 + 12) % 12] + (k.mode == "major" ? " major" : " minor")
    }

    /// Letter-size PDF pages of the chart in a monospaced font.
    static func pdf(_ chart: String) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let margin: CGFloat = 54
        let data = NSMutableData()
        var box = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let body = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        let titleFont = NSFont.systemFont(ofSize: 18, weight: .bold)
        let lines = chart.components(separatedBy: "\n")
        var y = page.height - margin
        func newPage() {
            ctx.beginPDFPage(nil)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            y = page.height - margin
        }
        newPage()
        for (i, line) in lines.enumerated() {
            let font = i == 0 ? titleFont : (line.hasPrefix("[") ? bold : body)
            let h = font.ascender - font.descender + (i == 0 ? 8 : 4)
            if y - h < margin { ctx.endPDFPage(); newPage() }
            y -= h
            NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: margin, y: y))
        }
        ctx.endPDFPage()
        ctx.closePDF()
        NSGraphicsContext.current = nil
        return data as Data
    }

    @MainActor
    static func save(title: String, analysis: Analysis, chords: [ChordSpan], options: Options, model: AppModel) {
        let panel = NSSavePanel()
        panel.title = "Save chord chart"
        panel.nameFieldStringValue = "\(title) (chords)"
        let format = NSPopUpButton(frame: .zero, pullsDown: false)
        format.addItems(withTitles: ["PDF", "Plain text", "MusicXML"])
        format.target = FormatSwitcher.shared
        format.action = #selector(FormatSwitcher.changed(_:))
        FormatSwitcher.shared.panel = panel
        let label = NSTextField(labelWithString: "Format:")
        let row = NSStackView(views: [label, format])
        row.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = row
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let chart = text(title: title, analysis: analysis, chords: chords, options: options)
        do {
            if ["musicxml", "xml"].contains(url.pathExtension.lowercased()) {
                // notation and chart apps want the chords as they sound, so the capo is left out
                var sounding = options; sounding.capo = 0
                try musicXML(title: title, analysis: analysis, chords: chords, options: sounding)
                    .write(to: url, atomically: true, encoding: .utf8)
            } else if url.pathExtension.lowercased() == "pdf" {
                try pdf(chart).write(to: url, options: .atomic)
            } else {
                try chart.write(to: url, atomically: true, encoding: .utf8)
            }
            model.showToast("Chord chart saved.")
        } catch {
            model.showToast("Couldn't save the chart: \(error.localizedDescription)")
        }
    }
}

/// Swaps the save panel's file type when the format pop-up changes.
final class FormatSwitcher: NSObject {
    static let shared = FormatSwitcher()
    weak var panel: NSSavePanel?
    static let musicXMLType = UTType(filenameExtension: "musicxml", conformingTo: .xml) ?? .xml
    @objc func changed(_ sender: NSPopUpButton) {
        panel?.allowedContentTypes = [[.pdf], [.plainText], [Self.musicXMLType]][max(0, min(2, sender.indexOfSelectedItem))]
    }
}
