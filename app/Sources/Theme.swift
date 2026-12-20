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
    static let danger = NSColor.systemRed
    static let success = NSColor.systemGreen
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
    static let danger = Color(nsColor: Palette.danger)
    static let success = Color(nsColor: Palette.success)
    static let solo = Color(nsColor: Palette.solo)

    static func stemColor(_ k: StemKind) -> Color {
        switch k {
        case .original: return hex(0xe6ddd2)
        case .vocals: return hex(0xff6f91)
        case .leadVocals: return hex(0xff8fa8)
        case .backingVocals: return hex(0xe0569a)
        case .maleVocals: return hex(0xb39cff)
        case .femaleVocals: return hex(0xff9ecf)
        case .instrumental: return hex(0xc9b8a6)
        case .drums: return hex(0xffb340)
        case .kick: return hex(0xffa020)
        case .snare: return hex(0xffc861)
        case .toms: return hex(0xe8963a)
        case .hihat: return hex(0xffe08a)
        case .cymbals: return hex(0xf5d06a)
        case .drumsRest: return hex(0xd9a05b)
        case .bass: return hex(0x8c7bff)
        case .guitar: return hex(0x5fd08a)
        case .piano: return hex(0x5ab8ff)
        case .winds: return hex(0x4fd1c5)
        case .other: return hex(0xb0b0b8)
        }
    }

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
