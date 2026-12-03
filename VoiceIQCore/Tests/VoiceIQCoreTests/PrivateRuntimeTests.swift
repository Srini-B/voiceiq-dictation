import Foundation
import ObjectiveC
import VoiceIQObjC
import XCTest

/// The keyboard and the iPhone app read private API only through
/// `VQPrivateRuntime`. Each read must give nil, not a crash, when the selector
/// or ivar is missing, its type changed, or the call raises. The classes here
/// are built at run time with the exact type encodings of each case.
final class PrivateRuntimeTests: XCTestCase {
    private typealias Getter = @convention(block) (AnyObject) -> AnyObject?
    private let raiser: Getter = { _ in
        NSException(name: .internalInconsistencyException, reason: "test", userInfo: nil).raise()
        return nil
    }

    private func makeClass(
        ivars: [(name: String, size: Int, alignment: UInt8, types: String)] = [],
        methods: [(selector: String, block: Any, types: String)] = [],
        classMethods: [(selector: String, block: Any, types: String)] = []
    ) -> NSObject.Type {
        let name = "VQPrivateRuntimeTest_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let cls: AnyClass = objc_allocateClassPair(NSObject.self, name, 0)!
        for ivar in ivars {
            XCTAssertTrue(class_addIvar(cls, ivar.name, ivar.size, ivar.alignment, ivar.types))
        }
        for method in methods {
            XCTAssertTrue(class_addMethod(cls, NSSelectorFromString(method.selector),
                                          imp_implementationWithBlock(method.block), method.types))
        }
        objc_registerClassPair(cls)
        for method in classMethods {
            XCTAssertTrue(class_addMethod(object_getClass(cls), NSSelectorFromString(method.selector),
                                          imp_implementationWithBlock(method.block), method.types))
        }
        return cls as! NSObject.Type
    }

    func testObjectReadsAnObjectGetterAndNothingElse() {
        let name: Getter = { _ in "Notes" as NSString }
        let number: @convention(block) (AnyObject) -> Double = { _ in 2.5 }
        // A union of bit fields: the return type key-value coding raises on.
        let union: @convention(block) (AnyObject) -> UInt32 = { _ in 7 }
        let target = makeClass(methods: [
            ("name", name, "@@:"), ("number", number, "d@:"),
            ("mask", union, "(?=I{?=b1b1b30})@:"), ("boom", raiser, "@@:"),
        ]).init()

        XCTAssertEqual(VQPrivateRuntime.object("name", of: target) as? String, "Notes")
        XCTAssertNil(VQPrivateRuntime.object("missing", of: target))
        XCTAssertNil(VQPrivateRuntime.object("number", of: target))
        XCTAssertNil(VQPrivateRuntime.object("mask", of: target))
        XCTAssertNil(VQPrivateRuntime.object("boom", of: target))
    }

    func testObjectReadsAClassMethod() {
        let shared: Getter = { _ in "client" as NSString }
        let cls = makeClass(classMethods: [("shared", shared, "@@:"), ("boom", raiser, "@@:")])

        let classObject: AnyObject = cls
        XCTAssertEqual(VQPrivateRuntime.object("shared", of: classObject) as? String, "client")
        XCTAssertNil(VQPrivateRuntime.object("boom", of: classObject))
        XCTAssertNil(VQPrivateRuntime.object("missing", of: classObject))
    }

