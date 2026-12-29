#if os(macOS)
import CoreAudio
import Foundation

public enum MeetingMicMute: Sendable, Equatable {
    case live, device, voiceIQOnly, differentInput, externallyMuted, unmuteFailed, unconfirmed

    public var isMuted: Bool { self != .live }
    public var hasDeviceWarning: Bool {
        switch self {
        case .device, .externallyMuted, .unmuteFailed, .unconfirmed: true
        case .live, .voiceIQOnly, .differentInput: false
        }
    }
}

public struct RecordingMic: Equatable, Sendable {
    public let state: MeetingMicMute
    public let name: String
    public fileprivate(set) var matches = true
    public internal(set) var missingBuffers = false
    public var isMuted: Bool { state.isMuted }
    fileprivate let revision = UUID()
    public static let live = RecordingMic(state: .live, name: "Microphone")

    func acceptsToggle(from displayed: RecordingMic) -> Bool {
        // The first-buffer warning changes the display, not the route.
        if displayed.isMuted { return self == displayed }
        return state == .live && revision == displayed.revision
    }
}

/// All operations run on the recording's serial control queue. A notification
/// is just a reason to read the property, never evidence of who changed it.
final class MeetingInputMute {
    struct Input: Equatable {
        let id: AudioDeviceID
        let uid: String?
        var name: String?
        var matches = true

        static func recorded(_ id: AudioDeviceID, call: AudioDeviceID?) -> Self? {
            guard id != kAudioObjectUnknown else { return nil }
            let uid = AudioInputDevices.uid(of: id)
            let target = targetDevice(call: call, defaultInput: AudioInputDevices.currentDefaultID())
            return Self(id: id, uid: uid, name: AudioInputDevices.name(of: id),
                        matches: uid != nil && target.flatMap(AudioInputDevices.uid(of:)) == uid)
        }

        static func targetDevice(call: AudioDeviceID?, defaultInput: @autoclosure () -> AudioDeviceID?) -> AudioDeviceID? {
            call ?? defaultInput()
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
    private var lastUID: String?
    private(set) var local = false
    private(set) var snapshot = RecordingMic.live
    var state: MeetingMicMute { snapshot.state }

    init(hardware: Hardware, changed: @escaping @Sendable () -> Void) {
        self.hardware = hardware
        self.changed = changed
    }

    deinit { cancel?() }

    private func show(_ value: MeetingMicMute, force: Bool = false) {
        if force || state != value {
            snapshot = RecordingMic(state: value, name: input?.name ?? "Microphone", matches: input?.matches == true)
        }
    }

    func propertyChanged(_ current: Input?) {
        let replaced = current?.uid.map { lastUID != nil && lastUID != $0 } ?? false
        let moved = input?.id != current?.id || replaced
        if moved || current?.uid != nil { lastUID = current?.uid }
        var next = current
        if !moved, next?.name == nil { next?.name = input?.name }
        // The first live read binds the already visible Mute button to this
        // route. Only subsequent changes invalidate that click.
        let firstInput = input == nil && snapshot == .live
        let changedInput = !firstInput && input != next
        if moved {
            cancel?()
            cancel = current.flatMap { hardware.observe($0.id, changed) }
        }
        input = next
        let muted = current.flatMap { hardware.read($0.id) }
        if muted == true {
            let keep = !moved && (state == .device || state == .unmuteFailed)
            show(keep ? state : .externallyMuted, force: changedInput)
        } else if muted == nil, !moved, state.hasDeviceWarning {
            show(state == .unmuteFailed ? .unmuteFailed : .unconfirmed, force: changedInput)
        } else {
            // The user already clicked Unmute. Sound settings or a delayed
            // driver write may be what finally cleared the device mute.
            if !moved, state == .unmuteFailed, muted == false { local = false }
            let fallback: MeetingMicMute = current?.matches == true ? .voiceIQOnly : .differentInput
            show(local ? fallback : .live, force: changedInput)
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
            guard let current, current.matches, current.uid != nil, hardware.read(current.id) == true else {
                propertyChanged(current)
                return
            }
            _ = hardware.write(current.id, false)
            show(.unmuteFailed)
        case .voiceIQOnly, .differentInput: local = false
        case .live, .unconfirmed: return
        }
        propertyChanged(current)
    }

    func toggle(displayed: RecordingMic, route: () -> Input?) {
        let current = route()
        propertyChanged(current)
        if displayed.isMuted {
            guard snapshot == displayed else { return }
            unmute(current, displayed: displayed.state)
        } else if snapshot.acceptsToggle(from: displayed) {
            mute(current)
        } else {
            // Never redirect a stale Mute click to the replacement mic.
            local = true
        }
        propertyChanged(route())
    }
}

/// The listener gives immediate feedback. A periodic read covers missed HAL
/// notifications and default device changes even on drivers without listeners.
final class RecordingMicMonitor: @unchecked Sendable {
    private let queue: DispatchQueue
    private let route: @Sendable () -> MeetingInputMute.Input?
    private let missingBuffers: @Sendable (Bool) -> Bool
    private let update: @Sendable (RecordingMic, Bool) -> Void
    private var timer: DispatchSourceTimer?
    private var last: RecordingMic?
    private lazy var session = MeetingInputMute(hardware: .coreAudio(queue: queue)) { [weak self] in
        self?.refresh()
    }

    init(queue: DispatchQueue, route: @escaping @Sendable () -> MeetingInputMute.Input?,
         missingBuffers: @escaping @Sendable (Bool) -> Bool,
         update: @escaping @Sendable (RecordingMic, Bool) -> Void) {
        self.queue = queue
        self.route = route
        self.missingBuffers = missingBuffers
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

    deinit { timer?.cancel() }

    func refresh() {
        session.propertyChanged(route())
        publish()
    }

    func toggle(displayed: RecordingMic) {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.toggle(displayed: displayed, route: self.route)
            self.publish(force: true)
        }
    }

    private func publish(force: Bool = false) {
        var snapshot = session.snapshot
        snapshot.missingBuffers = missingBuffers(snapshot.isMuted)
        guard force || snapshot != last else { return }
        last = snapshot
        update(snapshot, session.local)
    }
}

extension MeetingInputMute.Hardware {
    static func coreAudio(queue: DispatchQueue) -> Self {
        let property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                  mScope: kAudioObjectPropertyScopeInput,
                                                  mElement: kAudioObjectPropertyElementMain)
        return Self(read: { device in
            var address = property, value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectHasProperty(device, &address) else { return nil }
            let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
            return InputMuteWarning.readback(status: status, size: size, value: value)
        }, write: { device, muted in
            var address = property, writable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(device, &address, &writable) == noErr, writable.boolValue else { return false }
            var value: UInt32 = muted ? 1 : 0
            return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
        }, observe: { device, changed in
            var address = property
            let listener: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            guard AudioObjectHasProperty(device, &address),
                  AudioObjectAddPropertyListenerBlock(device, &address, queue, listener) == noErr else { return nil }
            return {
                queue.async {
                    var address = property
                    _ = AudioObjectRemovePropertyListenerBlock(device, &address, queue, listener)
                }
            }
        })
    }
}
#endif
