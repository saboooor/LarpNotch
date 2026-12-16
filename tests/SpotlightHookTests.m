#import "LarpNotch.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <stdio.h>

typedef struct {
    CGSize minXMinY;
    CGSize maxXMinY;
    CGSize maxXMaxY;
    CGSize minXMaxY;
} TestCACornerRadii;

@interface SpotlightUIInternal_FluidWindow : NSWindow
@end

@implementation SpotlightUIInternal_FluidWindow
@end

@interface SpotFlippedView : NSView
@end

@implementation SpotFlippedView
- (BOOL)isFlipped { return YES; }
@end

// Reproduce the cursor callback cycle without overflowing the test process.
// Reading a presentation parent while it is being built can apply another
// opacity sample. Cap the recursion so a regression fails deterministically.
@interface SpotCursorProbe : CALayer
@property (nonatomic, strong) SpotCursorProbe *sourceModel;
@property (nonatomic) BOOL sampling;
@property (nonatomic) NSUInteger parentReads;
@property (nonatomic) NSUInteger depth;
@property (nonatomic) NSUInteger maxDepth;
@end

@implementation SpotCursorProbe
- (instancetype)modelLayer {
    return _sourceModel ?: [super modelLayer];
}
- (CALayer *)superlayer {
    if (_sampling && ++_parentReads <= 8) {
        _depth++;
        _maxDepth = MAX(_maxDepth, _depth);
        self.opacity = 1.0f - self.opacity;
        _depth--;
    }
    return [super superlayer];
}
@end

static TestCACornerRadii readRadii(CALayer *layer) {
    SEL sel = NSSelectorFromString(@"cornerRadii");
    TestCACornerRadii (*fn)(id, SEL) = (TestCACornerRadii (*)(id, SEL))[layer methodForSelector:sel];
    return fn(layer, sel);
}

static CAShapeLayer *findEarLayer(CALayer *root) {
    if (!root) return nil;
    if ([root isKindOfClass:[CAShapeLayer class]] && [root.name isEqualToString:@"LarpNotchSpotlightEars"])
        return (CAShapeLayer *)root;
    for (CALayer *sub in root.sublayers) {
        CAShapeLayer *found = findEarLayer(sub);
        if (found) return found;
    }
    return nil;
}