    func testIntegerKeepsSignAndWidth() {
        let pid: @convention(block) (AnyObject) -> Int32 = { _ in -7 }
        let wide: @convention(block) (AnyObject) -> Int64 = { _ in 1 << 40 }
        let boxed: Getter = { _ in NSNumber(value: 42) }
        let text: Getter = { _ in "42" as NSString }
        let half: @convention(block) (AnyObject) -> Int16 = { _ in 3 }
        let target = makeClass(methods: [
            ("pid", pid, "i@:"), ("wide", wide, "q@:"), ("boxed", boxed, "@@:"),
            ("text", text, "@@:"), ("half", half, "s@:"), ("boom", raiser, "i@:"),
        ]).init()

        XCTAssertEqual(VQPrivateRuntime.integer("pid", of: target)?.intValue, -7)
        XCTAssertEqual(VQPrivateRuntime.integer("wide", of: target)?.int64Value, 1 << 40)
        XCTAssertEqual(VQPrivateRuntime.integer("boxed", of: target)?.intValue, 42)
        XCTAssertNil(VQPrivateRuntime.integer("text", of: target))
        XCTAssertNil(VQPrivateRuntime.integer("half", of: target))
        XCTAssertNil(VQPrivateRuntime.integer("missing", of: target))
        XCTAssertNil(VQPrivateRuntime.integer("boom", of: target))
    }

    func testBoolPassesTheArgumentAndChecksItsType() {
        let open: @convention(block) (AnyObject, NSString) -> Bool = { _, id in id == "io.example.notes" }
        let wrongReturn: @convention(block) (AnyObject, NSString) -> AnyObject? = { _, _ in nil }
        let wrongArgument: @convention(block) (AnyObject, Int32) -> Bool = { _, _ in true }
        let boom: @convention(block) (AnyObject, NSString) -> Bool = { _, _ in
            NSException(name: .internalInconsistencyException, reason: "test", userInfo: nil).raise()
            return true
        }
        let target = makeClass(methods: [
            ("open:", open, "B@:@"), ("wrongReturn:", wrongReturn, "@@:@"),
            ("wrongArgument:", wrongArgument, "B@:i"), ("boom:", boom, "B@:@"),
        ]).init()

        XCTAssertEqual(VQPrivateRuntime.boolean("open:", of: target, argument: "io.example.notes" as NSString)?.boolValue, true)
        XCTAssertEqual(VQPrivateRuntime.boolean("open:", of: target, argument: "io.example.mail" as NSString)?.boolValue, false)
        XCTAssertNil(VQPrivateRuntime.boolean("wrongReturn:", of: target, argument: "x" as NSString))
        XCTAssertNil(VQPrivateRuntime.boolean("wrongArgument:", of: target, argument: "x" as NSString))
        XCTAssertNil(VQPrivateRuntime.boolean("boom:", of: target, argument: "x" as NSString))
        XCTAssertNil(VQPrivateRuntime.boolean("missing:", of: target, argument: "x" as NSString))
    }

    func testPerformCallsOnlyAVoidMethod() {
        var calls = 0
        let start: @convention(block) (AnyObject) -> Void = { _ in calls += 1 }
        let returnsObject: Getter = { _ in calls += 100; return nil }
        let boom: @convention(block) (AnyObject) -> Void = { _ in
            NSException(name: .internalInconsistencyException, reason: "test", userInfo: nil).raise()
        }
        let target = makeClass(methods: [
            ("start", start, "v@:"), ("returnsObject", returnsObject, "@@:"), ("boom", boom, "v@:"),
        ]).init()

        XCTAssertTrue(VQPrivateRuntime.perform("start", on: target))
        XCTAssertFalse(VQPrivateRuntime.perform("returnsObject", on: target))
        XCTAssertFalse(VQPrivateRuntime.perform("boom", on: target))
        XCTAssertFalse(VQPrivateRuntime.perform("missing", on: target))
        XCTAssertEqual(calls, 1)
    }

