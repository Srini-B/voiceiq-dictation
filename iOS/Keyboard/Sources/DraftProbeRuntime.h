#import <Foundation/Foundation.h>

// Objective-C runtime reads for the draft probe (DraftProbe.swift). Debug
// Simulator builds only: Release and device builds compile none of it.
#if DEBUG && TARGET_OS_SIMULATOR

NS_ASSUME_NONNULL_BEGIN

/// The class chain, methods, properties and ivars of `cls` and its
/// superclasses up to NSObject.
NSString *VIQProbeDescribeClass(Class cls);

/// The methods of the protocol named `name`, required and optional.
NSString *VIQProbeDescribeProtocol(NSString *name);

/// Each ivar of `object` with its value (objects by `description`, numbers
/// and BOOLs as numbers), and the ivars of object ivars down to `depth`.
NSString *VIQProbeDescribeIvars(id object, NSInteger depth);

/// `valueForKeyPath:`, or a string naming the exception it raised.
id _Nullable VIQProbeValueForKeyPath(id object, NSString *keyPath);

/// `setValue:forKeyPath:`; nil, or a string naming the exception it raised.
NSString *_Nullable VIQProbeSetValue(id object, NSString *keyPath, id _Nullable value);

/// A zero-argument message to `object`; its object result, or a string
/// naming the exception. Nil when `object` does not respond.
id _Nullable VIQProbePerform(id object, NSString *selector);

/// Replaces `selector` (one object argument, no result) on `cls` with one
/// that calls `handler` with the argument's description and the document
/// state it carries (`contextBeforeInput`, `contextAfterInput`, `markedText`,
/// `selectedText`, `documentIdentifier`; absent keys were nil), then the
/// original. False when `cls` has no such method.
BOOL VIQProbeHook(Class cls, NSString *selector, void (^handler)(NSString *argument, NSDictionary<NSString *, NSString *> *fields));

/// Logs every call of the proxy's writes (`insertText:`, `deleteBackward`,
/// `setMarkedText:selectedRange:`, `unmarkText`, `adjustTextPositionByCharacterOffset:`)
/// on `cls` through `handler`, with the call's argument, before the original.
void VIQProbeHookWrites(Class cls, void (^handler)(NSString *call, NSString *argument));

/// The last `_UIInputViewControllerState` the host pushed.
id _Nullable VIQProbeLastState(void);
/// Every ivar under `object` to `depth` levels, as key path to value.
NSDictionary<NSString *, NSString *> *VIQProbeFlatten(id _Nullable object, NSInteger depth, NSString *prefix);

NS_ASSUME_NONNULL_END

#endif
