import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(GuitarModel.self) private var g
    @Environment(\.openWindow) private var openWindow
    @State private var dropTargeted = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if case .guitar = model.sidebar {
                    // Same spot as the Guitar window's "Back to Main Window".
                    GuitarDetail(section: g.section) { g.section = $0 }.toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button {
                                openWindow(id: "guitar")
                                model.sidebar = .library // Guitar moves out; an open song stays
                            } label: { Label("Open in New Window", systemImage: "macwindow.badge.plus") }
                            .labelStyle(.titleAndIcon)
                            .help("Move Guitar into its own window (⌥⇧⌘G)")
                        }
                    }
                } else if let id = model.openSongID, model.song(id) != nil {
                    PlayerView()
                } else {
                    switch model.sidebar {
                    case .setlist(let sid): SetlistView(setlistID: sid)
                    default: LibraryView()
                    }
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadURLs(providers) { model.importFiles($0) }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                    .background(Theme.accent.opacity(0.08))
                    .overlay(Label("Drop to add songs", systemImage: "tray.and.arrow.down.fill")
                        .font(.title2.weight(.semibold)).foregroundStyle(Theme.accentText))
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if model.setup.visible { EngineSetupView(setup: model.setup) }
        }
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(Theme.raised))
                    .overlay(Capsule().stroke(Theme.border))
                    .padding(.bottom, 90)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .sheet(item: Binding(get: { model.separationSheetFor.map { IDBox(id: $0) } },
                             set: { model.separationSheetFor = $0?.id })) { box in
            SeparationSheet(songID: box.id)
        }
        .sheet(isPresented: $model.exportSheetOpen) { ExportSheet() }
        .sheet(isPresented: $model.linkSheetOpen) { LinkImportSheet() }
        .sheet(item: Binding(get: { model.renameFor.map { IDBox(id: $0) } }, set: { model.renameFor = $0?.id })) { box in
            RenameSheet(songID: box.id)
        }
    }
}

struct IDBox: Identifiable { let id: UUID }

func loadURLs(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) {
    var urls: [URL] = []
    let group = DispatchGroup()
    for p in providers {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { urls.append(url) }
            group.leave()
        }
    }
    group.notify(queue: .main) { done(urls) }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(GuitarModel.self) private var g
    @State private var newSetlistName = ""
    @State private var addingSetlist = false

    var body: some View {
        @Bindable var model = model
        List(selection: Binding<SidebarItem?>(get: {
            if case .guitar = model.sidebar { return .guitar(g.section) } // guitar screens also move between themselves
            return model.sidebar
        }, set: { v in
            if case .guitar(let s)? = v { g.section = s }
            model.select(v)
        })) {
            Section {
                // .tag must come last: a .badge added after it hides the tag from the list's
                // selection, so the row can't be selected and Library can't be reopened.
                Label("Library", systemImage: "music.note.house")
                    .badge(model.songs.count)
                    .tag(SidebarItem.library)
            }
            Section("Setlists") {
                ForEach(model.setlists) { s in
                    Label(s.name, systemImage: "list.number").tag(SidebarItem.setlist(s.id))
                        .contextMenu { Button("Delete Setlist", role: .destructive) { model.deleteSetlist(s.id) } }
                }
                Button { addingSetlist = true } label: { Label("New Setlist", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            Section(g.settings.instrument.rawValue) {
                ForEach(GuitarSection.groups(for: g.settings.instrument).flatMap(\.1)) { s in Label(s.rawValue, systemImage: s.icon).tag(SidebarItem.guitar(s)) }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                let busy = model.songs.filter { $0.status.isBusy }.count
                if busy > 0 {
                    Label("\(busy) in progress", systemImage: "gearshape.2").font(.caption).foregroundStyle(Theme.accentText)
                }
                if case .guitar = model.sidebar { StreakLabel() }
                Label("Everything stays on this Mac", systemImage: "lock.shield").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
        .alert("New setlist", isPresented: $addingSetlist) {
            TextField("Name", text: $newSetlistName)
            Button("Create") {
                let name = newSetlistName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { model.sidebar = .setlist(model.addSetlist(named: name)) }
                newSetlistName = ""
            }
            Button("Cancel", role: .cancel) { newSetlistName = "" }
        }
    }
}

struct RenameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let songID: UUID
    @State private var title = ""
    @State private var artist = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Song details").font(.title3.weight(.semibold))
            TextField("Title", text: $title)
            TextField("Artist", text: $artist)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.update(songID) { $0.title = title.isEmpty ? $0.title : title; $0.artist = artist }
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 380)
        .onAppear {
            title = model.song(songID)?.title ?? ""
            artist = model.song(songID)?.artist ?? ""
        }
    }
}

/// Sidebar button that opens the Guitar window.
