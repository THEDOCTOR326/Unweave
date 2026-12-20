import AVFoundation
import Foundation
import Observation

/// The practice player: multi-stem mixer, transport, loop, count-in, click, speed and key.
@Observable
final class PlayerEngine {
    struct Track: Identifiable, Hashable {
        let kind: StemKind
        var id: String { kind.rawValue }
    }

    // song
    private(set) var songID: UUID? = nil
    private(set) var title = ""
    private(set) var duration: Double = 0
    private(set) var tracks: [Track] = []
    private(set) var analysis: Analysis? = nil
    var lyrics: Lyrics? = nil
    private(set) var peaks: [StemKind: [Float]] = [:]
    private(set) var overview: [Float] = []
    static let peakBucket = 512

    // live
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false
    private(set) var meters: [StemKind: Float] = [:]
    var practice = PracticeSettings() { didSet { applyPractice(old: oldValue) } }
    var mixState: [String: StemMix] = [:] { didSet { applyMix() } }
    var errorText: String? = nil

    // output routing (app-wide)
    var routing = OutputRouting.load() { didSet { if routing != oldValue { routing.save(); restartOutput() } } }
    private(set) var outputPlan = OutputPlan()
    private(set) var devices: [OutputDevice] = AudioDevices.outputs()
    var onNotice: ((String) -> Void)? = nil
    private var configObserver: NSObjectProtocol? = nil
    private var outputWork: DispatchWorkItem? = nil

    private var graph: AudioGraph? = nil
    private var state = RenderState()
    private var renderTracks: [StemKind: RenderTrack] = [:]
    private var timer: Timer? = nil
    private var lastLoopCount = 0
    private var loadedLeaves: [StemKind] = []
    var onPersist: (() -> Void)? = nil
    private var persistWork: DispatchWorkItem? = nil

    var sr: Double { 44100 }
    var bpm: Double { (analysis?.bpm ?? 0) }
    var effectiveBPM: Double { bpm * practice.speed }
    var hasSong: Bool { songID != nil }

    init() {
        AudioDevices.watch { [weak self] in self?.outputChanged() }
    }

    // MARK: output

    /// Rebuilds the output side of the graph for the current routing and devices. The render
    /// state (position, mix, playing) carries over, so playback continues where it was.
    func restartOutput() {
        devices = AudioDevices.outputs()
        guard hasSong else { outputPlan = OutputPlan.make(routing, devices: devices); return }
        makeGraph()
    }

    /// Devices come and go (an interface is unplugged) or the Mac's output changes: wait for the
    /// burst of notifications to settle, then rebuild.
    private func outputChanged() {
        outputWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.restartOutput() }
        outputWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    private func makeGraph() {
        graph?.engine.stop()
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        let before = outputPlan
        var plan = OutputPlan.make(routing, devices: devices)
        var g: AudioGraph? = nil
        do {
            g = try AudioGraph(state: state, plan: plan)
            try g?.engine.start()
        } catch {
            // The chosen device refused (busy, or gone mid-switch): fall back to the Mac's output.
            g?.engine.stop()
            plan = OutputPlan.make(OutputRouting(), devices: devices)
            plan.fellBack = true
            g = try? AudioGraph(state: state, plan: plan)
            do { try g?.engine.start() } catch { errorText = "Couldn't start audio: \(error.localizedDescription)" }
        }
        graph = g
        outputPlan = plan
        if let e = g?.engine {
            configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
                self?.outputChanged()
            }
        }
        applyPractice(old: nil)
        if plan.fellBack && !before.fellBack, routing.deviceUID != nil {
            onNotice?("Your audio interface isn't available, so Unweave is playing through \(plan.deviceName.isEmpty ? "the Mac's output" : plan.deviceName).")
        } else if before.fellBack && !plan.fellBack, routing.deviceUID != nil {
            onNotice?("Playing through \(plan.deviceName) again.")
        }
    }

    // MARK: load

    func load(song: Song) {
        unload()
        songID = song.id
        title = song.title
        practice = song.practice
        mixState = song.mix
        analysis = LibraryStore.loadAnalysis(song.id)
        applySectionEdits(song.sectionEdits)
        lyrics = LibraryStore.loadLyrics(song.id)
        buildGraph(song: song)
    }

