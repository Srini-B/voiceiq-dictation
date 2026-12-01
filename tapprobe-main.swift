// TapProbe: which Core Audio process tap hears a browser's sound.
// Build: swiftc -O -o tapprobe main.swift -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework AppKit
// Usage: tapprobe list BUNDLE_ID
//        tapprobe tap SECONDS global|matched|output|each|exclude BUNDLE_ID
// Prints each Core Audio process object and, per tap variant, the RMS and
// peak dBFS it heard. Chrome must be playing sound during `tap`.
import AppKit
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

func prop<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ zero: T,
             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var value = zero, size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
}

func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr else { return [] }
    return list
}

func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var value: CFString = "" as CFString, size = UInt32(MemoryLayout<CFString>.size)
    return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) } == noErr ? value as String : nil
}

let responsible: (@convention(c) (pid_t) -> pid_t)? = {
    guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
    return unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
}()

func path(_ pid: pid_t) -> String {
    var buffer = [CChar](repeating: 0, count: 4096)
    return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : "?"
}

struct Proc { let object: AudioObjectID; let pid: pid_t; let bundle: String; let path: String; let out: Bool; let input: Bool; let devices: [AudioObjectID]; let ours: Bool }

func processes(bundleID: String) -> [Proc] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    let pids = Set(apps.map(\.processIdentifier))
    return objects(system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
        guard let pid = prop(object, kAudioProcessPropertyPID, pid_t(0)) else { return nil }
        let bundle = string(object, kAudioProcessPropertyBundleID) ?? ""
        let owner = responsible?(pid)
        let ours = pids.contains(pid) || owner.map(pids.contains) == true || bundle == bundleID || bundle.hasPrefix(bundleID + ".helper")
        return Proc(object: object, pid: pid, bundle: bundle, path: path(pid),
                    out: (prop(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0,
                    input: (prop(object, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 0) != 0,
                    devices: objects(object, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput), ours: ours)
    }
}

func deviceName(_ id: AudioObjectID) -> String { "\(id):\(string(id, kAudioObjectPropertyName) ?? "?")" }

final class Meter: @unchecked Sendable { var sum: Double = 0; var count = 0; var peak: Float = 0; var buffers = 0 }

@available(macOS 14.2, *)
func measure(_ description: CATapDescription, seconds: Double) -> String {
    description.uuid = UUID(); description.muteBehavior = .unmuted
    var tap = AudioObjectID(kAudioObjectUnknown)
    var status = AudioHardwareCreateProcessTap(description, &tap)
    guard status == noErr else { return "create tap failed \(status)" }
    defer { AudioHardwareDestroyProcessTap(tap) }
    let aggregate: [String: Any] = [
        kAudioAggregateDeviceNameKey: "TapProbe", kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
    ]
    var device = AudioObjectID(kAudioObjectUnknown)
    status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
    guard status == noErr else { return "create aggregate failed \(status)" }
    defer { AudioHardwareDestroyAggregateDevice(device) }
    let meter = Meter()
    var proc: AudioDeviceIOProcID?
    status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, DispatchQueue(label: "tap")) { _, input, _, _, _ in
        meter.buffers += 1
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buffer.mData else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            for i in 0..<Int(buffer.mDataByteSize) / 4 { let s = samples[i]; meter.sum += Double(s * s); meter.count += 1; meter.peak = max(meter.peak, abs(s)) }
        }
    }
    guard status == noErr, let proc else { return "ioproc failed \(status)" }
    status = AudioDeviceStart(device, proc)
    guard status == noErr else { return "start failed \(status)" }
    Thread.sleep(forTimeInterval: seconds)
    AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc)
    let rms = meter.count > 0 ? sqrt(meter.sum / Double(meter.count)) : 0
    let db = { (x: Double) in x > 0 ? String(format: "%.1f dBFS", 20 * log10(x)) : "-inf" }
    return "buffers \(meter.buffers), rms \(db(rms)), peak \(db(Double(meter.peak)))"
}

let args = CommandLine.arguments
guard #available(macOS 14.2, *), args.count >= 3 else { print("usage: see header"); exit(1) }
let defaultOut = prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)) ?? 0
print("default output \(deviceName(defaultOut))")
if args[1] == "list" {
    for p in processes(bundleID: args[2]) where p.ours || p.out {
        print("\(p.ours ? "MATCH" : "     ") obj \(p.object) pid \(p.pid) out \(p.out) in \(p.input) bundle \(p.bundle) devices \(p.devices.map(deviceName)) \(p.path)")
    }
    exit(0)
}
let seconds = Double(args[2]) ?? 5, mode = args[3], bundleID = args[4]
let all = processes(bundleID: bundleID), ours = all.filter(\.ours)
switch mode {
case "global": print("global:", measure(CATapDescription(stereoGlobalTapButExcludeProcesses: []), seconds: seconds))
case "matched": print("matched \(ours.count):", measure(CATapDescription(stereoMixdownOfProcesses: ours.map(\.object)), seconds: seconds))
case "output":
    let playing = ours.filter(\.out)
    print("playing \(playing.map(\.pid)):", measure(CATapDescription(stereoMixdownOfProcesses: playing.map(\.object)), seconds: seconds))
case "each":
    for p in ours { print("pid \(p.pid) out \(p.out) \((p.path as NSString).lastPathComponent):", measure(CATapDescription(stereoMixdownOfProcesses: [p.object]), seconds: seconds)) }
case "exclude":
    print("all but non-matched:", measure(CATapDescription(stereoGlobalTapButExcludeProcesses: all.filter { !$0.ours }.map(\.object)), seconds: seconds))
default: print("unknown mode")
}
