#import "LarpNotch.h"
#import <assert.h>
#import <dlfcn.h>
#import <objc/runtime.h>

@protocol ScreenQueries
- (BOOL)_isSafeAperture;
- (CGRect)_notchFrame;
- (CGRect)_centerHUDDefaultFrame;
- (CGRect)_centerHUDHardwareFrame;
- (CGRect)_centerHUDMinimalObstructionFrame;
@end

@interface FakeScreen : NSObject <ScreenQueries>
@property CGFloat top;
@property BOOL safe;
@property CGRect notch;
@property CGRect hud;
@property BOOL nested;
@end

@implementation FakeScreen
- (NSEdgeInsets)safeAreaInsets {
    if (_nested) assert(![self _isSafeAperture]);
    return NSEdgeInsetsMake(_top, 0, 0, 0);
}
- (BOOL)_isSafeAperture { return _safe; }
- (CGRect)_notchFrame { return _notch; }
- (CGRect)_centerHUDDefaultFrame { return _hud; }
- (CGRect)_centerHUDHardwareFrame { return _hud; }
- (CGRect)_centerHUDMinimalObstructionFrame { return _hud; }
@end

static void verifyHUD(id<ScreenQueries> screen, CGRect expected) {
    assert(CGRectEqualToRect([screen _centerHUDDefaultFrame], expected));
    assert(CGRectEqualToRect([screen _centerHUDHardwareFrame], expected));
    assert(CGRectEqualToRect([screen _centerHUDMinimalObstructionFrame], expected));
}