    /// Section names the analysis picked, before any rename (index-aligned with analysis.sections).
    private(set) var sectionAutoLabels: [String] = []

    /// Puts the player's renames (song.sectionEdits: index -> name) over the detected names.
    func applySectionEdits(_ edits: [String: String]) {
        guard var a = analysis else { sectionAutoLabels = []; return }
        if sectionAutoLabels.count != a.sections.count { sectionAutoLabels = a.sections.map(\.label) }
        for i in a.sections.indices {
            a.sections[i].label = edits[String(i)] ?? sectionAutoLabels[i]
        }
        analysis = a
    }

    func reloadIfNeeded(song: Song) {
        guard song.id == songID else { return }
        let leaves = LibraryStore.availableStems(song)
        analysis = LibraryStore.loadAnalysis(song.id)
        sectionAutoLabels = []
        applySectionEdits(song.sectionEdits)
        lyrics = LibraryStore.loadLyrics(song.id)
        configureBeats()
        if leaves != loadedLeaves {
            let t = currentTime, wasPlaying = isPlaying
            pause()
            buildGraph(song: song)
            seek(to: t)
            if wasPlaying { play() }
        }
    }

    /// Re-reads every part from disk (after one was cleaned up or restored), keeping the position.
    func reloadAudio(song: Song) {
        guard song.id == songID else { return }
        let t = currentTime, wasPlaying = isPlaying
        pause()
        buildGraph(song: song)
        seek(to: t)
        if wasPlaying { play() }
    }

    func unload() {
        sectionAutoLabels = []
        pause()
        timer?.invalidate()
        timer = nil
        graph?.engine.stop()
        graph = nil
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        state = RenderState()
        renderTracks = [:]
        tracks = []
        peaks = [:]
        overview = []
        songID = nil
        analysis = nil
        lyrics = nil
        currentTime = 0
        loadedLeaves = []
    }

    private func buildGraph(song: Song) {
        graph?.engine.stop()
        let leaves = LibraryStore.availableStems(song)
        loadedLeaves = leaves
        let kinds: [StemKind] = leaves.isEmpty ? [.original] : leaves
        let st = RenderState()
        var rts: [StemKind: RenderTrack] = [:]
        var list: [RenderTrack] = []
        for k in kinds {
            guard let wav = MappedWAV(url: Paths.stem(song.id, k)) else { continue }
            let t = RenderTrack(wav)
            rts[k] = t
            list.append(t)
        }
        guard !list.isEmpty else {
            errorText = "This song's audio is missing."
            return
        }
        st.tracks = list
        st.frames = list.map(\.audio.frames).max() ?? 0
        state = st
        renderTracks = rts
        tracks = kinds.filter { rts[$0] != nil }.map { Track(kind: $0) }
        duration = Double(st.frames) / sr
        devices = AudioDevices.outputs()
        makeGraph()
        applyMix()
        configureBeats()
        startTimer()
        computePeaks(song: song, kinds: kinds)
    }

    private func computePeaks(song: Song, kinds: [StemKind]) {
        let id = song.id
        let tracks = renderTracks
        DispatchQueue.global(qos: .userInitiated).async {
            var result: [StemKind: [Float]] = [:]
            for k in kinds { if let t = tracks[k] { result[k] = t.audio.peaks(bucket: PlayerEngine.peakBucket) } }
            let ov: [Float]
            if let w = MappedWAV(url: Paths.original(id)) { ov = w.peaks(bucket: PlayerEngine.peakBucket) } else { ov = [] }
            DispatchQueue.main.async {
                guard self.songID == id else { return }
                self.peaks = result
                self.overview = ov
            }
        }
    }

    private func configureBeats() {
        guard let a = analysis else {
            state.beatFrames = []
            state.beatAccent = []
            return
        }
        let bpm = a.bpm > 0 ? a.bpm : 120
        state.beatLen = Int(60.0 / bpm * sr)
        state.beatsPerBar = max(1, a.beatsPerBar)
        state.beatFrames = a.beats.map { Int($0 * sr) }
        state.beatAccent = a.beats.map { b in a.downbeats.contains { abs($0 - b) < 0.07 } }
        state.resyncBeat()
        applyPractice(old: nil)
    }

    // MARK: transport

