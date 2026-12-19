import AudioToolbox
import CoreAudio
import Foundation

/// An audio output device on this Mac, as Core Audio reports it.
struct OutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let channels: Int
    var pairs: Int { max(1, channels / 2) }
}

enum AudioDevices {
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>? = nil
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func outputChannels(_ id: AudioDeviceID) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// Every device that can play sound, in Core Audio's order.
    static func outputs() -> [OutputDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            let ch = outputChannels(id)
            guard ch > 0, let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return OutputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Output \(id)", channels: ch)
        }
    }

    static func defaultOutput() -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    /// Calls `change` on the main queue when devices are added or removed, or the default output changes.
    static func watch(_ change: @escaping () -> Void) {
        let block: AudioObjectPropertyListenerBlock = { _, _ in change() }
        for sel in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var addr = address(sel)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main, block)
        }
    }
}

/// Where the player's sound goes. App-wide, kept in UserDefaults.
struct OutputRouting: Codable, Hashable {
    var deviceUID: String? = nil   // nil: follow the Mac's sound output setting
    var musicPair = 0              // 0 = outputs 1-2, 1 = 3-4, ...
    var cueOn = false              // a second feed for in-ear monitors / headphones
    var cuePair = 1
    var cueHasMusic = true         // cue feed = music + click, or the click alone

    private static let key = "outputRouting"

    static func load() -> OutputRouting {
        guard let d = UserDefaults.standard.data(forKey: key),
              let r = try? JSONDecoder().decode(OutputRouting.self, from: d) else { return OutputRouting() }
        return r
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: OutputRouting.key) }
    }

    static func pairName(_ pair: Int) -> String { "\(pair * 2 + 1)–\(pair * 2 + 2)" }
}

/// What the audio graph should do with a routing on the devices present right now.
struct OutputPlan: Equatable {
    var device: AudioDeviceID? = nil  // nil: the system default
    var deviceName = ""
    var channelMap: [Int32]? = nil    // device channel -> feed channel, -1 for silence; nil: no mapping
    var cue = false                   // render a second (cue) pair
    var cueHasMusic = true
    var fellBack = false              // the chosen device isn't connected; using the default instead

    /// Resolves a routing against the connected devices.
    static func make(_ r: OutputRouting, devices: [OutputDevice]) -> OutputPlan {
        var plan = OutputPlan()
        var dev: OutputDevice? = nil
        if let uid = r.deviceUID {
            dev = devices.first { $0.uid == uid }
            if dev == nil { plan.fellBack = true }
        }
        if dev == nil, let d = AudioDevices.defaultOutput() { dev = devices.first { $0.id == d } }
        guard let device = dev else { return plan }
        plan.deviceName = device.name
        if r.deviceUID != nil, !plan.fellBack { plan.device = device.id }
        let pairs = device.pairs
        let music = min(r.musicPair, pairs - 1)
        let cueOK = r.cueOn && !plan.fellBack && device.channels >= 4 && r.cuePair < pairs && r.cuePair != music
        // Following the Mac's output on outputs 1-2 with no cue feed: plain stereo, no mapping.
        // A chosen device always gets an explicit map, so nothing leaks onto its other outputs.
        if music == 0 && !cueOK && plan.device == nil { return plan }
        var map = [Int32](repeating: -1, count: device.channels)
        map[music * 2] = 0
        if music * 2 + 1 < device.channels { map[music * 2 + 1] = 1 }
        if cueOK {
            map[r.cuePair * 2] = 2
            if r.cuePair * 2 + 1 < device.channels { map[r.cuePair * 2 + 1] = 3 }
            plan.cue = true
            plan.cueHasMusic = r.cueHasMusic
        }
        plan.channelMap = map
        return plan
    }
}
