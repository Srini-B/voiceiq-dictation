// What Smart context autocorrect's typing model costs a process, on a Mac with a Neural
// Engine (the iOS Simulator has none, so the keyboard check there runs it on the CPU):
//
//   swiftc -O scripts/keyboard-memory/typing-model.swift -o /tmp/typing-model
//   /tmp/typing-model <HexTypingLM.mlpackage>
//
// Compiles the package (what the app does after its download), then loads it as the keyboard
// does (`.cpuAndNeuralEngine`, never the GPU) and runs one prediction, printing the
// process's phys_footprint (what iOS limits a keyboard by) and its kernel peak at each step,
// and the time of a prediction (median of 20).
import CoreML
import Darwin
import Foundation

func footprint() -> (now: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    guard result == KERN_SUCCESS else { return (0, 0) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}

func report(_ step: String) {
    let (now, peak) = footprint()
    print(String(format: "%-28@ footprint %6.1f MB   peak %6.1f MB", step as NSString, now, peak))
}

guard CommandLine.arguments.count == 2 else {
    print("usage: typing-model <HexTypingLM.mlpackage>")
    exit(2)
}
let package = URL(fileURLWithPath: CommandLine.arguments[1])
report("start")
let compiled = try await MLModel.compileModel(at: package)
defer { try? FileManager.default.removeItem(at: compiled) }
report("compiled")
let configuration = MLModelConfiguration()
configuration.computeUnits = .cpuAndNeuralEngine
let model = try MLModel(contentsOf: compiled, configuration: configuration)
report("loaded")
let ids = try MLMultiArray(shape: [1, 32], dataType: .int32)
let mask = try MLMultiArray(shape: [1, 32], dataType: .int32)
for i in 0..<32 { ids[i] = 0; mask[i] = i == 0 ? 1 : 0 }
let input = try MLDictionaryFeatureProvider(dictionary: ["input_ids": ids, "attention_mask": mask])
_ = try model.prediction(from: input)
report("first prediction")
var times: [Double] = []
for _ in 0..<20 {
    let start = Date()
    _ = try model.prediction(from: input)
    times.append(Date().timeIntervalSince(start) * 1000)
}
report("after 20 predictions")
print(String(format: "prediction median %.1f ms", times.sorted()[10]))