    func play() {
        guard let g = graph else { return }
        if !g.engine.isRunning { try? g.engine.start() }
        if state.ended || state.pos >= state.frames - 1 {
            state.pendingSeek = practice.loopOn ? state.loopStart : 0
            state.ended = false
        }
        if practice.countInBars > 0 {
            let total = practice.countInBars * max(1, state.beatsPerBar) * state.beatLen
            state.countInTotal = total
            state.countInRemaining = total
        }
        state.playing = true
        isPlaying = true
    }

    func pause() {
        state.playing = false
        state.countInRemaining = 0
        isPlaying = false
    }

    func togglePlay() { isPlaying ? pause() : play() }

    /// The sample a seek to `t` lands on: rounded up, so the playhead is never before `t`
    /// (rounding down showed the chord or lyric line before the one clicked).
    static func seekFrame(_ t: Double, duration: Double, sr: Double) -> Int {
        min(Int((max(0, t) * sr).rounded(.up)), Int((duration * sr).rounded()))
    }

    func seek(to t: Double) {
        let f = Self.seekFrame(t, duration: duration, sr: sr)
        state.pendingSeek = f
        state.ended = false
        currentTime = Double(f) / sr
    }

    func skip(_ seconds: Double) { seek(to: currentTime + seconds) }

    func toStart() { seek(to: practice.loopOn ? (practice.loop?.start ?? 0) : 0) }

    // MARK: mix

    func mix(_ kind: StemKind) -> StemMix { mixState[kind.rawValue] ?? StemMix() }

    func setMix(_ kind: StemKind, _ change: (inout StemMix) -> Void) {
        var m = mix(kind)
        change(&m)
        mixState[kind.rawValue] = m
        schedulePersist()
    }

    func soloOnly(_ kind: StemKind) {
        for t in tracks { setMix(t.kind) { $0.solo = (t.kind == kind); $0.mute = false } }
    }

    func resetMix() {
        mixState = [:]
        schedulePersist()
    }

    private func applyMix() {
        let anySolo = tracks.contains { mix($0.kind).solo }
        for (k, t) in renderTracks {
            let m = mix(k)
            let audible = anySolo ? m.solo : !m.mute
            t.target = audible ? Float(m.volume) : 0
            t.cueOnly = m.cueOnly
            let p = Float(m.pan)
            t.panL = p > 0 ? 1 - p : 1
            t.panR = p < 0 ? 1 + p : 1
        }
    }

    // MARK: practice

    private func applyPractice(old: PracticeSettings?) {
        guard let g = graph else { return }
        g.apply(speed: practice.speed, semitones: practice.semitones, cents: practice.cents)
        state.master = Float(practice.masterVolume)
        state.clickOn = practice.clickOn
        state.clickGain = Float(practice.clickVolume)
        state.clickOffset = Int(practice.clickOffsetMs / 1000 * sr)
        if let l = practice.loop, practice.loopOn {
            state.loopStart = Int(l.start * sr)
            state.loopEnd = Int(l.end * sr)
            state.loopOn = state.loopEnd > state.loopStart
        } else {
            state.loopOn = false
        }
        state.gapFrames = practice.loopGapBeats * state.beatLen
        if old != nil && old != practice { schedulePersist() }
    }

    /// Speed in steps, kept on whole percents (0.95 - 0.05 would otherwise give 0.8999999999999999).
    func stepSpeed(by step: Double, upTo cap: Double = 2.0) {
        practice.speed = min(cap, max(0.25, ((practice.speed + step) * 100).rounded() / 100))
    }

    func setLoop(_ a: Double, _ b: Double, enable: Bool = true) {
        let s = min(a, b), e = max(a, b)
        guard e - s > 0.05 else { return }
        practice.loop = LoopRegion(start: max(0, s), end: min(duration, e))
        practice.loopOn = enable
        if enable && (currentTime < s || currentTime > e) { seek(to: s) }
    }

    func setLoopA() {
        let end = practice.loop?.end ?? duration
        setLoop(snap(currentTime), end > currentTime ? end : duration)
    }

    func setLoopB() {
        let start = practice.loop?.start ?? 0
        setLoop(start < currentTime ? start : 0, snap(currentTime))
    }

    func clearLoop() {
        practice.loop = nil
        practice.loopOn = false
    }

    /// Snap to the nearest beat when within 120 ms, so loops land on the grid.
    func snap(_ t: Double) -> Double {
        guard let beats = analysis?.beats, !beats.isEmpty else { return t }
        let nearest = beats.min { abs($0 - t) < abs($1 - t) } ?? t
        return abs(nearest - t) < 0.12 ? nearest : t
    }

