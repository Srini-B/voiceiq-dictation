#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Guarded reads of private Objective-C API. Each returns nil (or NO, or an
/// outcome string) when the class, selector or ivar is missing, when its type
/// encoding is not the expected one, or when the call raises. Nil means "carry
/// on without that reading". Key-value coding is not used: it raises on return
/// types it cannot box, and Swift cannot catch that.
@interface VQPrivateRuntime : NSObject

/// A method taking no arguments and returning an object. Works on classes too
/// (class methods).
+ (nullable id)objectFor:(NSString *)selector of:(id)target NS_SWIFT_NAME(object(_:of:));

/// A method taking no arguments and returning a 32- or 64-bit integer, or an
/// NSNumber.
+ (nullable NSNumber *)integerFor:(NSString *)selector of:(id)target NS_SWIFT_NAME(integer(_:of:));

/// A method taking one object and returning BOOL.
+ (nullable NSNumber *)boolFor:(NSString *)selector of:(id)target argument:(id)argument NS_SWIFT_NAME(boolean(_:of:argument:));

/// A method taking no arguments and returning void. YES when it was called and
/// did not raise.
+ (BOOL)perform:(NSString *)selector on:(id)target NS_SWIFT_NAME(perform(_:on:));

/// An object ivar.
+ (nullable id)ivarObject:(NSString *)name of:(id)target NS_SWIFT_NAME(ivarObject(_:of:));

/// The first four bytes of an ivar that is a 32-bit integer or a union or
/// struct (such as a union of bit fields), when the class layout gives it at
/// least four bytes. Its size comes from the layout, not the encoding:
/// `NSGetSizeAndAlignment` raises on a union of bit fields.
+ (nullable NSNumber *)ivarUInt32:(NSString *)name of:(id)target NS_SWIFT_NAME(ivarUInt32(_:of:));

/// Replaces a class method that takes no arguments and returns BOOL with one
/// that returns YES. Returns "installed", "no-class", "no-method" or
/// "wrong-type".
+ (NSString *)replaceClassMethodWithYES:(NSString *)selector ofClass:(nullable Class)cls NS_SWIFT_NAME(replaceClassMethodWithYES(_:of:));

@end

NS_ASSUME_NONNULL_END
