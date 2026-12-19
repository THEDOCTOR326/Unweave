import SwiftUI

/// Unweave design tokens (replica/design/tokens.json). Dark-first.
enum Theme {
    static func hex(_ h: UInt32) -> Color {
        Color(red: Double((h >> 16) & 0xff) / 255, green: Double((h >> 8) & 0xff) / 255, blue: Double(h & 0xff) / 255)
    }

    static let bg = hex(0x121214)
    static let surface = hex(0x1c1c21)
    static let raised = hex(0x26262c)
    static let border = hex(0x34343c)
    static let borderInput = hex(0x6e6e7a)
    static let text = hex(0xf3f1ed)
    static let muted = hex(0xa8a39c)
    static let accent = hex(0xff7a45)
    static let onAccent = hex(0x1a0e08)
    static let danger = hex(0xff6161)
    static let success = hex(0x4cc38a)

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
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? tint : Theme.raised))
            .foregroundStyle(on ? Theme.onAccent : Theme.text)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Color.clear : Theme.border, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct AccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent))
            .foregroundStyle(Theme.onAccent)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