    func loopSection(_ s: SectionSpan) {
        setLoop(s.start, s.end)
        seek(to: s.start)
    }

    // MARK: timer (UI updates, speed trainer, end of song)

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let g = graph else { return }
        let lat = state.playing && state.countInRemaining == 0 ? g.latencyFrames(speed: practice.speed) : 0
        var p = state.pendingSeek >= 0 ? state.pendingSeek : state.pos - lat
        // Just after the mixer goes back to the loop start, what you hear is still the end of the
        // loop (output latency), so show it there. Only then: before the loop start for any other
        // reason (a seek before the loop) is a real position.
        if state.loopOn, state.wrapped, p < state.loopStart, state.playing { p = state.loopStart + (p - state.loopStart + max(1, state.loopEnd - state.loopStart)) % max(1, state.loopEnd - state.loopStart) }
        let t = Double(max(0, p)) / sr
        if abs(t - currentTime) > 0.0005 { currentTime = t }
        if state.ended && isPlaying {
            isPlaying = false
            state.ended = false
            state.pendingSeek = 0
        }
        var m: [StemKind: Float] = [:]
        for (k, rt) in renderTracks { m[k] = rt.meter }
        meters = m
        // speed trainer: each completed loop pass gets a bit faster, up to the target
        if state.loopCount != lastLoopCount {
            lastLoopCount = state.loopCount
            if practice.trainerOn, practice.loopOn, practice.speed < practice.trainerTarget - 0.001 {
                stepSpeed(by: practice.trainerStep, upTo: practice.trainerTarget)
            }
        }
    }

    private func schedulePersist() {
        persistWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.onPersist?() }
        persistWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    // MARK: lookups for views

    func chordIndex(at t: Double) -> Int? {
        guard let c = analysis?.chords else { return nil }
        var lo = 0, hi = c.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if t < c[mid].start { hi = mid - 1 } else if t >= c[mid].end { lo = mid + 1 } else { return mid }
        }
        return nil
    }

    func section(at t: Double) -> SectionSpan? {
        analysis?.sections.first { t >= $0.start && t < $0.end }
    }

    func beatNumber(at t: Double) -> (bar: Int, beat: Int)? {
        guard let a = analysis, !a.beats.isEmpty else { return nil }
        var idx = 0
        for (i, b) in a.beats.enumerated() where b <= t + 0.03 { idx = i }
        let bars = a.downbeats.filter { $0 <= t + 0.03 }.count
        let lastDown = a.downbeats.last { $0 <= t + 0.03 } ?? 0
        let beatInBar = a.beats.filter { $0 >= lastDown - 0.03 && $0 <= a.beats[idx] + 0.001 }.count
        return (max(1, bars), max(1, beatInBar))
    }

    /// The output unit's channel map right now (for checks).
    var liveChannelMap: [Int32]? { graph?.currentChannelMap() }

    // MARK: export support

    /// A fresh render state with the same mix and practice settings, for offline export.
    func makeExportState(range: ClosedRange<Double>?, includeClick: Bool) -> RenderState? {
        guard let id = songID else { return nil }
        let st = RenderState()
        var list: [RenderTrack] = []
        for tr in tracks {
            guard let wav = MappedWAV(url: Paths.stem(id, tr.kind)) else { continue }
            let rt = RenderTrack(wav)
            let src = renderTracks[tr.kind]
            rt.target = src?.target ?? 1
            rt.current = rt.target
            rt.panL = src?.panL ?? 1
            rt.panR = src?.panR ?? 1
            list.append(rt)
        }
        st.tracks = list
        st.frames = list.map(\.audio.frames).max() ?? 0
        st.master = state.master
        st.clickOn = includeClick
        st.clickGain = state.clickGain
        st.clickOffset = state.clickOffset
        st.beatFrames = state.beatFrames
        st.beatAccent = state.beatAccent
        st.beatLen = state.beatLen
        st.beatsPerBar = state.beatsPerBar
        if let r = range {
            st.pos = Int(r.lowerBound * sr)
            st.stopAt = Int(r.upperBound * sr)
        }
        st.resyncBeat()
        st.playing = true
        return st
    }
}
