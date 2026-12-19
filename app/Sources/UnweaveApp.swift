import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct UnweaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @State private var model = AppModel()
    @State private var guitar = GuitarModel()

    var body: some Scene {
        // One library window. A window group would open a second window for every file
        // opened from Finder; those files go to AppDelegate.application(_:open:) instead.
        Window("Unweave", id: "main") {
            ContentView()
                .environment(model)
                .environment(guitar)
                .frame(minWidth: 1180, minHeight: 700)
                .preferredColorScheme(.dark)
                .onAppear {
                    model.player.onPersist = { [weak model] in model?.persistPractice() }
                    model.player.onNotice = { [weak model] in model?.showToast($0) }
                    delegate.model = model
                    if EngineSetup.neededNow { model.setup.startBundled() }
                }
        }
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appSettings) {
                Button("Set Up Engine…") { model.setup.startBundled() }
                    .disabled(EngineSetup.bundledEngine == nil)
            }
            CommandGroup(replacing: .newItem) {
                Button("Import Songs…") { ImportPanel.run(model) }.keyboardShortcut("o")
                Button("Add from Link…") { model.linkSheetOpen = true }.keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandMenu("Song") {
                let id = model.openSongID
                let ready = model.song(id)?.status == .ready
                Button("Analyze Again") { if let id { model.reanalyze(id) } }
                    .disabled(!ready)
                Button("Transcribe Lyrics") { if let id { model.transcribeLyrics(id) } }
                    .disabled(!ready || model.song(id)?.lyricsStatus == "running")
                GuitarSongButton(model: model, guitar: guitar)
                Button("Export Chord Chart…") { model.exportChordChart() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.player.analysis == nil)
                Divider()
                Button("Export Audio…") { if id != nil { model.exportSheetOpen = true } }
                    .keyboardShortcut("e")
                    .disabled(!ready)
            }
            CommandGroup(before: .windowList) {
                GuitarWindowButton(model: model, guitar: guitar)
                Divider()
            }
            CommandMenu("Playback") {
                let p = model.player
                Button(p.isPlaying ? "Pause" : "Play") { p.togglePlay() }.keyboardShortcut(.space, modifiers: [])
                Button("Back 5 Seconds") { p.skip(-5) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Forward 5 Seconds") { p.skip(5) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("Go to Start") { p.toStart() }.keyboardShortcut(.return, modifiers: [])
                Divider()
                Button("Set Loop Start") { p.setLoopA() }.keyboardShortcut("[", modifiers: [])
                Button("Set Loop End") { p.setLoopB() }.keyboardShortcut("]", modifiers: [])
                Button(p.practice.loopOn ? "Loop Off" : "Loop On") { p.practice.loopOn.toggle() }.keyboardShortcut("l", modifiers: [])
                Divider()
                Button("Slower") { p.stepSpeed(by: -0.05) }.keyboardShortcut(.downArrow, modifiers: [])
                Button("Faster") { p.stepSpeed(by: 0.05) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("Key Down") { p.practice.semitones = max(-12, p.practice.semitones - 1) }.keyboardShortcut("-", modifiers: [])
                Button("Key Up") { p.practice.semitones = min(12, p.practice.semitones + 1) }.keyboardShortcut("=", modifiers: [])
                Divider()
                Button("Add Marker") { model.addMarker() }.keyboardShortcut("m", modifiers: [])
                Button("Next Marker") { model.jumpMarker(forward: true) }.keyboardShortcut(.rightArrow, modifiers: [.option])
                Button("Previous Marker") { model.jumpMarker(forward: false) }.keyboardShortcut(.leftArrow, modifiers: [.option])
                Divider()
                Button(p.practice.clickOn ? "Click Off" : "Click On") { p.practice.clickOn.toggle() }.keyboardShortcut("k", modifiers: [])
                Button("Cycle Count-In") { p.practice.countInBars = (p.practice.countInBars + 1) % 3 }.keyboardShortcut("c", modifiers: [])
            }
        }

        Window("Guitar", id: "guitar") {
            GuitarWindow()
                .environment(guitar)
                .environment(model)
                .frame(minWidth: 1050, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1320, height: 860)
        .commandsRemoved() // its automatic Window menu item would repeat "Guitar in New Window"

        Settings {
            SettingsView().environment(model).preferredColorScheme(.dark)
        }
    }
}


/// Window menu: move between the library and the Guitar screens in the main window, or give Guitar its own window.
struct GuitarWindowButton: View {
    @Environment(\.openWindow) private var openWindow
    let model: AppModel // menu commands don't receive the window's environment
    let guitar: GuitarModel
    var body: some View {
        Button("Library") { openWindow(id: "main"); model.select(.library) }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        Button("Guitar") { openWindow(id: "main"); model.select(.guitar(guitar.section)) }
            .keyboardShortcut("g", modifiers: [.command, .shift])
        Button("Guitar in New Window") {
            openWindow(id: "guitar")
            if case .guitar = model.sidebar { model.sidebar = .library } // Guitar moves out; an open song stays
        }
        .keyboardShortcut("g", modifiers: [.command, .shift, .option])
    }
}

/// Song menu item: shows Guitar on the open song's key and chords.
struct GuitarSongButton: View {
    @Environment(\.openWindow) private var openWindow
    let model: AppModel
    let guitar: GuitarModel
    var body: some View {
        Button("Open in Guitar") {
            guard let song = model.song(model.openSongID), let a = model.player.analysis else { return }
            guitar.load(song: song.title, analysis: a)
            guitar.section = .progressions
            openWindow(id: "main"); model.select(.guitar(.progressions))
        }
        .disabled(model.player.analysis == nil || model.openSongID == nil)
    }
}
