import CoreAudio
import Foundation

// usage: setinput            -> prints current default input name
//        setinput "<name>"   -> sets default input to the device with that name
func prop(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func name(_ id: AudioDeviceID) -> String {
    var a = prop(kAudioObjectPropertyName); var n: Unmanaged<CFString>?; var s = UInt32(MemoryLayout<CFString?>.size)
    AudioObjectGetPropertyData(id, &a, 0, nil, &s, &n); return (n?.takeRetainedValue() as String?) ?? "?"
}
var a = prop(kAudioHardwarePropertyDevices); var size: UInt32 = 0
AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size)
var ids = [AudioDeviceID](repeating: 0, count: Int(size) / 4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
var d = prop(kAudioHardwarePropertyDefaultInputDevice)
if CommandLine.arguments.count > 1 {
    guard var id = ids.first(where: { name($0) == CommandLine.arguments[1] }) else { print("not found"); exit(1) }
    let st = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &d, 0, nil, 4, &id)
    print(st == 0 ? "set" : "error \(st)")
}
var cur: AudioDeviceID = 0; var s4: UInt32 = 4
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &d, 0, nil, &s4, &cur)
print("default input: \(name(cur))")
