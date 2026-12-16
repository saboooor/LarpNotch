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
        CALayer *barHost = [CALayer layer];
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
        }

        printf("SpotlightHooks fixture passed (sdf=%s hasRadiiAPI=%d hasEars=%d)\n",
               class_getName(elemCls), hasRadiiAPI, earLayer != nil);
        return 0;
    }
}
