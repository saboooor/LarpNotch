#import "LarpNotch.h"
#import <objc/runtime.h>
#import <stdatomic.h>
#import <math.h>

enum { Safe, Notch, DefaultHUD, HardwareHUD, MinimalHUD, Count };
static const char *const names[Count] = {
    "_isSafeAperture", "_notchFrame", "_centerHUDDefaultFrame",
    "_centerHUDHardwareFrame", "_centerHUDMinimalObstructionFrame"
};
typedef BOOL (*BoolIMP)(id, SEL);
typedef CGRect (*RectIMP)(id, SEL);
static IMP prior[Count];
static SEL selectors[Count];
static NIConfig settings;
static os_log_t logger;
static atomic_bool logged[Count];
static atomic_bool ready;
static _Thread_local BOOL resolving;

static BOOL first(int index) {
    return !atomic_load(&logged[index]) && !atomic_exchange(&logged[index], true);
}

static CGRect originalFrame(int index, NSScreen *screen) {
    CGRect r = ((RectIMP)prior[index])(screen, selectors[index]);
    if (first(index))
        os_log(logger, "%{public}s original=(%.3f, %.3f, %.3f, %.3f)",
               names[index], r.origin.x, r.origin.y, r.size.width, r.size.height);
    return r;
}

static BOOL safeAperture(NSScreen *screen, SEL cmd) {
    // Preserve AppKit's display policy even when the HUD has a notch fallback.
    BOOL previous = resolving;
    resolving = YES;
    @try {
        BOOL original = ((BoolIMP)prior[Safe])(screen, cmd);
        if (first(Safe))
            os_log(logger, "_isSafeAperture original=%d returned=%d (pass-through)", original, original);
        return original;
    } @finally {
        resolving = previous;
    }
}

static CGRect screenFrame(NSScreen *screen, SEL cmd) {
    int index = Notch;
    while (index < Count && selectors[index] != cmd) ++index;
    if (index == Count) return CGRectZero;
    // AppKit may query other hooked properties while computing an original.
    if (resolving || !atomic_load(&ready)) return originalFrame(index, screen);
    resolving = YES;
    @try {
        CGRect original = originalFrame(index, screen);
        if (!settings.enabled || index == Notch ||
            (!settings.forceHUDFrame && !CGRectEqualToRect(original, CGRectZero)) ||
            !(screen.safeAreaInsets.top > 0)) return original;
        CGRect notch = originalFrame(Notch, screen);
        if (CGRectIsEmpty(notch) || CGRectIsInfinite(notch)) return original;
        CGRect result = CGRectInset(notch, -settings.paddingX, -settings.paddingY);
        if (CGRectIsEmpty(result) || !isfinite(result.origin.x) || !isfinite(result.origin.y) ||
            !isfinite(result.size.width) || !isfinite(result.size.height)) return original;
        return result;
    } @finally {
        resolving = NO;
    }
}

BOOL NIInstallScreenHooks(Class cls, NIConfig config, os_log_t log) {
    if (atomic_load(&ready)) return NO;
    Method methods[Count] = {0};
    unsigned count = 0;
    Method *list = class_copyMethodList(cls, &count);
    for (int i = 0; i < Count; ++i) {
        selectors[i] = sel_registerName(names[i]);
        for (unsigned j = 0; j < count; ++j) {
            if (method_getName(list[j]) == selectors[i]) {
                methods[i] = list[j];
                break;
            }
        }
    }
    free(list);
    // Validate all five direct methods before changing any implementation.
    for (int i = 0; i < Count; ++i) {
        char *type = methods[i] ? method_copyReturnType(methods[i]) : NULL;
        BOOL valid = type && !strcmp(type, i == Safe ? @encode(BOOL) : @encode(CGRect)) &&
                     method_getNumberOfArguments(methods[i]) == 2;
        free(type);
        if (!valid) {
            os_log_error(log, "Missing or incompatible %{public}s, no hooks installed", names[i]);
            return NO;
        }
        prior[i] = method_getImplementation(methods[i]);
    }
    settings = config;
    logger = log;
    for (int i = 0; i < Count; ++i)
        method_setImplementation(methods[i], i == Safe ? (IMP)safeAperture : (IMP)screenFrame);
    atomic_store(&ready, true);
    os_log(log, "Installed 5 NSScreen hooks, enabled=%d forceHUDFrame=%d padding=(%.3f, %.3f)",
           config.enabled, config.forceHUDFrame, config.paddingX, config.paddingY);
    return YES;
}

void NIUpdateScreenConfig(NIConfig config, os_log_t log) {
    if (!atomic_load(&ready)) return;
    BOOL changed = (settings.enabled != config.enabled ||
                    settings.forceHUDFrame != config.forceHUDFrame ||
                    settings.paddingX != config.paddingX ||
                    settings.paddingY != config.paddingY);
    settings = config;
    if (changed) {
        os_log(log, "Reloaded NSScreen config: enabled=%d forceHUDFrame=%d padding=(%.3f, %.3f)",
               config.enabled, config.forceHUDFrame, config.paddingX, config.paddingY);
        [[NSNotificationCenter defaultCenter] postNotificationName:NSApplicationDidChangeScreenParametersNotification
                                                            object:[NSApplication sharedApplication]];
    }
}
