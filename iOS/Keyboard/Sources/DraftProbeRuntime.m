#import "DraftProbeRuntime.h"

#if DEBUG && TARGET_OS_SIMULATOR

#import <objc/runtime.h>
#import <UIKit/UIKit.h>

static NSString *VIQScalar(const char *type, const void *bytes) {
    switch (type[0]) {
        case 'c': return [NSString stringWithFormat:@"%d", *(const char *)bytes];
        case 'B': return *(const bool *)bytes ? @"YES" : @"NO";
        case 'i': return [NSString stringWithFormat:@"%d", *(const int *)bytes];
        case 'I': return [NSString stringWithFormat:@"%u", *(const unsigned int *)bytes];
        case 's': return [NSString stringWithFormat:@"%d", *(const short *)bytes];
        case 'S': return [NSString stringWithFormat:@"%u", *(const unsigned short *)bytes];
        case 'q': return [NSString stringWithFormat:@"%lld", *(const long long *)bytes];
        case 'Q': return [NSString stringWithFormat:@"%llu", *(const unsigned long long *)bytes];
        case 'l': return [NSString stringWithFormat:@"%ld", *(const long *)bytes];
        case 'L': return [NSString stringWithFormat:@"%lu", *(const unsigned long *)bytes];
        case 'd': return [NSString stringWithFormat:@"%g", *(const double *)bytes];
        case 'f': return [NSString stringWithFormat:@"%g", *(const float *)bytes];
        default: break;
    }
    if (type[0] == '(') return [NSString stringWithFormat:@"0x%llx", *(const unsigned long long *)bytes];
    if (strncmp(type, "{_NSRange=", 10) == 0) return NSStringFromRange(*(const NSRange *)bytes);
    return [NSString stringWithFormat:@"<%s>", type];
}

/// The document state an `_UIInputViewControllerState` carries, as strings.
static NSDictionary *VIQStateFields(id state) {
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    @try {
        id document = [state valueForKey:@"documentState"];
        for (NSString *key in @[@"contextBeforeInput", @"contextAfterInput", @"markedText", @"selectedText"]) {
            id value = [document valueForKey:key];
            if ([value isKindOfClass:[NSString class]]) fields[key] = value;
        }
        id identifier = [state valueForKey:@"documentIdentifier"];
        if ([identifier isKindOfClass:[NSUUID class]]) fields[@"documentIdentifier"] = [identifier UUIDString];
    } @catch (NSException *exception) {
        fields[@"exception"] = exception.reason ?: exception.name;
    }
    return fields;
}

static id VIQLastState;

id VIQProbeLastState(void) { return VIQLastState; }

static BOOL VIQIsLeaf(id value) {
    for (Class c in @[[NSString class], [NSNumber class], [NSUUID class], [NSURL class], [NSDate class],
                      [NSData class], [NSAttributedString class], [NSLocale class]])
        if ([value isKindOfClass:c]) return YES;
    return NO;
}

static void VIQFlatten(id object, NSInteger depth, NSString *path, NSMutableDictionary *out, NSMutableSet *seen) {
    if (!object) { out[path] = @"nil"; return; }
    NSString *cls = NSStringFromClass(object_getClass(object));
    if (VIQIsLeaf(object)) { out[path] = [NSString stringWithFormat:@"%@", object]; return; }
    NSValue *key = [NSValue valueWithPointer:(__bridge void *)object];
    if ([seen containsObject:key] || depth < 0) { out[path] = [NSString stringWithFormat:@"<%@>", cls]; return; }
    [seen addObject:key];
    if ([object isKindOfClass:[UIView class]] || ([object isKindOfClass:[UIViewController class]] && [path containsString:@"."])
        || [object isKindOfClass:[UIImage class]] || [object isKindOfClass:[UIColor class]] || [object isKindOfClass:[UIFont class]]) {
        out[path] = [NSString stringWithFormat:@"<%@>", cls];
        if (![object isKindOfClass:[UIView class]]) return;
        return;
    }
    if ([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSSet class]] || [object isKindOfClass:[NSOrderedSet class]]) {
        NSArray *items = [object isKindOfClass:[NSArray class]] ? object : [object allObjects];
        out[[path stringByAppendingString:@".@count"]] = [NSString stringWithFormat:@"%lu", (unsigned long)items.count];
        for (NSUInteger i = 0; i < MIN(items.count, 24); i++)
            VIQFlatten(items[i], depth - 1, [NSString stringWithFormat:@"%@[%lu]", path, (unsigned long)i], out, seen);
        return;
    }
    if ([object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = object;
        out[[path stringByAppendingString:@".@count"]] = [NSString stringWithFormat:@"%lu", (unsigned long)dict.count];
        for (id k in dict) VIQFlatten(dict[k], depth - 1, [NSString stringWithFormat:@"%@{%@}", path, k], out, seen);
        return;
    }
    out[[path stringByAppendingString:@".@class"]] = cls;
    for (Class c = object_getClass(object); c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            NSString *sub = [NSString stringWithFormat:@"%@.%s", path, ivar_getName(ivars[i])];
            if (type[0] == '@') {
                VIQFlatten(object_getIvar(object, ivars[i]), depth - 1, sub, out, seen);
            } else {
                const void *bytes = (const char *)(__bridge void *)object + ivar_getOffset(ivars[i]);
                out[sub] = VIQScalar(type, bytes);
            }
        }
        free(ivars);
    }
}

