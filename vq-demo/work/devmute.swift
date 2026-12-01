import CoreAudio
import Foundation

// Prints mute and volume of every device's output and input scope.
func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ el: UInt32 = 0) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: el)
}
func name(_ id: AudioDeviceID) -> String {
    var a = addr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal); var n: Unmanaged<CFString>?; var s = UInt32(8)
    AudioObjectGetPropertyData(id, &a, 0, nil, &s, &n); return (n?.takeRetainedValue() as String?) ?? "?"
}
var a = addr(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal); var size: UInt32 = 0
AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size)
var ids = [AudioDeviceID](repeating: 0, count: Int(size) / 4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
let setMute = CommandLine.arguments.count > 2 ? (CommandLine.arguments[1], UInt32(CommandLine.arguments[2])!) : nil
for id in ids {
    for (label, scope) in [("out", kAudioObjectPropertyScopeOutput), ("in", kAudioObjectPropertyScopeInput)] {
        for el: UInt32 in [0, 1, 2] {
            var m = addr(kAudioDevicePropertyMute, scope, el); var v: UInt32 = 0; var s = UInt32(4)
            guard AudioObjectHasProperty(id, &m) else { continue }
            if let (n, value) = setMute, n == name(id), label == "out" {
                var nv = value; AudioObjectSetPropertyData(id, &m, 0, nil, 4, &nv)
            }
            AudioObjectGetPropertyData(id, &m, 0, nil, &s, &v)
            var va = addr(kAudioDevicePropertyVolumeScalar, scope, el); var vol: Float32 = -1; var s2 = UInt32(4)
            AudioObjectGetPropertyData(id, &va, 0, nil, &s2, &vol)
            print("\(name(id)) \(label) el\(el) mute=\(v) vol=\(vol)")
        }
    }
}
