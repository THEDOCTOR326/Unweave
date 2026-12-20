import AppKit
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Library").font(.system(size: 24, weight: .bold))
                Spacer()
                TextField("Search songs", text: $model.search)
                    .textFieldStyle(.roundedBorder).frame(width: 220)
                Button { model.linkSheetOpen = true } label: { Label("From a link", systemImage: "link") }
                    .buttonStyle(.bordered).controlSize(.large)
                    .help("Add a song from a direct link to an audio or video file")
                Button { ImportPanel.run(model) } label: { Label("Add songs", systemImage: "plus") }
                    .buttonStyle(AccentButtonStyle())
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            Divider().overlay(Theme.border)
            if model.songs.isEmpty {
                EmptyLibrary()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(model.filteredSongs) { s in SongRow(song: s) }
                    }
                    .padding(16)
                }
            }
        }
    }
}

struct EmptyLibrary: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "waveform.path").font(.system(size: 54, weight: .light)).foregroundStyle(Theme.accent)
            Text("Drop a song here.").font(.system(size: 26, weight: .bold))
            Text("Any audio or video file. We'll pull it apart into parts you can play with:\nvocals, drums, bass, guitar, piano and more.")
                .multilineTextAlignment(.center).foregroundStyle(Theme.muted)
            Button("Choose files…") { ImportPanel.run(model) }.buttonStyle(AccentButtonStyle())
            Text("Unlimited. No account. Nothing is uploaded.").font(.caption).foregroundStyle(Theme.muted).padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

struct SongRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    @State private var hover = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Theme.raised).frame(width: 44, height: 44)
                Image(systemName: song.status == .failed ? "exclamationmark.triangle" : "waveform")
                    .foregroundStyle(song.status == .failed ? Theme.danger : Theme.accent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                HStack(spacing: 8) {
                    if !song.artist.isEmpty { Text(song.artist) }
                    Text(Theme.time(song.duration))
                    stemSummary
                }
                .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            status
            Menu {
                Button("Open") { model.open(song.id) }
                Button("Separate again…") { model.separationSheetFor = song.id }
                Button("Analyze again") { model.reanalyze(song.id) }
                    .disabled(song.status != .ready)
                Button("Rename…") { model.renameFor = song.id }
                if !model.setlists.isEmpty {
                    Menu("Add to Setlist") {
                        ForEach(model.setlists) { sl in
                            Button(sl.name) { model.updateSetlist(sl.id) { if !$0.songIDs.contains(song.id) { $0.songIDs.append(song.id) } } }
                        }
                    }
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Paths.songDir(song.id)]) }
                Divider()
                Button("Delete", role: .destructive) { model.delete(song.id) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).frame(width: 28)
                .help("More").accessibilityLabel("More for \(song.title)")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(hover ? Theme.raised : Theme.surface))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { if song.status != .importing { model.open(song.id) } }
    }

    @ViewBuilder var stemSummary: some View {
        let n = song.separation.leaves.count
        if n > 0 { Text("· \(n) parts") }
    }

    @ViewBuilder var status: some View {
        switch song.status {
        case .importing, .queued, .separating, .analyzing:
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Text(song.stage ?? "Working…").font(.system(size: 12, weight: .medium))
                    if let eta = model.etaText[song.id] { Text("· \(eta)").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                }
                ProgressView(value: song.progress).progressViewStyle(.linear).tint(Theme.accent).frame(width: 220)
            }
            Button { model.cancelJobs(for: song.id) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(Theme.muted).help("Cancel")
        case .failed:
            Text(song.error ?? "Couldn't split this one.").font(.caption).foregroundStyle(Theme.danger).lineLimit(2).frame(maxWidth: 260, alignment: .trailing)
            Button("Try again") { model.retry(song.id) }.buttonStyle(PillButtonStyle())
        case .cancelled:
            Text("Stopped").font(.caption).foregroundStyle(Theme.muted)
            Button("Resume") { model.retry(song.id) }.buttonStyle(PillButtonStyle())
        case .ready:
            if song.separation.leaves.isEmpty {
                Button("Unweave") { model.separationSheetFor = song.id }.buttonStyle(PillButtonStyle(on: true))
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
            }
        }
    }
}

struct SetlistView: View {
    @Environment(AppModel.self) private var model
    let setlistID: UUID

    var body: some View {
        if let sl = model.setlists.first(where: { $0.id == setlistID }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(sl.name).font(.system(size: 24, weight: .bold))
                    Spacer()
                    Text("\(sl.songIDs.count) songs").foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 24).padding(.vertical, 18)
                Divider().overlay(Theme.border)
                if sl.songIDs.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Text("No songs yet").font(.title3.weight(.semibold))
                        Text("Use a song's ••• menu in the Library and choose Add to Setlist.").foregroundStyle(Theme.muted)
                        Spacer()
                    }.frame(maxWidth: .infinity)
                } else {
                    List {
                        ForEach(Array(sl.songIDs.enumerated()), id: \.element) { i, sid in
                            if let s = model.song(sid) {
                                HStack {
                                    Text("\(i + 1)").foregroundStyle(Theme.muted).frame(width: 24)
                                    Text(s.title).font(.system(size: 14, weight: .medium))
                                    Spacer()
                                    Text(Theme.time(s.duration)).foregroundStyle(Theme.muted)
                                    Button("Play") { model.open(sid) }.buttonStyle(PillButtonStyle())
                                    Button { model.updateSetlist(setlistID) { $0.songIDs.removeAll { $0 == sid } } } label: {
                                        Image(systemName: "minus.circle")
                                    }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .onMove { from, to in model.updateSetlist(setlistID) { $0.songIDs.move(fromOffsets: from, toOffset: to) } }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }
    }
}
