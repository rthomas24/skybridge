import AppKit
import CoreAudio

/// Whether Skybridge opens when Skydive starts listening. Off unless the person asks,
/// because a window that covers the screen by itself would come as a surprise.
@MainActor @Observable
final class SkydiveChoice {
    static let shared = SkydiveChoice()
    static let storageKey = "Skybridge.opensWithSkydive"
    @ObservationIgnored private let defaults: UserDefaults
    var opens: Bool {
        didSet { defaults.set(opens, forKey: Self.storageKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        opens = defaults.bool(forKey: Self.storageKey)
    }
}

/// Turns "is Skydive using the microphone" into "Skydive was just turned on".
struct SkydiveStarts {
    /// Changing headphones or reconnecting stops the microphone for a moment. Someone who
    /// has left Skybridge in the middle of a conversation must not be pulled back by that.
    static let gap: Duration = .seconds(2)
    private var listening: Bool
    private var stopped: ContinuousClock.Instant?

    /// A conversation that is already going when the watch begins is not a start.
    init(listening: Bool) { self.listening = listening }

    mutating func update(listening now: Bool, at time: ContinuousClock.Instant = .now) -> Bool {
        guard now != listening else { return false }
        listening = now
        guard now else { stopped = time; return false }
        return stopped.map { $0.duration(to: time) >= Self.gap } ?? true
    }
}

enum SkydiveOpening {
    /// Only for someone who is not using Skybridge. A window on the stage, a Stack and
    /// arranged windows all count as using it, and opening the grid would undo them.
    static func opens(away: Bool, gridInFront: Bool, onStage: Bool, stacked: Bool, arranged: Bool) -> Bool {
        !away && !gridInFront && !onStage && !stacked && !arranged
    }
}

/// Notices when Skydive starts listening. Its microphone button and its shortcut both end in
/// Skydive using the microphone, and macOS tells any app which apps are doing that. This asks
/// only for that yes or no: it opens no microphone, receives no sound and sees no keys, so it
/// needs no permission. macOS calls when the answer changes, so nothing polls.
@MainActor
final class SkydiveWatch {
    static let shared = SkydiveWatch()
    static let bundleID = "com.openai.sky.dive"
    var started: () -> Void = {}
    private var starts: SkydiveStarts?
    private var watched: Set<AudioObjectID> = []

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let processList = address(kAudioHardwarePropertyProcessObjectList)
    private static let serviceRestarted = address(kAudioHardwarePropertyServiceRestarted)
    private static let runningInput = address(kAudioProcessPropertyIsRunningInput)

    // macOS calls these on a thread of its own.
    private static let changed: AudioObjectPropertyListenerProc = { _, _, _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { SkydiveWatch.shared.refresh() } }
        return noErr
    }
    private static let restarted: AudioObjectPropertyListenerProc = { _, _, _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { SkydiveWatch.shared.reconnect() } }
        return noErr
    }

    func set(_ on: Bool) {
        guard on != (starts != nil) else { return }
        if on {
            connect()
            starts = SkydiveStarts(listening: follow())
        } else {
            starts = nil
            disconnect()
        }
    }

    private func refresh() {
        guard starts != nil else { return }
        if starts?.update(listening: follow()) == true { started() }
    }

    /// The Mac's sound service forgets its listeners when it restarts.
    private func reconnect() {
        guard starts != nil else { return }
        disconnect()
        connect()
        refresh()
    }

    private func connect() {
        Self.listen(Self.system, Self.processList, Self.changed)
        Self.listen(Self.system, Self.serviceRestarted, Self.restarted)
    }

    private func disconnect() {
        Self.ignore(Self.system, Self.processList, Self.changed)
        Self.ignore(Self.system, Self.serviceRestarted, Self.restarted)
        for id in watched { Self.ignore(id, Self.runningInput, Self.changed) }
        watched = []
    }

    /// Follows Skydive as it opens and quits, and returns whether it is listening now.
    private func follow() -> Bool {
        let now = Set(Self.processes().filter { Self.bundleID(of: $0) == Self.bundleID })
        for id in watched.subtracting(now) { Self.ignore(id, Self.runningInput, Self.changed) }
        for id in now.subtracting(watched) { Self.listen(id, Self.runningInput, Self.changed) }
        watched = now
        // Read after listening, so a change in between is not lost.
        return now.contains(where: Self.isListening)
    }

    // MARK: macOS

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func listen(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress,
                               _ proc: @escaping AudioObjectPropertyListenerProc) {
        var address = address
        AudioObjectAddPropertyListener(id, &address, proc, nil)
    }

    private static func ignore(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress,
                               _ proc: @escaping AudioObjectPropertyListenerProc) {
        var address = address
        AudioObjectRemovePropertyListener(id, &address, proc, nil)
    }

    private static func processes() -> [AudioObjectID] {
        var address = processList
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        // The list can be shorter by the time it is read.
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func bundleID(of id: AudioObjectID) -> String? {
        var address = address(kAudioProcessPropertyBundleID)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var name: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func isListening(_ id: AudioObjectID) -> Bool {
        var address = runningInput
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }
}