static void fixture(BOOL force) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NIConfig missing = NILoadConfig(path, OS_LOG_DISABLED);
    assert(missing.enabled && missing.nowPlayingWidth == 366 && missing.squareTopCorners && missing.matchCornerRadius && !missing.bottomCornersEnabled && !missing.bottomCornersNative && missing.bottomCornerRadius == 0.0 && missing.earRadius == 8.0);
    assert(!missing.forceHUDFrame && !missing.paddingX && !missing.paddingY && missing.expandedWidth == 440);
    for (NSString *invalid in @[@"{", @"[]", @"{\"enabled\":1}", @"{\"enabled\":\"yes\"}",
                               @"{\"forceHUDFrame\":1,\"paddingX\":3}",
                               @"{\"squareTopCorners\":\"yes\"}",
                               @"{\"earRadius\":-1}", @"{\"earRadius\":65}", @"{\"earRadius\":true}", @"{\"earRadius\":\"8\"}", @"{\"matchCornerRadius\":\"yes\"}", @"{\"matchCornerRadius\":1}", @"{\"roundBottomScreenCorners\":\"yes\"}", @"{\"roundBottomScreenCorners\":0}",
                               @"{\"bottomCornersEnabled\":\"yes\"}", @"{\"bottomCornersEnabled\":1}",
                               @"{\"bottomCornersNative\":\"yes\"}", @"{\"bottomCornersNative\":1}",
                               @"{\"bottomCornerRadius\":-1}", @"{\"bottomCornerRadius\":65}", @"{\"bottomCornerRadius\":true}", @"{\"bottomCornerRadius\":\"20\"}",
                               @"{\"paddingX\":true,\"paddingY\":1}", @"{\"paddingY\":101}"]) {
        assert([invalid writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        NIConfig bad = NILoadConfig(path, OS_LOG_DISABLED);
        assert(bad.enabled && !bad.forceHUDFrame && bad.squareTopCorners && !bad.bottomCornersEnabled && !bad.bottomCornersNative && bad.bottomCornerRadius == 0.0 && bad.earRadius == 8.0 && !bad.paddingX && !bad.paddingY);
    }
    for (NSString *invalidWidth in @[@"true", @"null", @"-1", @"0", @"1025", @"[]"]) {
        NSString *data = [NSString stringWithFormat:@"{\"expandedWidth\":%@,\"paddingX\":2}", invalidWidth];
        assert([data writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        NIConfig parsed = NILoadConfig(path, OS_LOG_DISABLED);
        assert(parsed.expandedWidth == 440 && parsed.paddingX == 2);
        data = [NSString stringWithFormat:@"{\"nowPlayingWidth\":%@,\"expandedWidth\":390}", invalidWidth];
        assert([data writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        parsed = NILoadConfig(path, OS_LOG_DISABLED);
        assert(parsed.nowPlayingWidth == 366 && parsed.expandedWidth == 390);
    }
    assert([@"{\"earRadius\":0,\"enabled\":false}" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    NIConfig disabledCfg = NILoadConfig(path, OS_LOG_DISABLED);
    assert(disabledCfg.earRadius == 0.0 && !disabledCfg.enabled);
    // Legacy roundBottomScreenCorners still migrates when bottomCornersEnabled is omitted.
    assert([@"{\"roundBottomScreenCorners\":true}" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    NIConfig legacyBottom = NILoadConfig(path, OS_LOG_DISABLED);
    assert(legacyBottom.bottomCornersEnabled && !legacyBottom.bottomCornersNative && legacyBottom.bottomCornerRadius == 0.0);

    NSString *json = @"{\"forceHUDFrame\":true,\"squareTopCorners\":false,\"matchCornerRadius\":false,\"bottomCornersEnabled\":true,\"bottomCornersNative\":true,\"bottomCornerRadius\":18.5,\"earRadius\":12.5,\"paddingX\":3,\"paddingY\":-2,\"nowPlayingWidth\":398.5}";
    assert([json writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    NIConfig custom = NILoadConfig(path, OS_LOG_DISABLED);
    assert(custom.enabled && custom.nowPlayingWidth == 398.5 && custom.expandedWidth == 440 && !custom.matchCornerRadius && custom.bottomCornersEnabled && custom.bottomCornersNative && custom.bottomCornerRadius == 18.5 && custom.earRadius == 12.5);
    assert(custom.forceHUDFrame && !custom.squareTopCorners && custom.paddingX == 3 && custom.paddingY == -2);
    assert([NSFileManager.defaultManager removeItemAtPath:path error:nil]);
    assert(!NIInstallScreenHooks(NSObject.class, missing, OS_LOG_DISABLED));
    assert(NIInstallScreenHooks(FakeScreen.class, force ? custom : missing, OS_LOG_DISABLED));
    assert(!NIInstallScreenHooks(FakeScreen.class, missing, OS_LOG_DISABLED));
    FakeScreen *s = [FakeScreen new];
    s.notch = CGRectMake(600, 940, 180, 32);
    assert(![s _isSafeAperture]);
    verifyHUD(s, CGRectZero);
    s.safe = YES;
    assert([s _isSafeAperture]);
    s.top = 32;
    assert([s _isSafeAperture]);
    s.safe = NO;
    s.nested = YES;
    assert(![s _isSafeAperture]);
    assert(CGRectEqualToRect([s _notchFrame], s.notch));
    CGRect expected = force ? CGRectMake(597, 942, 186, 28) : s.notch;
    verifyHUD(s, expected);
    s.hud = CGRectMake(610, 938, 160, 28);
    verifyHUD(s, force ? expected : s.hud);
    // Live master toggle OFF restores original HUD frame even when force=YES.
    NIConfig offCfg = force ? custom : missing;
    offCfg.enabled = NO;
    NIUpdateScreenConfig(offCfg, OS_LOG_DISABLED);
    verifyHUD(s, s.hud);
    NIUpdateScreenConfig(force ? custom : missing, OS_LOG_DISABLED);
    verifyHUD(s, force ? expected : s.hud);
    s.top = 0;
    verifyHUD(s, s.hud);
    s.top = 32;
    s.notch = CGRectZero;
    verifyHUD(s, s.hud);
    s.notch = CGRectMake(0, 0, 1, 1);
    verifyHUD(s, s.hud);
    printf("Fixture passed (force=%d)\n", force);
}

static void realScreen(void) {
    Class cls = NSScreen.class;
    SEL safe = sel_registerName("_isSafeAperture");
    IMP before = class_getMethodImplementation(cls, safe);
    void *handle = dlopen("./build/LarpNotch.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!handle) fprintf(stderr, "%s\n", dlerror());
    assert(handle && class_getMethodImplementation(cls, safe) == before);
    NSArray<NSScreen *> *screens = NSScreen.screens;
    assert(screens.count);
    id<ScreenQueries> main = (id)screens.firstObject;
    BOOL originalSafe = [main _isSafeAperture];
    CGRect notch = [main _notchFrame];
    CGRect original[] = {[main _centerHUDDefaultFrame], [main _centerHUDHardwareFrame],
                         [main _centerHUDMinimalObstructionFrame]};
    assert(NIInstallScreenHooks(cls, NI_DEFAULT_CONFIG, os_log_create("com.local.larpnotch", "Tests")));
    BOOL notched = screens.firstObject.safeAreaInsets.top > 0;
    assert([main _isSafeAperture] == originalSafe);
    assert(CGRectEqualToRect([main _notchFrame], notch));
    CGRect actual[] = {[main _centerHUDDefaultFrame], [main _centerHUDHardwareFrame],
                       [main _centerHUDMinimalObstructionFrame]};
    for (int i = 0; i < 3; ++i) {
        BOOL replace = notched && !CGRectIsEmpty(notch) && !CGRectIsInfinite(notch) &&
                       CGRectEqualToRect(original[i], CGRectZero);
        assert(CGRectEqualToRect(actual[i], replace ? notch : original[i]));
    }
    for (NSScreen *screen in screens) {
        id<ScreenQueries> s = (id)screen;
        printf("top=%.2f safe=%d notch=%s default=%s hardware=%s minimal=%s\n",
            screen.safeAreaInsets.top, [s _isSafeAperture],
            NSStringFromRect([s _notchFrame]).UTF8String,
            NSStringFromRect([s _centerHUDDefaultFrame]).UTF8String,
            NSStringFromRect([s _centerHUDHardwareFrame]).UTF8String,
            NSStringFromRect([s _centerHUDMinimalObstructionFrame]).UTF8String);
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--real")) realScreen();
        else fixture(argc > 1 && !strcmp(argv[1], "--force"));
    }
    return 0;
}