NSDictionary *VIQProbeFlatten(id object, NSInteger depth, NSString *prefix) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    @try { VIQFlatten(object, depth, prefix, out, [NSMutableSet set]); }
    @catch (NSException *exception) { out[prefix] = [NSString stringWithFormat:@"<exception %@>", exception.reason]; }
    return out;
}

BOOL VIQProbeHook(Class cls, NSString *selectorName, void (^handler)(NSString *argument, NSDictionary *fields)) {
    SEL selector = NSSelectorFromString(selectorName);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) return NO;
    typedef void (*Original)(id, SEL, id);
    Original original = (Original)method_getImplementation(method);
    IMP replacement = imp_implementationWithBlock(^(id receiver, id argument) {
        VIQLastState = argument;
        handler([argument description] ?: @"nil", VIQStateFields(argument));
        original(receiver, selector, argument);
    });
    method_setImplementation(method, replacement);
    return YES;
}

void VIQProbeHookWrites(Class cls, void (^handler)(NSString *call, NSString *argument)) {
    {
        SEL selector = @selector(insertText:);
        Method method = class_getInstanceMethod(cls, selector);
        typedef void (*Original)(id, SEL, id);
        Original original = (Original)method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^(id receiver, NSString *text) {
            handler(@"insertText", text ?: @"");
            original(receiver, selector, text);
        }));
    }
    {
        SEL selector = @selector(setMarkedText:selectedRange:);
        Method method = class_getInstanceMethod(cls, selector);
        typedef void (*Original)(id, SEL, id, NSRange);
        Original original = (Original)method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^(id receiver, NSString *text, NSRange range) {
            handler(@"setMarkedText", text ?: @"");
            original(receiver, selector, text, range);
        }));
    }
    {
        SEL selector = @selector(adjustTextPositionByCharacterOffset:);
        Method method = class_getInstanceMethod(cls, selector);
        typedef void (*Original)(id, SEL, NSInteger);
        Original original = (Original)method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^(id receiver, NSInteger offset) {
            handler(@"adjustTextPosition", [NSString stringWithFormat:@"%ld", (long)offset]);
            original(receiver, selector, offset);
        }));
    }
    for (NSString *name in @[@"deleteBackward", @"unmarkText"]) {
        SEL selector = NSSelectorFromString(name);
        Method method = class_getInstanceMethod(cls, selector);
        typedef void (*Original)(id, SEL);
        Original original = (Original)method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^(id receiver) {
            handler(name, @"");
            original(receiver, selector);
        }));
    }
}

NSString *VIQProbeDescribeProtocol(NSString *name) {
    Protocol *protocol = objc_getProtocol(name.UTF8String);
    if (!protocol) return @"<no such protocol>";
    NSMutableString *out = [NSMutableString string];
    for (int required = 1; required >= 0; required--) {
        unsigned int count = 0;
        struct objc_method_description *methods = protocol_copyMethodDescriptionList(protocol, required, YES, &count);
        for (unsigned int i = 0; i < count; i++)
            [out appendFormat:@"%@ -%s %s\n", required ? @"required" : @"optional", sel_getName(methods[i].name), methods[i].types];
        free(methods);
    }
    return out;
}

