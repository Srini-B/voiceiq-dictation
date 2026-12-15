#if os(macOS)
import CoreAudio
import Foundation

public struct InputMuteWarning: Sendable {
    private var mutedDevice: AudioDeviceID?

    static func readback(status: OSStatus, size: UInt32, value: UInt32) -> Bool? {
        guard status == noErr, size == MemoryLayout<UInt32>.size else { return nil }
        return value != 0
    }

    mutating func update(device: AudioDeviceID, name: String?, muted: Bool?) -> String? {
        if let muted { mutedDevice = muted ? device : nil }
        else if device != mutedDevice { mutedDevice = nil }
        guard mutedDevice == device else { return nil }
        return "\(name ?? "Microphone") is muted"
    }

    @concurrent public static func monitor(
        device: @Sendable () -> AudioDeviceID? = AudioInputDevices.currentDefaultID,
        show: @MainActor @Sendable (String?) -> Void
    ) async {
        let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let queue = DispatchQueue(label: "io.blue.voiceiq.input-mute")
        let listener: AudioObjectPropertyListenerBlock = { _, _ in signal.yield(()) }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                 mScope: kAudioObjectPropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var observed: AudioDeviceID?
        func detach() {
            if let observed { _ = AudioObjectRemovePropertyListenerBlock(observed, &address, queue, listener) }
            observed = nil
        }

        // A call can move its mic without changing the system default. Also
        // refresh for drivers that support readback but send no mute events.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(1))
        timer.setEventHandler { signal.yield(()) }
        timer.resume()
        defer { timer.cancel(); detach() }

        var warning = Self()
        for await _ in changes {
            let input = device()
            if input != observed { detach() }
            guard let input else {
                warning = Self()
                await show(nil)
                continue
            }
            if observed == nil, AudioObjectHasProperty(input, &address),
               AudioObjectAddPropertyListenerBlock(input, &address, queue, listener) == noErr {
                observed = input
            }
            var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(input, &address, 0, nil, &size, &value)
            let muted = readback(status: status, size: size, value: value)
            let name = muted == true || warning.mutedDevice == input ? AudioInputDevices.name(of: input) : nil
            guard !Task.isCancelled, input == device() else { continue }
            await show(warning.update(device: input, name: name, muted: muted))
        }
    }
}
#endif