    /// The measured chain: `_controllerState` (object) holds
    /// `_textInputTraits` (object) whose `_auxMask` is a 4-byte union of bit
    /// fields.
    func testIvarsReadTheMeasuredLayoutAndRefuseOthers() throws {
        let traitsClass = makeClass(ivars: [
            ("_auxMask", 4, 2, "(?=\"flags\"I\"bits\"{?=b1b1b30})"), ("_after", 8, 3, "q"),
            ("_short", 2, 1, "(?=S{?=b1b15})"), ("_shortAfter", 2, 1, "S"),
            ("_pointer", 8, 3, "^v"), ("_name", 8, 3, "@\"NSString\""),
        ])
        let traits = traitsClass.init()
        let mask = try XCTUnwrap(class_getInstanceVariable(traitsClass, "_auxMask"))
        Unmanaged.passUnretained(traits).toOpaque().advanced(by: ivar_getOffset(mask))
            .storeBytes(of: UInt32(0x8000_0021), as: UInt32.self)
        let stateClass = makeClass(ivars: [("_textInputTraits", 8, 3, "@"), ("_count", 8, 3, "q")])
        let state = stateClass.init()
        object_setIvar(state, try XCTUnwrap(class_getInstanceVariable(stateClass, "_textInputTraits")), traits)

        let read = try XCTUnwrap(VQPrivateRuntime.ivarObject("_textInputTraits", of: state))
        XCTAssertTrue((read as AnyObject) === traits)
        XCTAssertEqual(VQPrivateRuntime.ivarUInt32("_auxMask", of: read)?.uint32Value, 0x8000_0021)

        XCTAssertNil(VQPrivateRuntime.ivarObject("_count", of: state))
        XCTAssertNil(VQPrivateRuntime.ivarObject("_missing", of: state))
        XCTAssertNil(VQPrivateRuntime.ivarUInt32("_short", of: traits), "two bytes in the layout")
        XCTAssertNil(VQPrivateRuntime.ivarUInt32("_pointer", of: traits))
        XCTAssertNil(VQPrivateRuntime.ivarUInt32("_name", of: traits))
        XCTAssertNil(VQPrivateRuntime.ivarUInt32("_missing", of: traits))
        withExtendedLifetime(traits) {}
    }

    func testReplaceClassMethodWithYESOnlyForABoolGetter() {
        let no: @convention(block) (AnyObject) -> Bool = { _ in false }
        let object: Getter = { _ in nil }
        let cls = makeClass(classMethods: [("enabled", no, "B@:"), ("other", object, "@@:")])
        typealias Enabled = @convention(c) (AnyObject, Selector) -> Bool
        func enabled() -> Bool {
            let selector = NSSelectorFromString("enabled")
            let imp = method_getImplementation(class_getClassMethod(cls, selector)!)
            return unsafeBitCast(imp, to: Enabled.self)(cls, selector)
        }

        XCTAssertEqual(VQPrivateRuntime.replaceClassMethodWithYES("other", of: cls), "wrong-type")
        XCTAssertEqual(VQPrivateRuntime.replaceClassMethodWithYES("missing", of: cls), "no-method")
        XCTAssertEqual(VQPrivateRuntime.replaceClassMethodWithYES("enabled", of: nil), "no-class")
        XCTAssertFalse(enabled())
        XCTAssertEqual(VQPrivateRuntime.replaceClassMethodWithYES("enabled", of: cls), "installed")
        XCTAssertTrue(enabled())
    }

    /// A subclass that inherits the method gets the override; its superclass keeps its own.
    func testReplaceClassMethodWithYESLeavesTheSuperclassAlone() {
        let no: @convention(block) (AnyObject) -> Bool = { _ in false }
        let base = makeClass(classMethods: [("enabled", no, "B@:")])
        let name = "VQPrivateRuntimeSub_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let sub: AnyClass = objc_allocateClassPair(base, name, 0)!
        objc_registerClassPair(sub)
        typealias Enabled = @convention(c) (AnyObject, Selector) -> Bool
        func enabled(_ cls: AnyClass) -> Bool {
            let selector = NSSelectorFromString("enabled")
            return unsafeBitCast(method_getImplementation(class_getClassMethod(cls, selector)!), to: Enabled.self)(cls, selector)
        }

        XCTAssertEqual(VQPrivateRuntime.replaceClassMethodWithYES("enabled", of: sub), "installed")
        XCTAssertTrue(enabled(sub))
        XCTAssertFalse(enabled(base))
    }
}