NSString *VIQProbeDescribeClass(Class cls) {
    NSMutableString *out = [NSMutableString string];
    for (Class c = cls; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        [out appendFormat:@"class %s\n", class_getName(c)];
        unsigned int count = 0;
        Protocol *__unsafe_unretained *protocols = class_copyProtocolList(c, &count);
        for (unsigned int i = 0; i < count; i++) [out appendFormat:@"  protocol %s\n", protocol_getName(protocols[i])];
        free(protocols);
        objc_property_t *properties = class_copyPropertyList(c, &count);
        for (unsigned int i = 0; i < count; i++)
            [out appendFormat:@"  property %s %s\n", property_getName(properties[i]), property_getAttributes(properties[i])];
        free(properties);
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++)
            [out appendFormat:@"  ivar %s %s\n", ivar_getName(ivars[i]), ivar_getTypeEncoding(ivars[i])];
        free(ivars);
        Method *methods = class_copyMethodList(c, &count);
        for (unsigned int i = 0; i < count; i++)
            [out appendFormat:@"  method -%s %s\n", sel_getName(method_getName(methods[i])), method_getTypeEncoding(methods[i])];
        free(methods);
        methods = class_copyMethodList(object_getClass((id)c), &count);
        for (unsigned int i = 0; i < count; i++)
            [out appendFormat:@"  method +%s\n", sel_getName(method_getName(methods[i]))];
        free(methods);
    }
    return out;
}

static void VIQDescribeIvars(id object, NSInteger depth, NSString *indent, NSMutableString *out, NSMutableSet *seen) {
    if (!object || [seen containsObject:[NSValue valueWithPointer:(__bridge void *)object]]) return;
    [seen addObject:[NSValue valueWithPointer:(__bridge void *)object]];
    for (Class c = object_getClass(object); c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            const char *name = ivar_getName(ivars[i]);
            if (type[0] == '@') {
                id value = object_getIvar(object, ivars[i]);
                NSString *text = value ? [[value description] stringByReplacingOccurrencesOfString:@"\n" withString:@"\n  " ] : @"nil";
                [out appendFormat:@"%@%s.%s (%s) = %@\n", indent, class_getName(c), name, type, text];
                if (value && depth > 0 && ![value isKindOfClass:[NSString class]] && ![value isKindOfClass:[NSNumber class]])
                    VIQDescribeIvars(value, depth - 1, [indent stringByAppendingString:@"    "], out, seen);
            } else {
                const void *bytes = (const char *)(__bridge void *)object + ivar_getOffset(ivars[i]);
                [out appendFormat:@"%@%s.%s (%s) = %@\n", indent, class_getName(c), name, type, VIQScalar(type, bytes)];
            }
        }
        free(ivars);
    }
}

NSString *VIQProbeDescribeIvars(id object, NSInteger depth) {
    NSMutableString *out = [NSMutableString string];
    VIQDescribeIvars(object, depth, @"", out, [NSMutableSet set]);
    return out;
}

id VIQProbeValueForKeyPath(id object, NSString *keyPath) {
    @try {
        return [object valueForKeyPath:keyPath];
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"<exception %@: %@>", exception.name, exception.reason];
    }
}

NSString *VIQProbeSetValue(id object, NSString *keyPath, id value) {
    @try {
        [object setValue:value forKeyPath:keyPath];
        return nil;
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"<exception %@: %@>", exception.name, exception.reason];
    }
}

id VIQProbePerform(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) return nil;
    NSMethodSignature *signature = [object methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 2) return @"<takes arguments>";
    @try {
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
        invocation.target = object;
        invocation.selector = selector;
        [invocation invoke];
        const char *type = signature.methodReturnType;
        if (type[0] == 'v') return @"<void>";
        if (type[0] == '@') {
            __unsafe_unretained id result = nil;
            [invocation getReturnValue:&result];
            return result ?: @"nil";
        }
        NSUInteger length = signature.methodReturnLength;
        void *bytes = calloc(1, length);
        [invocation getReturnValue:bytes];
        NSString *text = VIQScalar(type, bytes);
        free(bytes);
        return text;
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"<exception %@: %@>", exception.name, exception.reason];
    }
}

#endif
