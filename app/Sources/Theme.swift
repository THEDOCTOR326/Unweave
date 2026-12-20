import AppKit
import SwiftUI

/// Colour roles, each with a light and a dark value. NSColor, so checks can resolve them in either mode.
enum Palette {
    static func srgb(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: 1)
    }

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> NSColor {
        let l = srgb(light), d = srgb(dark)
        return NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l }
    }

    /// The sRGB components a colour has in light or dark mode.
    static func rgb(_ c: NSColor, dark: Bool) -> (Double, Double, Double) {
        var out = (0.0, 0.0, 0.0)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            if let s = c.usingColorSpace(.sRGB) { out = (Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent)) }
        }
        return out
    }

    static let bg = adaptive(0xFFFFFF, 0x1E1E1E)
    static let surface = adaptive(0xF7F7F9, 0x262628)
    static let raised = adaptive(0xE8E8ED, 0x3A3A3C)
    static let border = adaptive(0xE2E2E7, 0x38383A)
    static let borderInput = adaptive(0xC7C7CC, 0x636366)
    static let text = adaptive(0x1D1D1F, 0xF5F5F7)
    static let muted = adaptive(0x636366, 0xAEAEB2)
    static let accent = NSColor.controlAccentColor
    /// Black or white, whichever reads better on the Mac's accent colour (a yellow accent gets black).
    static let onAccent = NSColor(name: nil) { appearance in
        var darkText = false
        appearance.performAsCurrentDrawingAppearance {
            if let s = NSColor.controlAccentColor.usingColorSpace(.sRGB) {
                darkText = Contrast.darkTextReadsBetter(on: (Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent)))
            }
        }
        return darkText ? .black : .white
    }
    /// The accent for words: deepened (light) or lightened (dark) just enough to read on panels, whatever accent the Mac uses.
    static let accentText = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        var a = (0.0, 0.48, 1.0)
        appearance.performAsCurrentDrawingAppearance {
            if let s = NSColor.controlAccentColor.usingColorSpace(.sRGB) { a = (Double(s.redComponent), Double(s.greenComponent), Double(s.blueComponent)) }
        }
        let c = readableText(a, on: rgb(surface, dark: dark), dark: dark)
        return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }

    /// Mixes a colour toward black (light mode) or white (dark mode) in 5% steps until it reads at 4.5:1 on `bg`.
    static func readableText(_ c: (Double, Double, Double), on bg: (Double, Double, Double), dark: Bool) -> (Double, Double, Double) {
        let t = dark ? 1.0 : 0.0
        var out = c
        for step in 0...20 {
            let k = Double(step) / 20
            out = (c.0 + (t - c.0) * k, c.1 + (t - c.1) * k, c.2 + (t - c.2) * k)
            if Contrast.ratio(out, bg) >= 4.5 { break }
        }
        return out
    }

    // Fretboard notes: the root never follows the accent, so it can't be mistaken for a third.
    static let fretRoot = adaptive(0xE8503A, 0xFF6A4D)
    static let fretThird = adaptive(0x1E7CF0, 0x5AB8FF)
    static let fretFifth = adaptive(0x1FA45A, 0x5FD08A)
    static let fretSeventh = adaptive(0x8E5BE8, 0xB39CFF)
    static let fretOther = adaptive(0xA08C72, 0xD8C8B4)
    static let fretExtra = [adaptive(0xC99700, 0xFFD166), adaptive(0xE0457B, 0xFF6F91), adaptive(0x1A9E93, 0x4FD1C5)]

    // Apple's red and green are too pale for words on white; these are the same hues, deep enough to read.
    static let danger = adaptive(0xD70015, 0xFF6961)
    static let success = adaptive(0x1F7A35, 0x30D158)
    static let solo = NSColor.systemYellow
}

/// WCAG contrast on sRGB components (0...1).
enum Contrast {
    static func luminance(_ c: (Double, Double, Double)) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2)
    }

    static func ratio(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// White, as on Apple's own buttons, unless it falls below 3:1 (WCAG's level for bold text) on this fill.
    static func darkTextReadsBetter(on fill: (Double, Double, Double)) -> Bool {
        ratio((1, 1, 1), fill) < 3
    }
}

