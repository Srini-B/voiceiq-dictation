#if os(macOS)
import CoreAudio
import Foundation

public enum MeetingMicMute: Sendable, Equatable {
    case live, device, voiceIQOnly, differentInput, externallyMuted, unmuteFailed

    public var isMuted: Bool { self != .live }
}

public struct RecordingMic: Equatable, Sendable {
    public let state: MeetingMicMute
    public let name: String
    public var isMuted: Bool { state.isMuted }
    fileprivate let revision = UUID()
    public static let live = RecordingMic(state: .live, name: "Microphone")
}

/// All operations run on the recording's serial control queue. A notification
/// is just a reason to read the property, never evidence of who changed it.
final class MeetingInputMute {
    struct Input: Equatable {
        let id: AudioDeviceID
        let uid: String
        var name = "Microphone"
        var matches = true

        static func recorded(_ id: AudioDeviceID, call: AudioDeviceID? = nil) -> Self? {
            guard id != kAudioObjectUnknown, let uid = AudioInputDevices.uid(of: id) else { return nil }
            let active = AudioInputDevices.currentDefaultID().flatMap(AudioInputDevices.uid(of:))
            return Self(id: id, uid: uid, name: AudioInputDevices.name(of: id) ?? "Microphone",
                        matches: active == uid && (call == nil || call.flatMap(AudioInputDevices.uid(of:)) == uid))
        }
    }

    struct Hardware {
        var read: (AudioDeviceID) -> Bool?
        var write: (AudioDeviceID, Bool) -> Bool
        var observe: (AudioDeviceID, @escaping @Sendable () -> Void) -> (() -> Void)?
    }

    private let hardware: Hardware
    private let changed: @Sendable () -> Void
    private var cancel: (() -> Void)?
    private var input: Input?
    private(set) var local = false
    private(set) var snapshot = RecordingMic.live
    var state: MeetingMicMute { snapshot.state }
    private static let writes = NSLock()

    init(hardware: Hardware, changed: @escaping @Sendable () -> Void) {
        self.hardware = hardware
        self.changed = changed
    }

    deinit { cancel?() }

    private func show(_ value: MeetingMicMute, force: Bool = false) {
        if force || state != value {
            snapshot = RecordingMic(state: value, name: input?.name ?? "Microphone")
        }
    }

    func propertyChanged(_ current: Input?) {
        let moved = input != current
        if moved {
            cancel?()
            input = current
            cancel = current.flatMap { hardware.observe($0.id, changed) }
        }
        let muted = current.flatMap { hardware.read($0.id) }
        if muted == true {
            if moved || (state != .device && state != .unmuteFailed) { show(.externallyMuted, force: moved) }
        } else if muted == nil, !moved, state == .device || state == .externallyMuted || state == .unmuteFailed {
            show(.unmuteFailed)
        } else {
            let fallback: MeetingMicMute = current?.matches == true ? .voiceIQOnly : .differentInput
            show(local ? fallback : .live, force: moved)
        }
    }

    func mute(_ current: Input?) {
        local = true
        propertyChanged(current)
        guard let current, current.matches, state == .voiceIQOnly else { return }
        if hardware.read(current.id) == false, hardware.write(current.id, true), hardware.read(current.id) == true {
            show(.device)
        } else {
            propertyChanged(current)
        }
    }

    func unmute(_ current: Input?, displayed: MeetingMicMute) {
        let previous = snapshot
        propertyChanged(current)
        guard snapshot == previous, displayed == state else { return }
        switch displayed {
        case .device, .externallyMuted, .unmuteFailed:
            guard let current, hardware.read(current.id) == true else { propertyChanged(current); return }
            let accepted = hardware.write(current.id, false)
            if accepted { local = false }
            if hardware.read(current.id) != false { show(.unmuteFailed); return }
        case .voiceIQOnly, .differentInput: local = false
        case .live: return
        }
        propertyChanged(current)
    }

    func toggle(displayed: RecordingMic, route: () -> Input?) {
        Self.writes.withLock {
            let current = route()
            propertyChanged(current)
            if displayed.isMuted {
                guard snapshot == displayed else { return }
                unmute(current, displayed: displayed.state)
            } else if snapshot == displayed {
                mute(current)
            } else {
                // An input switch must not turn a mute click into a no-op or
                // a device write to the replacement mic.
                local = true
            }
            propertyChanged(route())
        }
    }
}

/// The listener gives immediate feedback. A periodic read covers missed HAL
/// notifications and default device changes even on drivers without listeners.
public final class RecordingMicMonitor: @unchecked Sendable {
    private let queue: DispatchQueue
    private let route: @Sendable () -> MeetingInputMute.Input?
    private let update: @Sendable (RecordingMic, Bool) -> Void
    private var timer: DispatchSourceTimer?
    private var last: RecordingMic?
    private lazy var session = MeetingInputMute(hardware: .coreAudio(queue: queue)) { [weak self] in
        self?.refresh()
    }

    init(queue: DispatchQueue, route: @escaping @Sendable () -> MeetingInputMute.Input?,
         update: @escaping @Sendable (RecordingMic, Bool) -> Void) {
        self.queue = queue
        self.route = route
        self.update = update
        queue.async { [weak self] in
            guard let self else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.refresh() }
            self.timer = timer
            timer.resume()
        }
    }

    public convenience init(dictation: @escaping @MainActor @Sendable (RecordingMic) -> Void) {
        self.init(queue: DispatchQueue(label: "io.blue.voiceiq.dictation.mute"), route: {
            AudioInputDevices.currentDefaultID().flatMap { .recorded($0) }
        }, update: { state, _ in DispatchQueue.main.async { dictation(state) } })
    }

    deinit { timer?.cancel() }

    func refresh() {
        session.propertyChanged(route())
        publish()
    }

    public func toggle(displayed: RecordingMic) {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.toggle(displayed: displayed, route: self.route)
            self.publish(force: true)
        }
    }

    private func publish(force: Bool = false) {
        guard force || session.snapshot != last else { return }
        last = session.snapshot
        update(session.snapshot, session.local)
    }
}

extension MeetingInputMute.Hardware {
    static func coreAudio(queue: DispatchQueue) -> Self {
        let property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                  mScope: kAudioObjectPropertyScopeInput,
                                                  mElement: kAudioObjectPropertyElementMain)
        return Self(read: { device in
            var address = property, value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr,
                  size == MemoryLayout<UInt32>.size else { return nil }
            return value != 0
        }, write: { device, muted in
            var address = property, writable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(device, &address, &writable) == noErr, writable.boolValue else { return false }
            var value: UInt32 = muted ? 1 : 0
            return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
        }, observe: { device, changed in
            var address = property
            let listener: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            guard AudioObjectAddPropertyListenerBlock(device, &address, queue, listener) == noErr else { return nil }
            return { _ = AudioObjectRemovePropertyListenerBlock(device, &address, queue, listener) }
        })
    }
}
#endif
