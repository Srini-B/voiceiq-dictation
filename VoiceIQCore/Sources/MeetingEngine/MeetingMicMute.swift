#if os(macOS)
import CoreAudio
import Foundation

public enum MeetingMicMute: Sendable, Equatable {
    case live, device, voiceIQOnly, differentInput, externallyMuted, unmuteFailed

    public var isMuted: Bool { self != .live }
}

/// Confined to MicTap's control queue. Only a user action can write to the device.
final class MeetingInputMute {
    struct Input: Equatable {
        let id: AudioDeviceID
        let uid: String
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
    private var confirmationDeadline: DispatchTime?
    private(set) var state: MeetingMicMute = .live

    init(hardware: Hardware, changed: @escaping @Sendable () -> Void) {
        self.hardware = hardware
        self.changed = changed
    }

    deinit { cancel?() }

    func mute(_ current: Input?) {
        guard let current else { state = .differentInput; return }
        state = .voiceIQOnly
        guard let muted = hardware.read(current.id),
              let cancel = hardware.observe(current.id, changed) else { return }
        self.cancel = cancel
        input = current
        guard let stillMuted = hardware.read(current.id) else { return }
        guard !muted, !stillMuted else {
            if stillMuted { state = .externallyMuted }
            return
        }
        // HAL writes can be asynchronous. Don't claim an unrelated mute later
        // in the meeting if the driver accepted a write but never applied it.
        if hardware.write(current.id, true) { confirmationDeadline = .now() + .seconds(1) }
    }

    func propertyChanged(_ current: Input?) {
        guard let input else { return }
        guard current == input else { routeChanged(); return }
        let confirming = confirmationDeadline.map { DispatchTime.now() <= $0 } ?? false
        confirmationDeadline = nil
        switch hardware.read(input.id) {
        case true: state = confirming && state == .voiceIQOnly ? .device : .externallyMuted
        case false where confirming && state == .unmuteFailed: state = .live
        default: state = .voiceIQOnly
        }
    }

    func routeChanged() {
        cancel?(); cancel = nil
        input = nil
        state = .differentInput
    }

    func unmute(_ current: Input?, displayed: MeetingMicMute) {
        if state == displayed, let input, current == input, state == .device || state == .unmuteFailed {
            guard let muted = hardware.read(input.id) else { state = .unmuteFailed; return }
            if muted {
                state = .unmuteFailed
                confirmationDeadline = nil
                guard hardware.write(input.id, false) else { return }
                confirmationDeadline = .now() + .seconds(1)
                guard hardware.read(input.id) == false else { return }
            }
        }
        cancel?(); cancel = nil
        input = nil
        state = .live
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
