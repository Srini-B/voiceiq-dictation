// Sends a memory warning to one simulator through CoreSimulator's
// -[SimDevice simulateMemoryWarning], as Simulator's Debug › Simulate Memory
// Warning does: memwarn UDID DEVELOPER_DIR
import Foundation

dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/CoreSimulator", RTLD_NOW)
let udid = CommandLine.arguments[1]
let developerDir = CommandLine.arguments[2]
let contextClass: AnyObject = NSClassFromString("SimServiceContext")!
let context = contextClass.perform(NSSelectorFromString("sharedServiceContextForDeveloperDir:error:"),
                                   with: developerDir, with: nil)!.takeUnretainedValue()
let set = context.perform(NSSelectorFromString("defaultDeviceSetWithError:"), with: nil)!.takeUnretainedValue()
let devices = set.value(forKey: "devicesByUDID") as! NSDictionary
let device = devices[NSUUID(uuidString: udid)!] as AnyObject
_ = device.perform(NSSelectorFromString("simulateMemoryWarning"))
print("memory warning sent to", device.value(forKey: "name") ?? udid)