static int countEarLayers(CALayer *root) {
    if (!root) return 0;
    int count = 0;
    if ([root isKindOfClass:[CAShapeLayer class]] && [root.name isEqualToString:@"LarpNotchSpotlightEars"])
        count++;
    for (CALayer *sub in root.sublayers)
        count += countEarLayers(sub);
    return count;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        os_log_t log = os_log_create("com.local.larpnotch", "SpotlightHookTests");

        NIConfig disabled = NI_DEFAULT_CONFIG;
        disabled.squareTopCorners = NO;
        if (NIInstallSpotlightHooks(disabled, log)) {
            fprintf(stderr, "FAIL: expected NO when squareTopCorners=NO\n");
            return 1;
        }

        NIConfig enabled = NI_DEFAULT_CONFIG; // matchCornerRadius = YES, earRadius = 8.0
        if (!NIInstallSpotlightHooks(enabled, log)) {
            fprintf(stderr, "FAIL: NIInstallSpotlightHooks returned NO\n");
            return 1;
        }

        NSScreen *screen = [NSScreen mainScreen] ?: [[NSScreen screens] firstObject];
        if (!screen) {
            fprintf(stderr, "SKIP: no NSScreen available\n");
            return 0;
        }
        NSRect sf = screen.frame;
        CGFloat screenTop = NSMaxY(sf);

        // Mirror Siri AI's SpotlightUIInternal.FluidWindow:
        // windowTop = screenTop + 32, flipped contentView, 50 pt horizontal margins on both sides.
        NSRect attachedFrame = NSMakeRect(NSMidX(sf) - 310.0, screenTop - 157.0, 620.0, 189.0);
        SpotlightUIInternal_FluidWindow *win =
            [[SpotlightUIInternal_FluidWindow alloc] initWithContentRect:attachedFrame
                                                               styleMask:NSWindowStyleMaskBorderless
                                                                 backing:NSBackingStoreBuffered
                                                                   defer:NO];
        SpotFlippedView *content = [[SpotFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 620.0, 189.0)];
        content.wantsLayer = YES;
        win.contentView = content;

        CALayer *rootLayer = content.layer;
        rootLayer.geometryFlipped = YES;
        rootLayer.bounds = CGRectMake(0, 0, 620.0, 189.0);

        // Bar container sits 50 pt inside left edge and 32 pt down (= exact screenTop).
        SpotCursorProbe *barHost = [SpotCursorProbe layer];
        barHost.anchorPoint = CGPointZero;
        barHost.position = CGPointMake(205.0, 32.0);
        barHost.bounds = CGRectMake(0, 0, 210.0, 39.0);
        [rootLayer addSublayer:barHost];

        CALayer *sdfWrapper = [CALayer layer];
        sdfWrapper.anchorPoint = CGPointZero;
        sdfWrapper.bounds = CGRectMake(0, 0, 210.0, 39.0);
        [barHost addSublayer:sdfWrapper];

        Class sdfLayerCls = NSClassFromString(@"CASDFLayer") ?: [CALayer class];
        CALayer *sdfContainer = [sdfLayerCls layer];
        sdfContainer.anchorPoint = CGPointZero;
        sdfContainer.bounds = CGRectMake(0, 0, 210.0, 39.0);
        [sdfWrapper addSublayer:sdfContainer];

        Class elemCls = NSClassFromString(@"CASDFElementLayer") ?: [CALayer class];
        CALayer *mainSDF = [elemCls layer];
        mainSDF.anchorPoint = CGPointZero;
        mainSDF.position = CGPointMake(0.0, 0.0);
        mainSDF.bounds = CGRectMake(0, 0, 210.0, 39.0);
        mainSDF.cornerRadius = 19.5;
        [sdfContainer addSublayer:mainSDF];

        BOOL hasRadiiAPI = [CALayer instancesRespondToSelector:NSSelectorFromString(@"cornerRadii")];
        BOOL hasSDFClass = (NSClassFromString(@"CASDFElementLayer") != Nil);
        CACornerMask expectedBottom = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        CACornerMask allCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                  kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;

        // 1. Attached collapsed pill -> squared top corners (19.5 bottom) + 1:1 concave bezel ears on barHost.
        if (mainSDF.maskedCorners != expectedBottom) {
            fprintf(stderr, "FAIL: mainSDF maskedCorners expected 0x%lx got 0x%lx\n",
                    (unsigned long)expectedBottom, (unsigned long)mainSDF.maskedCorners);
            return 1;
        }
        if (hasRadiiAPI) {
            TestCACornerRadii r = readRadii(mainSDF);
            if (fabs(r.minXMinY.width - 19.5) > 0.01 || fabs(r.maxXMinY.width - 19.5) > 0.01 ||
                r.maxXMaxY.width > 0.01 || r.minXMaxY.width > 0.01) {
                fprintf(stderr, "FAIL: mainSDF cornerRadii wrong (%.1f, %.1f, %.1f, %.1f)\n",
                        r.minXMinY.width, r.maxXMinY.width, r.maxXMaxY.width, r.minXMaxY.width);
                return 1;
            }
        }
        BOOL hasHardwareNotch = (screen.safeAreaInsets.top > 0.5 &&
                                 screen.auxiliaryTopLeftArea.size.width > 0.0 &&
                                 screen.auxiliaryTopRightArea.size.width > 0.0);
        CAShapeLayer *earLayer = findEarLayer(rootLayer);
        if (hasSDFClass) {
            if (hasHardwareNotch) {
                // Collapsed 210x39 resting inside hardware notch: no software ears while idle.
                if (earLayer && !earLayer.hidden) {
                    fprintf(stderr, "FAIL: collapsed idle Spotlight inside hardware notch should not show ears\n");
                    return 1;
                }
            } else {
                if (!earLayer || earLayer.hidden || earLayer.superlayer != barHost || !earLayer.path) {
                    fprintf(stderr, "FAIL: missing/misplaced Spotlight earLayer on non-notch display\n");
                    return 1;
                }
                CGRect eb = CGPathGetBoundingBox(earLayer.path);
                if (fabs(eb.origin.x - (-19.5)) > 0.1 || fabs(CGRectGetMaxX(eb) - 229.5) > 0.1) {
                    fprintf(stderr, "FAIL: collapsed non-notch 1:1 Spotlight ears bbox wrong (%.2f..%.2f)\n",
                            eb.origin.x, CGRectGetMaxX(eb));
                    return 1;
                }
            }
        }

        // 2. Expanded Spotlight (520x106 at x=50 with 50 pt margins, cr=44.0) -> 1:1 ears grow to 44.0 pt.
        barHost.position = CGPointMake(50.0, 32.0);
        barHost.bounds = CGRectMake(0, 0, 520.0, 106.0);
        sdfWrapper.bounds = CGRectMake(0, 0, 520.0, 106.0);
        sdfContainer.bounds = CGRectMake(0, 0, 520.0, 106.0);
        mainSDF.bounds = CGRectMake(0, 0, 520.0, 106.0);
        mainSDF.cornerRadius = 44.0;
        if (hasRadiiAPI) {
            TestCACornerRadii r = readRadii(mainSDF);
            if (fabs(r.minXMinY.width - 44.0) > 0.01 || fabs(r.maxXMinY.width - 44.0) > 0.01 ||
                r.maxXMaxY.width > 0.01 || r.minXMaxY.width > 0.01) {
                fprintf(stderr, "FAIL: expanded mainSDF cornerRadii wrong (%.1f, %.1f, %.1f, %.1f)\n",
                        r.minXMinY.width, r.maxXMinY.width, r.maxXMaxY.width, r.minXMaxY.width);
                return 1;
            }
        }
        if (hasSDFClass) {
            earLayer = findEarLayer(rootLayer);
            if (!earLayer || earLayer.hidden || earLayer.superlayer != barHost || !earLayer.path) {
                fprintf(stderr, "FAIL: expanded Spotlight missing/misplaced earLayer (ear=%p host=%p expected=%p hid=%d)\n",
                        earLayer, earLayer.superlayer, barHost, earLayer ? earLayer.hidden : -1);
                return 1;
            }
            CGRect eb = CGPathGetBoundingBox(earLayer.path);
            if (fabs(eb.origin.x - (-44.0)) > 0.1 || fabs(CGRectGetMaxX(eb) - 564.0) > 0.1) {
                fprintf(stderr, "FAIL: expanded 1:1 cr=44 Spotlight ears wrong (x=[%.2f..%.2f] hid=%d)\n",
                        eb.origin.x, CGRectGetMaxX(eb), earLayer.hidden);
                return 1;
            }
            // Interior must NOT be covered by solid black fill, and concave curves must bow outward.
            if (CGPathContainsPoint(earLayer.path, NULL, CGPointMake(260.0, 20.0), false) ||
                !CGPathContainsPoint(earLayer.path, NULL, CGPointMake(-2.0, 2.0), false) ||
                CGPathContainsPoint(earLayer.path, NULL, CGPointMake(-38.0, 38.0), false) ||
                !CGPathContainsPoint(earLayer.path, NULL, CGPointMake(522.0, 2.0), false) ||
                CGPathContainsPoint(earLayer.path, NULL, CGPointMake(558.0, 38.0), false)) {
                fprintf(stderr, "FAIL: expanded Spotlight concave ear curve geometry wrong\n");
                return 1;
            }
            // When cr=52.4 exceeds FluidWindow's 50 pt horizontal margin, clamp to 49.5 pt to avoid window clipping.
            mainSDF.cornerRadius = 52.4;
            eb = CGPathGetBoundingBox(earLayer.path);
            if (fabs(eb.origin.x - (-49.5)) > 0.1 || fabs(CGRectGetMaxX(eb) - 569.5) > 0.1) {
                fprintf(stderr, "FAIL: margin-clamped Spotlight ears wrong (x=[%.2f..%.2f])\n",
                        eb.origin.x, CGRectGetMaxX(eb));
                return 1;
            }
            mainSDF.cornerRadius = 44.0;
        }

        // 3. Companion dark backing/shadow layer bleeding above screenTop (-8.7 pt) is also squared (without extra ears).
        CALayer *backing = [CALayer layer];
        backing.anchorPoint = CGPointZero;
        backing.position = CGPointMake(-7.9, -8.7);
        backing.bounds = CGRectMake(0, 0, 535.8, 114.7);
        backing.cornerRadius = 44.0;
        [barHost addSublayer:backing];
        if (backing.maskedCorners != expectedBottom) {
            fprintf(stderr, "FAIL: backing maskedCorners expected 0x%lx got 0x%lx\n",
                    (unsigned long)expectedBottom, (unsigned long)backing.maskedCorners);
            return 1;
        }

        // 4. Secondary floating chip 39 pt below screenTop must NOT be squared and must NOT get ears.
        CALayer *chip = [elemCls layer];
        chip.anchorPoint = CGPointZero;
        chip.position = CGPointMake(140.0, 71.0);
        chip.bounds = CGRectMake(0, 0, 200.0, 40.0);
        chip.cornerRadius = 20.0;
        [rootLayer addSublayer:chip];
        if (chip.maskedCorners != allCorners) {
            fprintf(stderr, "FAIL: floating chip should keep allCorners, got 0x%lx\n",
                    (unsigned long)chip.maskedCorners);
            return 1;
        }
        if (hasRadiiAPI) {
            TestCACornerRadii r = readRadii(chip);
            if (r.minXMinY.width != 0.0 || r.maxXMaxY.width != 0.0) {
                fprintf(stderr, "FAIL: floating chip should not have overridden cornerRadii\n");
                return 1;
            }
        }

        // 5. CABasicAnimation on cornerRadius mirrors squared cornerRadii AND ear path animations.
        CABasicAnimation *crAnim = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
        crAnim.fromValue = @(19.5);
        crAnim.toValue = @(44.0);
        crAnim.duration = 0.25;
        [mainSDF addAnimation:crAnim forKey:@"expandCR"];
        if (hasRadiiAPI && ![mainSDF animationForKey:@"LarpNotchCornerRadiiSync"]) {
            fprintf(stderr, "FAIL: missing mirrored LarpNotchCornerRadiiSync animation\n");
            return 1;
        }
        if (hasSDFClass && ![earLayer animationForKey:@"LarpNotchEarSync.expandCR"]) {
            fprintf(stderr, "FAIL: missing mirrored LarpNotchEarSync animation on Spotlight earLayer\n");
            return 1;
        }

        [mainSDF removeAllAnimations];
        if ([earLayer animationForKey:@"LarpNotchEarSync.expandCR"]) {
            fprintf(stderr, "FAIL: cleared glass animations left an ear animation\n");
            return 1;
        }

        if (hasSDFClass) {
            // The two edges of a centered pulse move in opposite directions.
            // Copy the pulse timing, and keep the path pinned to the bezel.
            mainSDF.anchorPoint = CGPointMake(0.5, 0.5);
            mainSDF.position = CGPointMake(260, 53);
            CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
            pulse.fromValue = @1;
            pulse.toValue = @0.95;
            pulse.duration = 0.6;
            pulse.autoreverses = YES;
            pulse.repeatCount = 3;
            [mainSDF addAnimation:pulse forKey:@"pulse"];
            CABasicAnimation *ears = (id)[earLayer animationForKey:@"LarpNotchEarSync.pulse"];
            CGRect end = ears ? CGPathGetBoundingBox((__bridge CGPathRef)ears.toValue) : CGRectZero;
            if (!ears.autoreverses || ears.repeatCount != 3 || ears.duration != pulse.duration ||
                fabs(CGRectGetMinX(end) - (13 - 41.8)) > 0.01 ||
                fabs(CGRectGetMaxX(end) - (507 + 41.8)) > 0.01 ||
                fabs(CGRectGetMinY(end) + 16) > 0.01) {
                fprintf(stderr, "FAIL: pulse timing or anchor drift, end=(%.2f, %.2f, %.2f)\\n",
                        CGRectGetMinX(end), CGRectGetMaxX(end), CGRectGetMinY(end));
                return 1;
            }
            [mainSDF removeAnimationForKey:@"pulse"];
            if ([earLayer animationForKey:@"LarpNotchEarSync.pulse"]) {
                fprintf(stderr, "FAIL: cancelled pulse left an ear animation\n");
                return 1;
            }
            mainSDF.anchorPoint = CGPointZero;
            mainSDF.position = CGPointZero;

            // SwiftUI moves the wrapper and updates the glass in separate calls.
            Class pmCls = NSClassFromString(@"CAPresentationModifier");
            if (pmCls) {
                SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
                SEL add = NSSelectorFromString(@"addPresentationModifier:");
                SEL remove = NSSelectorFromString(@"removePresentationModifier:");
                id (*create)(id, SEL, NSString *, id, BOOL) = (void *)[pmCls instanceMethodForSelector:initSel];
                void (*attach)(id, SEL, id) = (void *)[CALayer instanceMethodForSelector:add];
                void (*detach)(id, SEL, id) = (void *)[CALayer instanceMethodForSelector:remove];
                void (*update)(id, SEL, id) = (void *)[pmCls instanceMethodForSelector:@selector(setValue:)];
                id shift = create([pmCls alloc], initSel, @"position.x", @9, NO);
                id width = create([pmCls alloc], initSel, @"bounds.size.width", @502, NO);
                attach(sdfWrapper, add, shift);
                attach(mainSDF, add, width);
                for (int inset = 9; inset >= 0; --inset) {
                    update(shift, @selector(setValue:), @(inset));
                    if (fabs(earLayer.position.x - inset) > 0.01) {
                        fprintf(stderr, "FAIL: wrapper motion lagged at inset %d (x=%.2f)\\n", inset, earLayer.position.x);
                        return 1;
                    }
                    update(width, @selector(setValue:), @(520 - 2 * inset));
                    if (earLayer.hidden || fabs(earLayer.bounds.size.width - (520 - 2 * inset)) > 0.01 ||
                        fabs(earLayer.position.x - inset) > 0.01) {
                        fprintf(stderr, "FAIL: simultaneous width and position modifiers at inset %d\\n", inset);
                        return 1;
                    }
                }
                detach(mainSDF, remove, width);
                detach(sdfWrapper, remove, shift);
            }
        }

        // 6. Detaching FluidWindow downward by 40 pt restores rounded corners AND hides ears; snapping back restores both.
        NSRect detachedFrame = attachedFrame;
        detachedFrame.origin.y -= 40.0;
        [win setFrame:detachedFrame display:NO];
        if (mainSDF.maskedCorners != allCorners) {
            fprintf(stderr, "FAIL: detached FluidWindow did not restore allCorners (got 0x%lx)\n",
                    (unsigned long)mainSDF.maskedCorners);
            return 1;
        }
        if (hasSDFClass && !earLayer.hidden) {
            fprintf(stderr, "FAIL: detached FluidWindow did not hide Spotlight earLayer\n");
            return 1;
        }

        [win setFrame:attachedFrame display:NO];
        if (mainSDF.maskedCorners != expectedBottom || (hasSDFClass && earLayer.hidden)) {
            fprintf(stderr, "FAIL: re-attached FluidWindow did not restore squared corners & ears\n");
            return 1;
        }

        // 7. Live config reload: fixed earRadius (matchCornerRadius=NO), earRadius=0, squareTopCorners=NO -> ON.
        if (hasSDFClass) {
            NIConfig fixedCfg = enabled;
            fixedCfg.matchCornerRadius = NO;
            fixedCfg.earRadius = 10.0;
            NIUpdateSpotlightConfig(fixedCfg, log);
            CGRect eb = CGPathGetBoundingBox(earLayer.path);
            if (earLayer.hidden || fabs(eb.origin.x - (-10.0)) > 0.1 || fabs(CGRectGetMaxX(eb) - 530.0) > 0.1) {
                fprintf(stderr, "FAIL: fixed earRadius=10 on Spotlight failed (x=[%.2f..%.2f] hid=%d)\n",
                        eb.origin.x, CGRectGetMaxX(eb), earLayer.hidden);
                return 1;
            }
            fixedCfg.earRadius = 0.0;
            NIUpdateSpotlightConfig(fixedCfg, log);
            if (!earLayer.hidden) {
                fprintf(stderr, "FAIL: fixed earRadius=0 did not hide Spotlight earLayer\n");
                return 1;
            }
        }

        NIConfig offCfg = enabled;
        offCfg.squareTopCorners = NO;
        NIUpdateSpotlightConfig(offCfg, log);
        if (mainSDF.maskedCorners != allCorners || (hasSDFClass && !earLayer.hidden)) {
            fprintf(stderr, "FAIL: NIUpdateSpotlightConfig OFF did not restore rounded corners & hide ears\n");
            return 1;
        }
        NIUpdateSpotlightConfig(enabled, log);
        if (mainSDF.maskedCorners != expectedBottom || (hasSDFClass && earLayer.hidden)) {
            fprintf(stderr, "FAIL: NIUpdateSpotlightConfig ON did not re-square top corners & show ears\n");
            return 1;
        }

        // 8. Siri multi-SDF regression: 5 simultaneous top-bezel CASDFElementLayers (bleed shadow,
        // gradient glow, primary glass, and 2 inner pulsing SDFs) must produce AT MOST ONE ear layer,
        // matching the primary flush glass silhouette — never stacked ears or shadow bleed ears.
        if (hasSDFClass) {
            CALayer *siriGroup = [CALayer layer];
            siriGroup.anchorPoint = CGPointZero;
            siriGroup.position = CGPointMake(0.0, 0.0);
            siriGroup.bounds = CGRectMake(0, 0, 620.0, 189.0);
            [rootLayer addSublayer:siriGroup];

            // 8a. Outset shadow-bleed SDF (560x120, bleeding -12 pt above screenTop) -> must NOT steal ears.
            CALayer *bleedHost = [CALayer layer];
            bleedHost.anchorPoint = CGPointZero;
            bleedHost.position = CGPointMake(30.0, 20.0);
            bleedHost.bounds = CGRectMake(0, 0, 560.0, 120.0);
            [siriGroup addSublayer:bleedHost];
            CALayer *bleedSDFContainer = [sdfLayerCls layer];
            bleedSDFContainer.anchorPoint = CGPointZero;
            bleedSDFContainer.bounds = CGRectMake(0, 0, 560.0, 120.0);
            Class shadowEffCls = NSClassFromString(@"CASDFShadowEffect");
            if (shadowEffCls && [bleedSDFContainer respondsToSelector:NSSelectorFromString(@"setEffect:")]) {
                [bleedSDFContainer setValue:[shadowEffCls new] forKey:@"effect"];
            }
            [bleedHost addSublayer:bleedSDFContainer];
            CALayer *bleedSDF = [elemCls layer];
            bleedSDF.anchorPoint = CGPointZero;
            bleedSDF.bounds = CGRectMake(0, 0, 560.0, 120.0);
            bleedSDF.cornerRadius = 48.0;
            [bleedSDFContainer addSublayer:bleedSDF];

            // 8b. Flush gradient/glow SDF (540x106 at y=32, CASDFGradientEffect) -> auxiliary, must lose to primary 520.
            CALayer *glowHost = [CALayer layer];
            glowHost.anchorPoint = CGPointZero;
            glowHost.position = CGPointMake(40.0, 32.0);
            glowHost.bounds = CGRectMake(0, 0, 540.0, 106.0);
            [siriGroup addSublayer:glowHost];
            CALayer *glowSDFContainer = [sdfLayerCls layer];
            glowSDFContainer.anchorPoint = CGPointZero;
            glowSDFContainer.bounds = CGRectMake(0, 0, 540.0, 106.0);
            Class gradEffCls = NSClassFromString(@"CASDFGradientEffect");
            if (gradEffCls && [glowSDFContainer respondsToSelector:NSSelectorFromString(@"setEffect:")]) {
                [glowSDFContainer setValue:[gradEffCls new] forKey:@"effect"];
            }
            [glowHost addSublayer:glowSDFContainer];
            CALayer *glowSDF = [elemCls layer];
            glowSDF.anchorPoint = CGPointZero;
            glowSDF.bounds = CGRectMake(0, 0, 540.0, 106.0);
            glowSDF.cornerRadius = 44.0;
            [glowSDFContainer addSublayer:glowSDF];

            // 8c. Two narrower concentric primary SDFs (504x100 and 486x94 at y=32).
            CALayer *innerHostA = [CALayer layer];
            innerHostA.anchorPoint = CGPointZero;
            innerHostA.position = CGPointMake(58.0, 32.0);
            innerHostA.bounds = CGRectMake(0, 0, 504.0, 100.0);
            [siriGroup addSublayer:innerHostA];
            CALayer *innerSDFA = [elemCls layer];
            innerSDFA.anchorPoint = CGPointZero;
            innerSDFA.bounds = CGRectMake(0, 0, 504.0, 100.0);
            innerSDFA.cornerRadius = 42.0;
            [innerHostA addSublayer:innerSDFA];

            CALayer *innerHostB = [CALayer layer];
            innerHostB.anchorPoint = CGPointZero;
            innerHostB.position = CGPointMake(67.0, 32.0);
            innerHostB.bounds = CGRectMake(0, 0, 486.0, 94.0);
            [siriGroup addSublayer:innerHostB];
            CALayer *innerSDFB = [elemCls layer];
            innerSDFB.anchorPoint = CGPointZero;
            innerSDFB.bounds = CGRectMake(0, 0, 486.0, 94.0);
            innerSDFB.cornerRadius = 40.0;
            [innerHostB addSublayer:innerSDFB];

            int earCount = countEarLayers(rootLayer);
            if (earCount != 1) {
                fprintf(stderr, "FAIL: expected exactly 1 earLayer with 5 simultaneous SDFs, got %d\n", earCount);
                return 1;
            }
            earLayer = findEarLayer(rootLayer);
            if (!earLayer || earLayer.hidden || fabs(earLayer.bounds.size.width - 520.0) > 0.1) {
                fprintf(stderr, "FAIL: multi-SDF primary selection wrong (earW=%.1f expected 520.0 hid=%d)\n",
                        earLayer ? earLayer.bounds.size.width : -1.0, earLayer ? earLayer.hidden : -1);
                return 1;
            }

            // 8d. Hiding an ancestor container (sdfWrapper) of mainSDF must immediately fall back to innerSDFA (504).
            sdfWrapper.hidden = YES;
            earCount = countEarLayers(rootLayer);
            if (earCount != 1 || earLayer.hidden || fabs(earLayer.bounds.size.width - 504.0) > 0.1) {
                fprintf(stderr, "FAIL: hiding ancestor sdfWrapper did not fall back to 504 (count=%d w=%.1f hid=%d)\n",
                        earCount, earLayer.bounds.size.width, earLayer.hidden);
                return 1;
            }

            // 8e. Setting opacity=0 on ancestor container innerHostA must fall back to innerSDFB (486).
            innerHostA.opacity = 0.0f;
            if (earLayer.hidden || fabs(earLayer.bounds.size.width - 486.0) > 0.1) {
                fprintf(stderr, "FAIL: fading ancestor innerHostA did not fall back to 486 (w=%.1f hid=%d)\n",
                        earLayer.bounds.size.width, earLayer.hidden);
                return 1;
            }

            // 8f. Scaling innerSDFB by 0.9x symmetrically scales the ear layer to ~437.4 pt in host.
            innerSDFB.anchorPoint = CGPointMake(0.5, 0.5);
            innerSDFB.position = CGPointMake(243.0, 47.0);
            innerSDFB.transform = CATransform3DMakeScale(0.9, 0.9, 1.0);
            if (earLayer.hidden || fabs(earLayer.bounds.size.width - (486.0 * 0.9)) > 0.5) {
                fprintf(stderr, "FAIL: scaled SDF did not scale earLayer symmetrically (w=%.2f expected %.2f)\n",
                        earLayer.bounds.size.width, 486.0 * 0.9);
                return 1;
            }
            innerSDFB.transform = CATransform3DIdentity;

            // 8g. Calling removeFromSuperlayer on remaining active SDFs must leave zero visible/orphaned ears.
            [innerSDFB removeFromSuperlayer];
            [glowSDF removeFromSuperlayer];
            [bleedSDF removeFromSuperlayer];
            if (countEarLayers(rootLayer) > 1 || !earLayer.hidden) {
                fprintf(stderr, "FAIL: removing all visible SDFs left visible/duplicate earLayer (count=%d hid=%d)\n",
                        countEarLayers(rootLayer), earLayer.hidden);
                return 1;
            }

            // 8h. Restoring sdfWrapper.hidden=NO brings mainSDF's single 520 ear cleanly back on barHost.
            sdfWrapper.hidden = NO;
            if (countEarLayers(rootLayer) != 1 || earLayer.hidden || earLayer.superlayer != barHost ||
                fabs(earLayer.bounds.size.width - 520.0) > 0.1) {
                fprintf(stderr, "FAIL: unhiding sdfWrapper did not restore mainSDF ear cleanly (count=%d w=%.1f hid=%d)\n",
                        countEarLayers(rootLayer), earLayer.bounds.size.width, earLayer.hidden);
                return 1;
            }
            [siriGroup removeFromSuperlayer];

            // The Siri fill in the recording starts about 10 pt inside each upper edge.
            // Both joins must reach the fill, then taper before the waveform and lower corners.
            mainSDF.cornerRadius = 48;
            for (int side = 0; side < 2; ++side) {
                CGFloat edge = side ? 520 : 0;
                CGFloat dir = side ? -1 : 1;
                if (!CGPathContainsPoint(earLayer.path, NULL, CGPointMake(edge + dir * 10, 3), false) ||
                    !CGPathContainsPoint(earLayer.path, NULL, CGPointMake(edge + dir * 6, 8), false) ||
                    CGPathContainsPoint(earLayer.path, NULL, CGPointMake(edge + dir * 3, 30), false) ||
                    CGPathContainsPoint(earLayer.path, NULL, CGPointMake(edge + dir * 15, 1), false)) {
                    fprintf(stderr, "FAIL: Siri ear does not taper into the fill on side %d\n", side);
                    return 1;
                }
            }
            mainSDF.cornerRadius = 44;

            // The glass can extend nine points past each edge of the visible
            // bar. The ears must end on the moving clip, even with a static SDF.
            CALayer *clip = [CALayer layer];
            clip.anchorPoint = CGPointZero;
            clip.bounds = CGRectMake(0, 0, 502, 106);
            clip.position = CGPointMake(9, 0);
            sdfWrapper.mask = clip;
            for (int inset = 9; inset >= 0; --inset) {
                clip.position = CGPointMake(inset, 0);
                clip.bounds = CGRectMake(0, 0, 520 - 2 * inset, 106);
                CGRect visible = [earLayer convertRect:earLayer.bounds toLayer:barHost];
                if (earLayer.hidden || fabs(CGRectGetMinX(visible) - inset) > 0.01 ||
                    fabs(CGRectGetMaxX(visible) - (520 - inset)) > 0.01) {
                    fprintf(stderr, "FAIL: detached ears at moving mask inset %d (%.2f..%.2f)\n",
                            inset, CGRectGetMinX(visible), CGRectGetMaxX(visible));
                    return 1;
                }
            }
            sdfWrapper.mask = nil;

            // An animated mask on the bar must not crop off both outward curves.
            barHost.masksToBounds = YES;
            CGRect projected = [earLayer convertRect:earLayer.bounds toLayer:rootLayer];
            if (earLayer.superlayer != rootLayer || earLayer.hidden ||
                fabs(projected.origin.x - 50) > 0.1 || fabs(projected.origin.y - 32) > 0.1) {
                fprintf(stderr, "FAIL: ears clipped or misplaced by a masked Spotlight bar\n");
                return 1;
            }
            barHost.masksToBounds = NO;
            if (earLayer.superlayer != barHost || countEarLayers(rootLayer) != 1) {
                fprintf(stderr, "FAIL: Spotlight ears did not return to the unmasked host\n");
                return 1;
            }

            // A brief overshoot, then settling back without a leaf-layer update.
            barHost.position = CGPointMake(50, 45);
            if (!earLayer.hidden) {
                fprintf(stderr, "FAIL: detached bar retained ears\n");
                return 1;
            }
            barHost.position = CGPointMake(50, 32);
            if (earLayer.hidden || earLayer.superlayer != barHost) {
                fprintf(stderr, "FAIL: settling the ancestor alone did not restore the ears\n");
                return 1;
            }

            mainSDF.cornerRadius = 0;
            if (earLayer.hidden || !earLayer.path || fabs(CGPathGetBoundingBox(earLayer.path).origin.x + 44) > 0.1) {
                fprintf(stderr, "FAIL: transitory radius reset removed the attached ears\n");
                return 1;
            }
            mainSDF.cornerRadius = 44;

            // Spotlight crossfades the glass while its black fill is still visible.
            CALayer *fill = [CALayer layer];
            fill.anchorPoint = CGPointZero;
            fill.bounds = mainSDF.bounds;
            fill.backgroundColor = NSColor.blackColor.CGColor;
            [barHost addSublayer:fill];
            for (int frame = 0; frame <= 20; ++frame) {
                sdfWrapper.opacity = fabsf(frame - 10.0f) / 10.0f;
                if (earLayer.hidden || earLayer.opacity < 0.999f || countEarLayers(rootLayer) != 1 ||
                    fabs(earLayer.bounds.size.width - 520) > 0.1) {
                    fprintf(stderr, "FAIL: ear blink during Spotlight crossfade at frame %d\n", frame);
                    return 1;
                }
            }
            sdfWrapper.hidden = YES;
            fill.hidden = YES;
            if (!earLayer.hidden) {
                fprintf(stderr, "FAIL: hidden fill kept orphan ears\n");
                return 1;
            }
            fill.hidden = NO;
            if (earLayer.hidden) {
                fprintf(stderr, "FAIL: visible black fill did not restore the ears\n");
                return 1;
            }
            // When glass disappears, the remaining backing can bleed past
            // its parent's clip. Keep the last glass curve on the visible edges.
            barHost.masksToBounds = YES;
            fill.bounds = CGRectMake(0, 0, 538, 115);
            fill.position = CGPointMake(-9, -9);
            fill.cornerRadius = 53;
            CGRect fillEdges = [earLayer convertRect:earLayer.bounds toLayer:barHost];
            if (earLayer.hidden || fabs(fillEdges.origin.x) > 0.01 ||
                fabs(fillEdges.size.width - 520) > 0.01 ||
                fabs(CGPathGetBoundingBox(earLayer.path).origin.x + 44) > 0.01) {
                fprintf(stderr, "FAIL: oversized backing separated the ears from the clip\n");
                return 1;
            }
            fill.bounds = mainSDF.bounds;
            fill.position = CGPointZero;
            fill.cornerRadius = 0;
            barHost.masksToBounds = NO;
            // A dark unrelated layer in the same window must not inherit the bar's ears.
            CALayer *unrelated = [CALayer layer];
            unrelated.bounds = CGRectMake(0, 0, 260, 56);
            unrelated.position = CGPointMake(260, 28);
            unrelated.backgroundColor = NSColor.blackColor.CGColor;
            [barHost addSublayer:unrelated];
            [fill removeFromSuperlayer];
            if (!earLayer.hidden) {
                fprintf(stderr, "FAIL: removing the last fill left orphan ears\n");
                return 1;
            }
            [unrelated removeFromSuperlayer];
            sdfWrapper.hidden = NO;
            if (earLayer.hidden || countEarLayers(rootLayer) != 1) {
                fprintf(stderr, "FAIL: the glass did not reclaim its ears after fill removal\n");
                return 1;
            }
        }

        // Visibility updates on a cursor and its presentation copy must
        // reach Core Animation without walking either one's parent chain.
        SpotCursorProbe *cursor = [SpotCursorProbe layer];
        SpotCursorProbe *sample = [SpotCursorProbe layer];
        sample.sourceModel = cursor;
        for (SpotCursorProbe *probe in @[sample, cursor]) {
            probe.sampling = YES;
            probe.opacity = 0.25f;
            probe.hidden = YES;
            probe.sampling = NO;
            if (probe.parentReads || !probe.hidden || fabsf(probe.opacity - 0.25f) > 0.001f) {
                fprintf(stderr, "FAIL: cursor %s re-entered layer traversal (%lu parent reads)\n",
                        probe == cursor ? "model" : "presentation", (unsigned long)probe.parentReads);
                return 1;
            }
        }

        if (hasSDFClass) {
            // Even a legitimate bar ancestor can receive a second opacity
            // change synchronously while the first update resolves its window.
            barHost.sampling = YES;
            sdfWrapper.opacity = 0.5f;
            barHost.sampling = NO;
            barHost.opacity = 1.0f;
            sdfWrapper.opacity = 1.0f;
            if (barHost.maxDepth != 1 || earLayer.hidden || fabsf(earLayer.opacity - 1) > 0.001f) {
                fprintf(stderr, "FAIL: nested visibility depth %lu or lost bar opacity\n",
                        (unsigned long)barHost.maxDepth);
                return 1;
            }
        }

        // Exercise AppKit's real cursor class in the hidden fixture window.
        if (@available(macOS 14.0, *)) {
            NSTextInsertionIndicator *indicator =
                [[NSTextInsertionIndicator alloc] initWithFrame:NSMakeRect(80, 50, 2, 22)];
            indicator.wantsLayer = YES;
            [content addSubview:indicator];
            for (int blink = 0; blink < 32; ++blink) {
                indicator.displayMode = (blink & 1) ? NSTextInsertionIndicatorDisplayModeVisible
                                                    : NSTextInsertionIndicatorDisplayModeHidden;
                [indicator layoutSubtreeIfNeeded];
                [CATransaction flush];
            }
            [indicator removeFromSuperview];
            // Flushing attaches AppKit's clipping layers above the content
            // view. The overlay can move above that clip within the same window.
            CALayer *windowRoot = rootLayer;
            while (windowRoot.superlayer) windowRoot = windowRoot.superlayer;
            if (win.isVisible || (hasSDFClass && (earLayer.hidden || findEarLayer(windowRoot) != earLayer ||
                                                   countEarLayers(windowRoot) != 1))) {
                fprintf(stderr, "FAIL: cursor changes disturbed the offscreen Spotlight bar\n");
                return 1;
            }
        }

        printf("SpotlightHooks fixture passed (sdf=%s hasRadiiAPI=%d hasEars=%d)\n",
               class_getName(elemCls), hasRadiiAPI, earLayer != nil);
        return 0;
    }
}
