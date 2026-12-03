// Adapted from Dictus (github.com/getdictus/dictus-ios, MIT License,
// Copyright (c) 2026 PIVI Solutions). See THIRD_PARTY_NOTICES.md.

#import "HostArbiterActivation.h"
@import VoiceIQObjC;

// _UIKeyboardArbiterClient only exists in a process when +enabled says so, and
// UIKit asks early. Forcing +enabled to YES from a load-time constructor makes
// the client exist in the keyboard process, where its currentClientState names
// the host app's bundle ID and pid. Installing it later, from viewWillAppear,
// was measured by Dictus to be sometimes too late.

static NSString *const kArbiterClassNameUnderscored = @"_UIKeyboardArbiterClient";
static NSString *const kArbiterClassNamePlain = @"UIKeyboardArbiterClient";
static NSString *const kEnabledSelectorName = @"enabled";

static BOOL gSwizzleInstalled = NO;
static NSString *gLoadTimeOutcome = @"not-attempted";

static NSString *VIQInstallArbiterSwizzle(void) {
    if (gSwizzleInstalled) {
        return @"already";
    }
    Class cls = NSClassFromString(kArbiterClassNameUnderscored) ?: NSClassFromString(kArbiterClassNamePlain);
    NSString *outcome = [VQPrivateRuntime replaceClassMethodWithYES:kEnabledSelectorName ofClass:cls];
    gSwizzleInstalled = [outcome isEqualToString:@"installed"];
    return outcome;
}

__attribute__((constructor))
static void VIQActivateArbiterAtLoad(void) {
    gLoadTimeOutcome = VIQInstallArbiterSwizzle();
}

@implementation VIQHostArbiterActivation

+ (NSString *)activate {
    return VIQInstallArbiterSwizzle();
}

+ (NSString *)loadTimeOutcome {
    return gLoadTimeOutcome;
}

@end
