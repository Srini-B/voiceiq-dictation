#import "VQPrivateRuntime.h"
#import <objc/message.h>
#import <objc/runtime.h>

/// The type code of an encoding, past qualifiers such as `r` (const).
static char VQTypeCode(const char *encoding) {
    if (encoding == NULL) return 0;
    while (*encoding && strchr("rnNoORVA", *encoding)) encoding++;
    return *encoding;
}

/// The instance method (or, on a class, the class method) when it takes
/// `arguments` arguments besides self and _cmd and returns a type in `returns`.
static Method VQMethod(id target, NSString *selector, unsigned arguments, const char *returns) {
    if (target == nil) return NULL;
    Method method = class_getInstanceMethod(object_getClass(target), NSSelectorFromString(selector));
    if (method == NULL || method_getNumberOfArguments(method) != arguments + 2) return NULL;
    char code = 0;
    char *type = method_copyReturnType(method);
    if (type) {
        code = VQTypeCode(type);
        free(type);
    }
    return code != 0 && strchr(returns, code) ? method : NULL;
}

static char VQReturnCode(Method method) {
    char *type = method_copyReturnType(method);
    char code = VQTypeCode(type);
    free(type);
    return code;
}

static Ivar VQIvar(id target, NSString *name, const char *types) {
    if (target == nil) return NULL;
    Ivar ivar = class_getInstanceVariable(object_getClass(target), name.UTF8String);
    if (ivar == NULL) return NULL;
    char code = VQTypeCode(ivar_getTypeEncoding(ivar));
    return code != 0 && strchr(types, code) ? ivar : NULL;
}

@implementation VQPrivateRuntime

+ (id)objectFor:(NSString *)selector of:(id)target {
    Method method = VQMethod(target, selector, 0, "@");
    if (method == NULL) return nil;
    @try {
        return ((id (*)(id, SEL))method_getImplementation(method))(target, method_getName(method));
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (NSNumber *)integerFor:(NSString *)selector of:(id)target {
    Method method = VQMethod(target, selector, 0, "iIlLqQ@");
    if (method == NULL) return nil;
    IMP imp = method_getImplementation(method);
    SEL sel = method_getName(method);
    @try {
        switch (VQReturnCode(method)) {
        case 'i': case 'l': return @(((int32_t (*)(id, SEL))imp)(target, sel));
        case 'I': case 'L': return @(((uint32_t (*)(id, SEL))imp)(target, sel));
        case 'q': return @(((int64_t (*)(id, SEL))imp)(target, sel));
        case 'Q': return @(((uint64_t (*)(id, SEL))imp)(target, sel));
        default: {
            id value = ((id (*)(id, SEL))imp)(target, sel);
            return [value isKindOfClass:[NSNumber class]] ? value : nil;
        }
        }
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (NSNumber *)boolFor:(NSString *)selector of:(id)target argument:(id)argument {
    Method method = VQMethod(target, selector, 1, "Bc");
    if (method == NULL) return nil;
    char *argumentType = method_copyArgumentType(method, 2);
    char code = VQTypeCode(argumentType);
    free(argumentType);
    if (code != '@') return nil;
    IMP imp = method_getImplementation(method);
    SEL sel = method_getName(method);
    @try {
        if (VQReturnCode(method) == 'B') return @(((bool (*)(id, SEL, id))imp)(target, sel, argument));
        return @(((signed char (*)(id, SEL, id))imp)(target, sel, argument) != 0);
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (BOOL)perform:(NSString *)selector on:(id)target {
    Method method = VQMethod(target, selector, 0, "v");
    if (method == NULL) return NO;
    @try {
        ((void (*)(id, SEL))method_getImplementation(method))(target, method_getName(method));
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (id)ivarObject:(NSString *)name of:(id)target {
    Ivar ivar = VQIvar(target, name, "@");
    return ivar ? object_getIvar(target, ivar) : nil;
}

+ (NSNumber *)ivarUInt32:(NSString *)name of:(id)target {
    Ivar ivar = VQIvar(target, name, "iI({");
    if (ivar == NULL) return nil;
    Class cls = object_getClass(target);
    ptrdiff_t offset = ivar_getOffset(ivar);
    size_t end = class_getInstanceSize(cls);
    for (Class level = cls; level != Nil; level = class_getSuperclass(level)) {
        unsigned count = 0;
        Ivar *ivars = class_copyIvarList(level, &count);
        for (unsigned index = 0; index < count; index++) {
            ptrdiff_t other = ivar_getOffset(ivars[index]);
            if (other > offset && (size_t)other < end) end = (size_t)other;
        }
        free(ivars);
    }
    if (offset < 0 || end < (size_t)offset || end - (size_t)offset < sizeof(uint32_t)) return nil;
    uint32_t value;
    memcpy(&value, (const char *)(__bridge const void *)target + offset, sizeof value);
    return @(value);
}

+ (NSString *)replaceClassMethodWithYES:(NSString *)selector ofClass:(Class)cls {
    if (cls == Nil) return @"no-class";
    Method method = class_getClassMethod(cls, NSSelectorFromString(selector));
    if (method == NULL) return @"no-method";
    char code = VQReturnCode(method);
    if (method_getNumberOfArguments(method) != 2 || (code != 'B' && code != 'c')) return @"wrong-type";
    // On the class itself, never on a superclass it inherits the method from.
    class_replaceMethod(object_getClass(cls), method_getName(method),
                        imp_implementationWithBlock(^BOOL(id _self) { return YES; }), method_getTypeEncoding(method));
    return @"installed";
}

@end