/// The Light / Dark / Match Mac choice in Settings, applied to every window.
enum Appearance: String, CaseIterable, Identifiable {
    case light, dark, system
    static let key = "appearance"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "Match Mac"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        case .system: return nil
        }
    }

    static var saved: Appearance { Appearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .light }

    func apply() { NSApp.appearance = nsAppearance }
}

/// Unweave's colours, by role. Each follows the Light / Dark choice.
enum Theme {
    static func hex(_ h: UInt32) -> Color {
        Color(red: Double((h >> 16) & 0xff) / 255, green: Double((h >> 8) & 0xff) / 255, blue: Double(h & 0xff) / 255)
    }

    static let bg = Color(nsColor: Palette.bg)
    static let surface = Color(nsColor: Palette.surface)
    static let raised = Color(nsColor: Palette.raised)
    static let border = Color(nsColor: Palette.border)
    static let borderInput = Color(nsColor: Palette.borderInput)
    static let text = Color(nsColor: Palette.text)
    static let muted = Color(nsColor: Palette.muted)
    static let accent = Color(nsColor: Palette.accent)
    static let onAccent = Color(nsColor: Palette.onAccent)
    static let accentText = Color(nsColor: Palette.accentText)
    static let danger = Color(nsColor: Palette.danger)
    static let success = Color(nsColor: Palette.success)
    static let solo = Color(nsColor: Palette.solo)

    static func stemColor(_ k: StemKind) -> Color { stemColors[k] ?? muted }

    /// Each part's colour (light, dark): Apple's system colours on white, a little brighter on dark.
    private static let stemColors: [StemKind: Color] = Dictionary(uniqueKeysWithValues: StemKind.allCases.map { k in
        let (l, d): (UInt32, UInt32)
        switch k {
        case .original: (l, d) = (0x8E8E93, 0xE6DDD2)
        case .vocals: (l, d) = (0xFF2D55, 0xFF6F91)
        case .leadVocals: (l, d) = (0xFF5577, 0xFF8FA8)
        case .backingVocals: (l, d) = (0xD63384, 0xE0569A)
        case .maleVocals: (l, d) = (0x7D5BE6, 0xB39CFF)
        case .femaleVocals: (l, d) = (0xF05FA8, 0xFF9ECF)
        case .instrumental: (l, d) = (0xA2845E, 0xC9B8A6)
        case .drums: (l, d) = (0xFF9500, 0xFFB340)
        case .kick: (l, d) = (0xF08300, 0xFFA020)
        case .snare: (l, d) = (0xE6A100, 0xFFC861)
        case .toms: (l, d) = (0xD9822B, 0xE8963A)
        case .hihat: (l, d) = (0xD4B000, 0xFFE08A)
        case .cymbals: (l, d) = (0xC9A400, 0xF5D06A)
        case .drumsRest: (l, d) = (0xB9853F, 0xD9A05B)
        case .bass: (l, d) = (0xAF52DE, 0xBF5AF2)
        case .guitar: (l, d) = (0x34C759, 0x5FD08A)
        case .piano: (l, d) = (0x30B0C7, 0x40C8E0)
        case .winds: (l, d) = (0x00A69C, 0x4FD1C5)
        case .other: (l, d) = (0x8E8E93, 0xB0B0B8)
        }
        return (k, Color(nsColor: Palette.adaptive(l, d)))
    })

    static func time(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let s = Int(t.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func timePrecise(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00.0" }
        let s = Int(t)
        return String(format: "%d:%02d.%d", s / 60, s % 60, Int((t - Double(s)) * 10))
    }
}

struct PillButtonStyle: ButtonStyle {
    var on: Bool = false
    var tint: Color = Theme.accent
    var onText: Color = Theme.onAccent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? tint : Theme.raised))
            .foregroundStyle(on ? onText : Theme.text)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent))
            .foregroundStyle(Theme.onAccent)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
