import SwiftUI

struct SeparationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let songID: UUID

    @State private var presetID: String? = "four"
    @State private var custom: Set<StemKind> = Set(SeparationPreset.all[1].stems)
    @State private var vocalSplit = 0       // 0 none, 1 lead/backing, 2 male/female
    @State private var drumKit = false
    @State private var winds = false
    @State private var quality: SeparationQuality = .standard

    private var selection: [StemKind] {
        if let p = SeparationPreset.all.first(where: { $0.id == presetID }) { return p.stems }
        return Self.stems(vocalSplit: vocalSplit, custom: custom, drumKit: drumKit, winds: winds)
    }

    /// The parts a custom choice asks for.
    static func stems(vocalSplit: Int, custom: Set<StemKind>, drumKit: Bool, winds: Bool) -> [StemKind] {
        var out: [StemKind] = []
        switch vocalSplit {
        case 1: out += [.leadVocals, .backingVocals]
        case 2: out += [.maleVocals, .femaleVocals]
        default: out.append(.vocals)
        }
        for k in [StemKind.drums, .bass, .guitar, .piano] where custom.contains(k) {
            if k == .drums && drumKit { out += [.kick, .snare, .toms, .hihat, .cymbals, .drumsRest] } else { out.append(k) }
        }
        if winds { out.append(.winds) }
        out.append(.other)
        return out
    }

    /// The custom choice that asks for these parts (the reverse of `stems`), to show it again.
    static func customChoice(_ requested: [StemKind]) -> (vocalSplit: Int, custom: Set<StemKind>, drumKit: Bool, winds: Bool) {
        let r = Set(requested)
        let kit = r.contains(.kick)
        let custom = Set([StemKind.drums, .bass, .guitar, .piano].filter { r.contains($0) || ($0 == .drums && kit) })
        return (r.contains(.leadVocals) ? 1 : r.contains(.maleVocals) ? 2 : 0, custom, kit, r.contains(.winds))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What should we pull out?").font(.system(size: 22, weight: .bold))
                if let s = model.song(songID) { Text(s.title).foregroundStyle(Theme.muted) }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(SeparationPreset.all) { p in
                    presetCard(id: p.id, title: p.title, detail: p.detail, stems: p.stems)
                }
                presetCard(id: nil, title: "Custom", detail: "Pick every part yourself", stems: [])
            }

            if presetID == nil { customPicker }

            VStack(alignment: .leading, spacing: 8) {
                Text("Quality").font(.headline)
                Picker("", selection: $quality) {
                    ForEach(SeparationQuality.allCases) { q in Text(q.title).tag(q) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                Text(quality.detail + (quality == .hifi ? " First use downloads about 1 GB of models, once." : ""))
                    .font(.caption).foregroundStyle(Theme.muted)
            }

            HStack(spacing: 6) {
                ForEach(selection.sorted { $0.sortIndex < $1.sortIndex }, id: \.self) { k in
                    Text(k.title).font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(k.color.opacity(0.25)))
                        .foregroundStyle(Theme.text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Text("Runs on this Mac. Nothing is uploaded.").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                Button("Not now") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Unweave") {
                    model.startSeparation(songID, stems: selection, quality: quality)
                    dismiss()
                }
                .buttonStyle(AccentButtonStyle()).keyboardShortcut(.defaultAction)
                .disabled(!EngineClient.isConfigured)
            }
            if !EngineClient.isConfigured {
                HStack {
                    Text("The separation engine isn't set up yet.").font(.caption).foregroundStyle(Theme.danger)
                    Button("Set up engine") { model.setup.startBundled(); dismiss() }.controlSize(.small)
                }
            }
        }
        .padding(24)
        .frame(width: 600)
        .background(Theme.surface)
        .onAppear {
            if let s = model.song(songID), !s.separation.requested.isEmpty {
                quality = s.separation.quality
                if let p = SeparationPreset.all.first(where: { Set($0.stems) == Set(s.separation.requested) }) {
                    presetID = p.id
                } else {
                    presetID = nil
                    (vocalSplit, custom, drumKit, winds) = Self.customChoice(s.separation.requested)
                }
            }
        }
    }

    func presetCard(id: String?, title: String, detail: String, stems: [StemKind]) -> some View {
        let on = presetID == id
        return Button { presetID = id } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.accent : Theme.muted)
                }
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted)
                HStack(spacing: 3) {
                    ForEach(stems.prefix(13), id: \.self) { k in Circle().fill(k.color).frame(width: 7, height: 7) }
                }.frame(height: 8)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.accent.opacity(0.12) : Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    var customPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Voices").font(.subheadline.weight(.semibold))
                    Picker("", selection: $vocalSplit) {
                        Text("All vocals together").tag(0)
                        Text("Lead + backing").tag(1)
                        Text("Male + female").tag(2)
                    }.pickerStyle(.radioGroup).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Instruments").font(.subheadline.weight(.semibold))
                    ForEach([StemKind.drums, .bass, .guitar, .piano], id: \.self) { k in
                        Toggle(k.title, isOn: Binding(get: { custom.contains(k) }, set: { v in if v { custom.insert(k) } else { custom.remove(k) } }))
                    }
                    Toggle("Split the drum kit (kick, snare, toms, hi-hat, cymbals)", isOn: $drumKit)
                        .disabled(!custom.contains(.drums)).padding(.leading, 18)
                    Toggle("Winds (sax, flute, clarinet…)", isOn: $winds)
                }
            }
            Text("Everything not picked stays in “Other”, so all parts together always sound like the original.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised))
    }
}
