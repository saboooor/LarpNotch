#import "LarpNotch.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdio.h>

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        os_log_t log = os_log_create("com.local.larpnotch", "CornerHookTests");

        // Disabled config must not install hooks.
        NIConfig disabled = NI_DEFAULT_CONFIG;
        disabled.squareTopCorners = NO;
        if (NIInstallCornerHooks(disabled, log)) {
            fprintf(stderr, "FAIL: expected NO when squareTopCorners=NO\n");
            return 1;
        }

        // Enabled config must install once and no-op on second call.
        // Use fixed earRadius mode first to exercise explicit earRadius=8/14/0/16 assertions,
        // then test 1:1 matchCornerRadius dynamic scaling in test #17.
        NIConfig enabled = NI_DEFAULT_CONFIG;
        enabled.matchCornerRadius = NO;
        if (!NIInstallCornerHooks(enabled, log)) {
            fprintf(stderr, "FAIL: NIInstallCornerHooks returned NO\n");
            return 1;
        }
        if (NIInstallCornerHooks(enabled, log)) {
            fprintf(stderr, "FAIL: expected second install call to return NO\n");
            return 1;
        }

        // Dynamic MBGated_CALayer subclass matching MenuBarAgent's gated DisplayItem layers.
        Class gatedCls = objc_allocateClassPair([CALayer class], "MBGated_TestLayer", 0);
        objc_registerClassPair(gatedCls);

        CALayer *root = [CALayer layer];
        root.geometryFlipped = YES;

        // 1. Center HUD pill layer attached to flipped root -> bottom-only corners (0xC).
        CALayer *pill = [[gatedCls alloc] init];
        pill.name = @"SimpleViewDisplayItem-TEST1";
        pill.cornerCurve = @"id1";
        pill.cornerRadius = 19.05;
        [root addSublayer:pill];
        CACornerMask expectedFlippedBottom = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        if (pill.maskedCorners != expectedFlippedBottom) {
            fprintf(stderr, "FAIL: expected flipped pill maskedCorners=0x%lx, got 0x%lx\n",
                    (unsigned long)expectedFlippedBottom, (unsigned long)pill.maskedCorners);
            return 1;
        }

        // Explicit reset to all corners must remain pinned to bottom-only.
        pill.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                             kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        if (pill.maskedCorners != expectedFlippedBottom) {
            fprintf(stderr, "FAIL: pill maskedCorners was not pinned (got 0x%lx)\n",
                    (unsigned long)pill.maskedCorners);
            return 1;
        }

        // 2. Non-flipped root -> bottom-only corners must be MinY (0x3).
        CALayer *unflippedRoot = [CALayer layer];
        unflippedRoot.geometryFlipped = NO;
        CALayer *unflippedPill = [[gatedCls alloc] init];
        unflippedPill.name = @"BackdropViewDisplayItem-TEST2";
        unflippedPill.cornerCurve = @"id1";
        unflippedPill.cornerRadius = 19.05;
        [unflippedRoot addSublayer:unflippedPill];
        CACornerMask expectedUnflippedBottom = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        if (unflippedPill.maskedCorners != expectedUnflippedBottom) {
            fprintf(stderr, "FAIL: expected unflipped pill maskedCorners=0x%lx, got 0x%lx\n",
                    (unsigned long)expectedUnflippedBottom, (unsigned long)unflippedPill.maskedCorners);
            return 1;
        }

        // 3. Regular CALayer (album art thumbnail / inner button) must stay 0xF.
        CACornerMask allCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                  kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        CALayer *thumbnail = [CALayer layer];
        thumbnail.cornerCurve = @"id1";
        thumbnail.cornerRadius = 12.0;
        [root addSublayer:thumbnail];
        if (thumbnail.maskedCorners != allCorners) {
            fprintf(stderr, "FAIL: regular CALayer was modified (got 0x%lx)\n",
                    (unsigned long)thumbnail.maskedCorners);
            return 1;
        }

        // 4. Menu bar item layer (AppMenuItemDisplayItem-*) must stay 0xF and keep its frame.
        CALayer *menuItem = [[gatedCls alloc] init];
        menuItem.name = @"AppMenuItemDisplayItem-TEST3";
        menuItem.anchorPoint = CGPointZero;
        menuItem.cornerCurve = kCACornerCurveContinuous;
        menuItem.cornerRadius = 6.0;
        menuItem.position = CGPointMake(20.0, 0.5);
        menuItem.bounds = CGRectMake(0, 0, 50.0, 37.0);
        [root addSublayer:menuItem];
        if (menuItem.maskedCorners != allCorners || menuItem.position.y != 0.5 || menuItem.bounds.size.height != 37.0) {
            fprintf(stderr, "FAIL: menu bar item layer was modified (mc=0x%lx y=%.2f h=%.2f)\n",
                    (unsigned long)menuItem.maskedCorners, menuItem.position.y, menuItem.bounds.size.height);
            return 1;
        }

        // 5. Top-docking: 0.5 pt inset pill fill docks to y=-1.0 and grows +1.5 pt taller
        // (matching the +1.0 pt extended Center HUD window top at CG Y=-1.0 while pinning the bottom edge).
        CALayer *dockA = [[gatedCls alloc] init];
        dockA.name = @"SimpleViewDisplayItem-DOCKA";
        dockA.anchorPoint = CGPointZero;
        dockA.cornerCurve = @"id1";
        dockA.position = CGPointMake(715.25, 0.5);
        dockA.bounds = CGRectMake(0, 0, 275.5, 37.09);
        [root addSublayer:dockA];
        if (dockA.position.y != -1.0 || fabs(dockA.bounds.size.height - 38.59) > 0.001) {
            fprintf(stderr, "FAIL: dockA expected y=-1.0 h=38.59, got y=%.2f h=%.2f\n",
                    dockA.position.y, dockA.bounds.size.height);
            return 1;
        }

        // Position + bounds set BEFORE cornerCurve:@"id1" must also dock cleanly.
        CALayer *dockB = [[gatedCls alloc] init];
        dockB.name = @"SimpleViewDisplayItem-DOCKB";
        dockB.anchorPoint = CGPointZero;
        dockB.bounds = CGRectMake(0, 0, 207.4, 37.09);
        dockB.position = CGPointMake(751.3, 0.5);
        dockB.cornerCurve = @"id1";
        [root addSublayer:dockB];
        if (dockB.position.y != -1.0 || fabs(dockB.bounds.size.height - 38.59) > 0.001) {
            fprintf(stderr, "FAIL: dockB expected y=-1.0 h=38.59, got y=%.2f h=%.2f\n",
                    dockB.position.y, dockB.bounds.size.height);
            return 1;
        }

        // Subsequent bounds update preserves +1.5 pt height; moving to y=0 uses +1.0 pt extension.
        dockB.bounds = CGRectMake(0, 0, 365.0, 156.5);
        if (fabs(dockB.bounds.size.height - 158.0) > 0.001) {
            fprintf(stderr, "FAIL: dockB expanded expected h=158.0, got %.2f\n", dockB.bounds.size.height);
            return 1;
        }
        dockB.position = CGPointMake(700.0, 0.0);
        if (dockB.position.y != -1.0 || fabs(dockB.bounds.size.height - 157.5) > 0.001) {
            fprintf(stderr, "FAIL: dockB at y=0 expected y=-1.0 h=157.5, got y=%.2f h=%.2f\n",
                    dockB.position.y, dockB.bounds.size.height);
            return 1;
        }
        // Moving to y=-2 (outer halo) clears any added shift cleanly.
        dockB.position = CGPointMake(700.0, -2.0);
        if (dockB.position.y != -2.0 || fabs(dockB.bounds.size.height - 156.5) > 0.001) {
            fprintf(stderr, "FAIL: dockB at y=-2 expected y=-2.0 h=156.5, got y=%.2f h=%.2f\n",
                    dockB.position.y, dockB.bounds.size.height);
            return 1;
        }

        // 6. EventRegionView NSView.frame extends to y=-1.0 (+1.0 pt taller) and survives direct CALayer updates.
        Class eventCls = objc_allocateClassPair([NSView class], "TestEventRegionView", 0);
        class_addMethod(eventCls, @selector(isFlipped), imp_implementationWithBlock(^BOOL(id _self) {
            (void)_self;
            return YES;
        }), "B16@0:8");
        objc_registerClassPair(eventCls);
        NSView *eventView = [[eventCls alloc] initWithFrame:NSZeroRect];
        eventView.wantsLayer = YES;
        eventView.frame = NSMakeRect(714.75, 0.0, 276.5, 38.09);
        [root addSublayer:eventView.layer]; // Must not double-shift after setFrame:.
        if (eventView.frame.origin.y != -1.0 || fabs(eventView.frame.size.height - 39.09) > 0.001) {
            fprintf(stderr, "FAIL: eventView setFrame expected y=-1.0 h=39.09, got y=%.2f h=%.2f\n",
                    eventView.frame.origin.y, eventView.frame.size.height);
            return 1;
        }
        // Direct CALayer animation reset to y=0.0/h=38.09 must remain pinned at y=-1.0/h=39.09.
        eventView.layer.anchorPoint = CGPointZero;
        eventView.layer.position = CGPointMake(714.75, 0.0);
        eventView.layer.bounds = CGRectMake(0, 0, 276.5, 38.09);
        if (eventView.layer.position.y != -1.0 || fabs(eventView.layer.bounds.size.height - 39.09) > 0.001) {
            fprintf(stderr, "FAIL: eventView direct layer update expected y=-1.0 h=39.09, got y=%.2f h=%.2f\n",
                    eventView.layer.position.y, eventView.layer.bounds.size.height);
            return 1;
        }
        // Also verify initWithFrame: followed by backing layer addSublayer: docks cleanly.
        NSView *eventView2 = [[eventCls alloc] initWithFrame:NSMakeRect(714.75, 0.0, 276.5, 38.09)];
        eventView2.wantsLayer = YES;
        [root addSublayer:eventView2.layer];
        if (eventView2.frame.origin.y != -1.0 || fabs(eventView2.frame.size.height - 39.09) > 0.001) {
            fprintf(stderr, "FAIL: eventView2 addSublayer expected y=-1.0 h=39.09, got y=%.2f h=%.2f\n",
                    eventView2.frame.origin.y, eventView2.frame.size.height);
            return 1;
        }

        // 7. Full-screen DisplayItemAppKitWindow extends +1.0 pt above screen top (idempotently),
        // while menu-bar-height windows stay untouched.
        Class winCls = objc_allocateClassPair([NSWindow class], "TestDisplayItemAppKitWindow", 0);
        class_addMethod(winCls, @selector(constrainFrameRect:toScreen:), imp_implementationWithBlock(^NSRect(id _self, NSRect r, NSScreen *s) {
            (void)_self; (void)s;
            return r;
        }), "{CGRect={CGPoint=dd}{CGSize=dd}}56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16@48");
        objc_registerClassPair(winCls);
        NSScreen *mainScreen = [NSScreen mainScreen];
        NSRect sf = mainScreen ? mainScreen.frame : NSMakeRect(0, 0, 1710, 1112);
        NSWindow *hudWin = [[winCls alloc] initWithContentRect:sf
                                                     styleMask:NSWindowStyleMaskBorderless
                                                       backing:NSBackingStoreBuffered
                                                         defer:NO];
        if (mainScreen && fabs(hudWin.frame.size.height - (sf.size.height + 1.0)) > 0.001) {
            fprintf(stderr, "FAIL: hudWin expected h=%.1f, got %.1f\n",
                    sf.size.height + 1.0, hudWin.frame.size.height);
            return 1;
        }
        // Repeated setFrame: with already-extended frame must not grow further.
        [hudWin setFrame:hudWin.frame display:NO];
        if (mainScreen && fabs(hudWin.frame.size.height - (sf.size.height + 1.0)) > 0.001) {
            fprintf(stderr, "FAIL: hudWin double-extended to h=%.1f\n", hudWin.frame.size.height);
            return 1;
        }
        NSRect mbRect = NSMakeRect(sf.origin.x, sf.origin.y + sf.size.height - 38.0, sf.size.width, 38.0);
        NSWindow *mbWin = [[winCls alloc] initWithContentRect:mbRect
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        if (fabs(mbWin.frame.size.height - 38.0) > 0.001) {
            fprintf(stderr, "FAIL: menu bar window was modified to h=%.1f\n", mbWin.frame.size.height);
            return 1;
        }

        // 8. CAPresentationModifier and CABasicAnimation keep docked pill layers pinned at y=-1.0 with height += shift.
        CABasicAnimation *posAnim = [CABasicAnimation animationWithKeyPath:@"position"];
        posAnim.fromValue = [NSValue valueWithPoint:NSMakePoint(715.23, 0.50)];
        posAnim.toValue = [NSValue valueWithPoint:NSMakePoint(715.23, 0.50)];
        [dockA addAnimation:posAnim forKey:@"testPos"];
        CABasicAnimation *storedPosAnim = (CABasicAnimation *)[dockA animationForKey:@"testPos"];
        CGPoint animFrom = [storedPosAnim.fromValue pointValue];
        CGPoint animTo = [storedPosAnim.toValue pointValue];
        if (fabs(animFrom.y - (-1.0)) > 0.001 || fabs(animTo.y - (-1.0)) > 0.001) {
            fprintf(stderr, "FAIL: posAnim expected y=-1.0, got from=%.2f to=%.2f\n", animFrom.y, animTo.y);
            return 1;
        }
        CABasicAnimation *addPosAnim = [CABasicAnimation animationWithKeyPath:@"position"];
        addPosAnim.additive = YES;
        addPosAnim.fromValue = [NSValue valueWithPoint:NSMakePoint(10.0, 1.50)];
        addPosAnim.toValue = [NSValue valueWithPoint:NSMakePoint(0.0, 0.0)];
        [dockA addAnimation:addPosAnim forKey:@"testAddPos"];
        CABasicAnimation *storedAddPos = (CABasicAnimation *)[dockA animationForKey:@"testAddPos"];
        CGPoint addFrom = [storedAddPos.fromValue pointValue];
        if (fabs(addFrom.x - 10.0) > 0.001 || fabs(addFrom.y) > 0.001) {
            fprintf(stderr, "FAIL: addPosAnim expected (10.0, 0.0), got (%.2f, %.2f)\n", addFrom.x, addFrom.y);
            return 1;
        }
        Class pmCls = NSClassFromString(@"CAPresentationModifier");
        if (pmCls) {
            SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
            SEL addPMSel = NSSelectorFromString(@"addPresentationModifier:");
            SEL remPMSel = NSSelectorFromString(@"removePresentationModifier:");
            SEL setValSel = @selector(setValue:);
            SEL setValVelSel = NSSelectorFromString(@"setValue:velocity:");
            SEL valSel = @selector(value);
            id (*initPM)(id, SEL, NSString *, id, BOOL) = (id (*)(id, SEL, NSString *, id, BOOL))[pmCls instanceMethodForSelector:initSel];
            void (*addPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:addPMSel];
            void (*remPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:remPMSel];
            void (*setPMVal)(id, SEL, id) = (void (*)(id, SEL, id))[pmCls instanceMethodForSelector:setValSel];
            void (*setPMValVel)(id, SEL, id, id) = (void (*)(id, SEL, id, id))[pmCls instanceMethodForSelector:setValVelSel];
            id (*getPMVal)(id, SEL) = (id (*)(id, SEL))[pmCls instanceMethodForSelector:valSel];

            id posPM = initPM([pmCls alloc], initSel, @"position",
                              [NSValue valueWithPoint:NSMakePoint(715.23, 0.50)], NO);
            addPM(dockA, addPMSel, posPM);
            CGPoint pmPt = [getPMVal(posPM, valSel) pointValue];
            if (fabs(pmPt.y - (-1.0)) > 0.001) {
                fprintf(stderr, "FAIL: posPM initial expected y=-1.0, got %.2f\n", pmPt.y);
                return 1;
            }
            setPMValVel(posPM, setValVelSel,
                        [NSValue valueWithPoint:NSMakePoint(710.0, 0.50)],
                        [NSValue valueWithPoint:NSMakePoint(-20.0, 15.0)]);
            pmPt = [getPMVal(posPM, valSel) pointValue];
            if (fabs(pmPt.x - 710.0) > 0.001 || fabs(pmPt.y - (-1.0)) > 0.001) {
                fprintf(stderr, "FAIL: posPM setValue:velocity: expected (710.0, -1.0), got (%.2f, %.2f)\n", pmPt.x, pmPt.y);
                return 1;
            }
            id boundsPM = initPM([pmCls alloc], initSel, @"bounds",
                                 [NSValue valueWithRect:NSMakeRect(0, 0, 275.5, 41.10)], NO);
            addPM(dockA, addPMSel, boundsPM);
            NSRect pmR = [getPMVal(boundsPM, valSel) rectValue];
            if (fabs(pmR.size.height - 42.60) > 0.001) {
                fprintf(stderr, "FAIL: boundsPM initial expected h=42.60, got %.2f\n", pmR.size.height);
                return 1;
            }
            setPMVal(boundsPM, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 275.5, 42.00)]);
            pmR = [getPMVal(boundsPM, valSel) rectValue];
            if (fabs(pmR.size.height - 43.50) > 0.001) {
                fprintf(stderr, "FAIL: boundsPM setValue expected h=43.50, got %.2f\n", pmR.size.height);
                return 1;
            }
            id addPMObj = initPM([pmCls alloc], initSel, @"position",
                                 [NSValue valueWithPoint:NSMakePoint(4.0, 1.50)], YES);
            addPM(dockA, addPMSel, addPMObj);
            pmPt = [getPMVal(addPMObj, valSel) pointValue];
            if (fabs(pmPt.x - 4.0) > 0.001 || fabs(pmPt.y) > 0.001) {
                fprintf(stderr, "FAIL: additive posPM expected (4.0, 0.0), got (%.2f, %.2f)\n", pmPt.x, pmPt.y);
                return 1;
            }
            remPM(dockA, remPMSel, posPM);
            remPM(dockA, remPMSel, boundsPM);
            remPM(dockA, remPMSel, addPMObj);
        }

        // 9. Metaball container (parent layer with alphaThreshold filter) gives pill sublayers
        // a 32 pt top bleed (y=-32.0, height += origY + 32.0) in both filter/sublayer orderings.
        Class filterCls = NSClassFromString(@"CAFilter");
        id alphaFilter = nil;
        if (filterCls && [filterCls respondsToSelector:NSSelectorFromString(@"filterWithType:")]) {
            SEL fSel = NSSelectorFromString(@"filterWithType:");
            id (*makeFilter)(id, SEL, NSString *) = (id (*)(id, SEL, NSString *))[filterCls methodForSelector:fSel];
            alphaFilter = makeFilter(filterCls, fSel, @"alphaThreshold");
        }
        if (alphaFilter) {
            // 9a. Filters set BEFORE addSublayer:.
            CALayer *metaA = [[gatedCls alloc] init];
            metaA.name = @"SimpleViewDisplayItem-META-A";
            metaA.filters = @[alphaFilter];
            [root addSublayer:metaA];

            CALayer *metaPillA = [[gatedCls alloc] init];
            metaPillA.name = @"SimpleViewDisplayItem-METAPILL-A";
            metaPillA.anchorPoint = CGPointZero;
            metaPillA.cornerCurve = @"id1";
            metaPillA.position = CGPointMake(715.25, 0.5);
            metaPillA.bounds = CGRectMake(0, 0, 275.5, 37.09);
            [metaA addSublayer:metaPillA];
            if (fabs(metaPillA.position.y - (-32.0)) > 0.001 || fabs(metaPillA.bounds.size.height - 69.59) > 0.001) {
                fprintf(stderr, "FAIL: metaPillA expected y=-32.0 h=69.59, got y=%.2f h=%.2f\n",
                        metaPillA.position.y, metaPillA.bounds.size.height);
                return 1;
            }
            // Subsequent native position/bounds updates keep y=-32.0 and bottom pinned.
            metaPillA.position = CGPointMake(700.0, 0.5);
            metaPillA.bounds = CGRectMake(0, 0, 310.0, 37.09);
            if (fabs(metaPillA.position.y - (-32.0)) > 0.001 || fabs(metaPillA.bounds.size.height - 69.59) > 0.001) {
                fprintf(stderr, "FAIL: metaPillA update expected y=-32.0 h=69.59, got y=%.2f h=%.2f\n",
                        metaPillA.position.y, metaPillA.bounds.size.height);
                return 1;
            }

            // 9b. Sublayer + CAPresentationModifier attached BEFORE filters set on parent.
            CALayer *metaB = [[gatedCls alloc] init];
            metaB.name = @"SimpleViewDisplayItem-META-B";
            [root addSublayer:metaB];

            CALayer *metaPillB = [[gatedCls alloc] init];
            metaPillB.name = @"SimpleViewDisplayItem-METAPILL-B";
            metaPillB.anchorPoint = CGPointZero;
            metaPillB.cornerCurve = @"id1";
            metaPillB.position = CGPointMake(715.25, 0.5);
            metaPillB.bounds = CGRectMake(0, 0, 275.5, 37.09);
            [metaB addSublayer:metaPillB];
            if (fabs(metaPillB.position.y - (-1.0)) > 0.001 || fabs(metaPillB.bounds.size.height - 38.59) > 0.001) {
                fprintf(stderr, "FAIL: metaPillB pre-filter expected y=-1.0 h=38.59, got y=%.2f h=%.2f\n",
                        metaPillB.position.y, metaPillB.bounds.size.height);
                return 1;
            }

            id metaPosPM = nil;
            id metaBoundsPM = nil;
            if (pmCls) {
                SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
                SEL addPMSel = NSSelectorFromString(@"addPresentationModifier:");
                id (*initPM)(id, SEL, NSString *, id, BOOL) = (id (*)(id, SEL, NSString *, id, BOOL))[pmCls instanceMethodForSelector:initSel];
                void (*addPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:addPMSel];
                metaPosPM = initPM([pmCls alloc], initSel, @"position",
                                   [NSValue valueWithPoint:NSMakePoint(715.25, 0.50)], NO);
                metaBoundsPM = initPM([pmCls alloc], initSel, @"bounds",
                                      [NSValue valueWithRect:NSMakeRect(0, 0, 275.5, 37.09)], NO);
                addPM(metaPillB, addPMSel, metaPosPM);
                addPM(metaPillB, addPMSel, metaBoundsPM);
            }

            // Now attach alphaThreshold filter to parent: sublayer & modifiers must upgrade cleanly to -32.0 / 69.59.
            metaB.filters = @[alphaFilter];
            if (fabs(metaPillB.position.y - (-32.0)) > 0.001 || fabs(metaPillB.bounds.size.height - 69.59) > 0.001) {
                fprintf(stderr, "FAIL: metaPillB post-filter expected y=-32.0 h=69.59, got y=%.2f h=%.2f\n",
                        metaPillB.position.y, metaPillB.bounds.size.height);
                return 1;
            }
            if (pmCls && metaPosPM && metaBoundsPM) {
                SEL valSel = @selector(value);
                SEL setValSel = @selector(setValue:);
                SEL remPMSel = NSSelectorFromString(@"removePresentationModifier:");
                id (*getPMVal)(id, SEL) = (id (*)(id, SEL))[pmCls instanceMethodForSelector:valSel];
                void (*setPMVal)(id, SEL, id) = (void (*)(id, SEL, id))[pmCls instanceMethodForSelector:setValSel];
                void (*remPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:remPMSel];

                CGPoint upgradedPt = [getPMVal(metaPosPM, valSel) pointValue];
                NSRect upgradedRect = [getPMVal(metaBoundsPM, valSel) rectValue];
                if (fabs(upgradedPt.y - (-32.0)) > 0.001 || fabs(upgradedRect.size.height - 69.59) > 0.001) {
                    fprintf(stderr, "FAIL: metaPillB upgraded PM expected y=-32.0 h=69.59, got y=%.2f h=%.2f\n",
                            upgradedPt.y, upgradedRect.size.height);
                    return 1;
                }
                // Future raw updates through PM must also preserve -32.0 / +32.5 shift.
                setPMVal(metaPosPM, setValSel, [NSValue valueWithPoint:NSMakePoint(720.0, 0.50)]);
                setPMVal(metaBoundsPM, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 290.0, 40.00)]);
                upgradedPt = [getPMVal(metaPosPM, valSel) pointValue];
                upgradedRect = [getPMVal(metaBoundsPM, valSel) rectValue];
                if (fabs(upgradedPt.y - (-32.0)) > 0.001 || fabs(upgradedRect.size.height - 72.50) > 0.001) {
                    fprintf(stderr, "FAIL: metaPillB subsequent PM expected y=-32.0 h=72.50, got y=%.2f h=%.2f\n",
                            upgradedPt.y, upgradedRect.size.height);
                    return 1;
                }
                remPM(metaPillB, remPMSel, metaPosPM);
                remPM(metaPillB, remPMSel, metaBoundsPM);
            }
            // 10. Unified flat top-corner fill + concave ears overlay attached directly on the metaball pill layer (masksToBounds=NO).
            if (metaPillA.masksToBounds) {
                fprintf(stderr, "FAIL: expected metaPillA.masksToBounds=NO when unified overlay with ears is active\n");
                return 1;
            }
            // Attempting to re-enable masksToBounds while ears are active must stay NO.
            metaPillA.masksToBounds = YES;
            if (metaPillA.masksToBounds) {
                fprintf(stderr, "FAIL: expected metaPillA.masksToBounds pinned to NO while ears are active\n");
                return 1;
            }
            CAShapeLayer *overlayA = nil;
            for (CALayer *sub in metaPillA.sublayers) {
                if ([sub.name isEqualToString:@"LarpNotchTopOverlay"] && [sub isKindOfClass:[CAShapeLayer class]])
                    overlayA = (CAShapeLayer *)sub;
            }
            if (!overlayA || !overlayA.path || metaPillA.sublayers.count != 1 || overlayA.hidden) {
                fprintf(stderr, "FAIL: expected single unified LarpNotchTopOverlay on metaPillA (subs=%lu hid=%d)\n",
                        (unsigned long)metaPillA.sublayers.count, overlayA ? overlayA.hidden : -1);
                return 1;
            }
            // Verify ear-only flipped path covers left/right concave ears + 1 pt edge overlap,
            // leaving the pill's top interior uncovered (top corners are squared natively via maskedCorners).
            // metaPillA is at y=-32, w=310, h=69.59 -> screenTopY=32.0, earRadius=8.0 -> x spans [-8..318].
            CGRect bboxA = CGPathGetBoundingBox(overlayA.path);
            if (fabs(bboxA.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(bboxA) - 318.0) > 0.05 ||
                fabs(bboxA.origin.y - 0.0) > 0.05 || fabs(CGRectGetMaxY(bboxA) - 40.0) > 0.05) {
                fprintf(stderr, "FAIL: ear-only overlayA bbox mismatch (%.2f, %.2f, %.2f, %.2f)\n",
                        bboxA.origin.x, bboxA.origin.y, bboxA.size.width, bboxA.size.height);
                return 1;
            }
            // Concave ear fillets (r=8.0, Y-down) + 1 pt side overlap, NO center top fill-in:
            // Center (155, 35) and inner top-corner points (5, 33) / (305, 33) must NOT be in overlayA.path.
            // Left ear fills inner top-right (-0.8, 32.8) and leaves outer bottom-left cutout (-6.4, 38.4) empty.
            // Right ear fills inner top-left (310.8, 32.8) and leaves outer bottom-right cutout (316.4, 38.4) empty.
            if (!CGPathContainsPoint(overlayA.path, NULL, CGPointMake(0.5, 33.0), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(5.0, 33.0), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(155.0, 35.0), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(305.0, 33.0), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(309.5, 33.0), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(-0.8, 32.8), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(-6.4, 38.4), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(310.8, 32.8), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(316.4, 38.4), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(0.5, 68.5), false)) {
                fprintf(stderr, "FAIL: flipped ear-only overlayA path geometry wrong\n");
                return 1;
            }

            // Dynamic width updates update unified path cleanly with zero drift.
            metaPillA.position = CGPointMake(650.0, 0.5);
            metaPillA.bounds = CGRectMake(0, 0, 410.0, 156.5);
            bboxA = CGPathGetBoundingBox(overlayA.path);
            if (fabs(bboxA.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(bboxA) - 418.0) > 0.05) {
                fprintf(stderr, "FAIL: overlayA expanded tracking mismatch x=[%.2f..%.2f]\n",
                        bboxA.origin.x, CGRectGetMaxX(bboxA));
                return 1;
            }

            // Hiding pill via opacity==0 or hidden==YES automatically hides the unified overlay.
            metaPillA.opacity = 0.0f;
            if (!overlayA.hidden) {
                fprintf(stderr, "FAIL: overlayA should hide when pill opacity==0\n");
                return 1;
            }
            metaPillA.opacity = 1.0f;
            if (overlayA.hidden) {
                fprintf(stderr, "FAIL: overlayA should show when pill opacity restored to 1\n");
                return 1;
            }
            metaPillA.hidden = YES;
            if (!overlayA.hidden) {
                fprintf(stderr, "FAIL: overlayA should hide when pill hidden==YES\n");
                return 1;
            }
            metaPillA.hidden = NO;
            if (overlayA.hidden) {
                fprintf(stderr, "FAIL: overlayA should show when pill hidden restored to NO\n");
                return 1;
            }

            // CABasicAnimation on bounds mirrors to unified overlay.path animation.
            CABasicAnimation *widthAnim = [CABasicAnimation animationWithKeyPath:@"bounds"];
            widthAnim.fromValue = [NSValue valueWithRect:NSMakeRect(0, 0, 207.4, 37.09)];
            widthAnim.toValue = [NSValue valueWithRect:NSMakeRect(0, 0, 366.0, 156.5)];
            [metaPillA addAnimation:widthAnim forKey:@"testOverlayWidth"];
            CABasicAnimation *mirroredPathAnim = (CABasicAnimation *)[overlayA animationForKey:@"testOverlayWidth"];
            if (!mirroredPathAnim || ![mirroredPathAnim.keyPath isEqualToString:@"path"] ||
                !mirroredPathAnim.fromValue || !mirroredPathAnim.toValue) {
                fprintf(stderr, "FAIL: expected mirrored overlay path animation from bounds\n");
                return 1;
            }
            CGRect animFromBox = CGPathGetBoundingBox((__bridge CGPathRef)mirroredPathAnim.fromValue);
            CGRect animToBox = CGPathGetBoundingBox((__bridge CGPathRef)mirroredPathAnim.toValue);
            if (fabs(animFromBox.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(animFromBox) - 215.4) > 0.05 ||
                fabs(animToBox.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(animToBox) - 374.0) > 0.05) {
                fprintf(stderr, "FAIL: mirrored path animation bounds mismatch from=[%.2f..%.2f] to=[%.2f..%.2f]\n",
                        animFromBox.origin.x, CGRectGetMaxX(animFromBox),
                        animToBox.origin.x, CGRectGetMaxX(animToBox));
                return 1;
            }

            // CAPresentationModifier bounds/opacity updates on metaPillB dynamically update unified overlayB.
            if (pmCls) {
                CAShapeLayer *overlayB = nil;
                for (CALayer *sub in metaPillB.sublayers) {
                    if ([sub.name isEqualToString:@"LarpNotchTopOverlay"] && [sub isKindOfClass:[CAShapeLayer class]])
                        overlayB = (CAShapeLayer *)sub;
                }
                if (!overlayB) {
                    fprintf(stderr, "FAIL: missing unified overlayB on metaPillB after metaball filter attach\n");
                    return 1;
                }
                SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
                SEL addPMSel = NSSelectorFromString(@"addPresentationModifier:");
                SEL remPMSel = NSSelectorFromString(@"removePresentationModifier:");
                SEL setValSel = @selector(setValue:);
                id (*initPM)(id, SEL, NSString *, id, BOOL) = (id (*)(id, SEL, NSString *, id, BOOL))[pmCls instanceMethodForSelector:initSel];
                void (*addPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:addPMSel];
                void (*remPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:remPMSel];
                void (*setPMVal)(id, SEL, id) = (void (*)(id, SEL, id))[pmCls instanceMethodForSelector:setValSel];

                id bBoundsPM = initPM([pmCls alloc], initSel, @"bounds",
                                      [NSValue valueWithRect:NSMakeRect(0, 0, 350.0, 40.00)], NO);
                addPM(metaPillB, addPMSel, bBoundsPM);
                CGRect pmBox = CGPathGetBoundingBox(overlayB.path);
                if (fabs(pmBox.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(pmBox) - 358.0) > 0.05) {
                    fprintf(stderr, "FAIL: overlayB initial PM path bbox mismatch [%.2f..%.2f]\n",
                            pmBox.origin.x, CGRectGetMaxX(pmBox));
                    return 1;
                }
                setPMVal(bBoundsPM, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 390.0, 150.0)]);
                pmBox = CGPathGetBoundingBox(overlayB.path);
                if (fabs(pmBox.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(pmBox) - 398.0) > 0.05) {
                    fprintf(stderr, "FAIL: overlayB updated PM path bbox mismatch [%.2f..%.2f]\n",
                            pmBox.origin.x, CGRectGetMaxX(pmBox));
                    return 1;
                }
                remPM(metaPillB, remPMSel, bBoundsPM);
                pmBox = CGPathGetBoundingBox(overlayB.path);
                if (fabs(CGRectGetMaxX(pmBox) - (metaPillB.bounds.size.width + 8.0)) > 0.05) {
                    fprintf(stderr, "FAIL: overlayB did not resync to model bounds after PM removal (maxX=%.2f)\n",
                            CGRectGetMaxX(pmBox));
                    return 1;
                }
            }

            // Unflipped coordinate space unified path check (Y-up).
            CALayer *metaUnflipped = [[gatedCls alloc] init];
            metaUnflipped.name = @"SimpleViewDisplayItem-META-U";
            metaUnflipped.filters = @[alphaFilter];
            [unflippedRoot addSublayer:metaUnflipped];
            CALayer *pillUnflipped = [[gatedCls alloc] init];
            pillUnflipped.name = @"SimpleViewDisplayItem-PILL-U";
            pillUnflipped.anchorPoint = CGPointZero;
            pillUnflipped.cornerCurve = @"id1";
            pillUnflipped.position = CGPointMake(700.0, 0.5);
            pillUnflipped.bounds = CGRectMake(0, 0, 200.0, 37.0);
            [metaUnflipped addSublayer:pillUnflipped];
            CAShapeLayer *overlayU = nil;
            for (CALayer *sub in pillUnflipped.sublayers) {
                if ([sub.name isEqualToString:@"LarpNotchTopOverlay"]) overlayU = (CAShapeLayer *)sub;
            }
            CGFloat topU = pillUnflipped.bounds.size.height;
            if (!overlayU || !overlayU.path ||
                CGPathContainsPoint(overlayU.path, NULL, CGPointMake(100.0, topU - 1.0), false) ||
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(0.5, topU - 1.0), false) ||
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(199.5, topU - 1.0), false) ||
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(-0.8, topU - 0.8), false) ||
                CGPathContainsPoint(overlayU.path, NULL, CGPointMake(-6.4, topU - 6.4), false) ||
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(200.8, topU - 0.8), false) ||
                CGPathContainsPoint(overlayU.path, NULL, CGPointMake(206.4, topU - 6.4), false)) {
                fprintf(stderr, "FAIL: unflipped ear-only overlay path orientation wrong\n");
                return 1;
            }

            // Inserting a pill into a metaball container via insertSublayer:atIndex: must upgrade bleed and attach ear overlay.
            CALayer *metaC = [[gatedCls alloc] init];
            metaC.name = @"SimpleViewDisplayItem-META-C";
            metaC.filters = @[alphaFilter];
            [root insertSublayer:metaC atIndex:0];
            CALayer *pillC = [[gatedCls alloc] init];
            pillC.name = @"SimpleViewDisplayItem-PILL-C";
            pillC.anchorPoint = CGPointZero;
            pillC.cornerCurve = @"id1";
            pillC.position = CGPointMake(751.3, 0.5);
            pillC.bounds = CGRectMake(0, 0, 207.4, 37.09);
            [metaC insertSublayer:pillC atIndex:0];
            if (fabs(pillC.position.y - (-32.0)) > 0.001 || fabs(pillC.bounds.size.height - 69.59) > 0.001 ||
                pillC.sublayers.count != 1 || pillC.masksToBounds) {
                fprintf(stderr, "FAIL: insertSublayer:atIndex: failed bleed/ear overlay attach (y=%.2f h=%.2f subs=%lu mask=%d)\n",
                        pillC.position.y, pillC.bounds.size.height, (unsigned long)pillC.sublayers.count, pillC.masksToBounds);
                return 1;
            }

            // 11. Live reload via NIUpdateCornerConfig: change earRadius, disable ears, toggle squareTopCorners OFF & back ON.
            NIConfig largerEars = enabled;
            largerEars.earRadius = 14.0;
            NIUpdateCornerConfig(largerEars, log);
            bboxA = CGPathGetBoundingBox(overlayA.path);
            if (fabs(bboxA.origin.x - (-14.0)) > 0.05 || fabs(CGRectGetMaxX(bboxA) - 424.0) > 0.05 || overlayA.hidden) {
                fprintf(stderr, "FAIL: live reload earRadius=14 failed (x=[%.2f..%.2f] hid=%d)\n",
                        bboxA.origin.x, CGRectGetMaxX(bboxA), overlayA.hidden);
                return 1;
            }
            NIConfig noEars = enabled;
            noEars.earRadius = 0.0;
            NIUpdateCornerConfig(noEars, log);
            if (!overlayA.hidden || !metaPillA.masksToBounds ||
                metaPillA.maskedCorners != expectedFlippedBottom ||
                fabs(metaPillA.position.y - (-32.0)) > 0.001) {
                fprintf(stderr, "FAIL: live reload earRadius=0 should hide overlay, restore masksToBounds=YES, and keep native maskedCorners squaring (hid=%d mask=%d mc=0x%lx y=%.2f)\n",
                        overlayA.hidden, metaPillA.masksToBounds, (unsigned long)metaPillA.maskedCorners, metaPillA.position.y);
                return 1;
            }
            // Fresh pill added while earRadius=0 & matchCornerRadius=NO must square via maskedCorners without attaching an overlay.
            CALayer *pillNoEars = [[gatedCls alloc] init];
            pillNoEars.name = @"SimpleViewDisplayItem-NO-EARS";
            pillNoEars.anchorPoint = CGPointZero;
            pillNoEars.cornerCurve = @"id1";
            pillNoEars.cornerRadius = 18.55;
            pillNoEars.position = CGPointMake(751.3, 0.5);
            pillNoEars.bounds = CGRectMake(0, 0, 207.4, 37.1);
            [metaC addSublayer:pillNoEars];
            if (pillNoEars.maskedCorners != expectedFlippedBottom ||
                fabs(pillNoEars.position.y - (-32.0)) > 0.001 ||
                pillNoEars.sublayers.count != 0) {
                fprintf(stderr, "FAIL: pill added with ears disabled should square natively with 0 overlay sublayers (mc=0x%lx y=%.2f subs=%lu)\n",
                        (unsigned long)pillNoEars.maskedCorners, pillNoEars.position.y,
                        (unsigned long)pillNoEars.sublayers.count);
                return 1;
            }
            [pillNoEars removeFromSuperlayer];
            NIConfig squareOff = enabled;
            squareOff.squareTopCorners = NO;
            NIUpdateCornerConfig(squareOff, log);
            if (!overlayA.hidden || metaPillA.maskedCorners != allCorners || fabs(metaPillA.position.y - 0.5) > 0.001 ||
                fabs(metaPillA.bounds.size.height - 156.5) > 0.001) {
                fprintf(stderr, "FAIL: live reload squareTopCorners=NO failed (hid=%d mc=0x%lx y=%.2f h=%.2f)\n",
                        overlayA.hidden, (unsigned long)metaPillA.maskedCorners, metaPillA.position.y, metaPillA.bounds.size.height);
                return 1;
            }
            NIUpdateCornerConfig(enabled, log);
            bboxA = CGPathGetBoundingBox(overlayA.path);
            if (metaPillA.maskedCorners != expectedFlippedBottom || fabs(metaPillA.position.y - (-32.0)) > 0.001 ||
                fabs(bboxA.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(bboxA) - 418.0) > 0.05 ||
                overlayA.hidden || metaPillA.masksToBounds) {
                fprintf(stderr, "FAIL: live reload squareTopCorners=YES restore failed (mc=0x%lx y=%.2f x=[%.2f..%.2f] hid=%d mask=%d)\n",
                        (unsigned long)metaPillA.maskedCorners, metaPillA.position.y, bboxA.origin.x, CGRectGetMaxX(bboxA),
                        overlayA.hidden, metaPillA.masksToBounds);
                return 1;
            }

            // 12. Hover enter/exit (y < 0 expansion) & concurrent CAPresentationModifier updates on a metaball pill
            // must NEVER undock the pill, lose ears, or desync screenTopY from rendered position.y.
            NIConfig ear16 = enabled;
            ear16.earRadius = 16.0;
            NIUpdateCornerConfig(ear16, log);

            CALayer *metaSplit = [[gatedCls alloc] init];
            metaSplit.name = @"SimpleViewDisplayItem-90F0751D";
            metaSplit.filters = @[alphaFilter];
            [root addSublayer:metaSplit];

            Class flippedPillViewCls = objc_allocateClassPair([NSView class], "TestFlippedPillView", 0);
            class_addMethod(flippedPillViewCls, @selector(isFlipped), imp_implementationWithBlock(^BOOL(id _self) {
                (void)_self;
                return YES;
            }), "B16@0:8");
            objc_registerClassPair(flippedPillViewCls);

            NSView *mainPillView = [[flippedPillViewCls alloc] initWithFrame:NSZeroRect];
            CALayer *mainPill = [[gatedCls alloc] init];
            mainPill.name = @"SimpleViewDisplayItem-876667A0";
            mainPill.anchorPoint = CGPointZero;
            mainPill.cornerCurve = @"id1";
            mainPill.cornerRadius = 18.8;
            mainPillView.layer = mainPill;
            mainPillView.wantsLayer = YES;
            [metaSplit addSublayer:mainPill];
            mainPillView.frame = NSMakeRect(700.0, 0.5, 258.7, 37.59);

            CAShapeLayer *mainOv = nil;
            for (CALayer *sub in mainPill.sublayers) {
                if ([sub.name isEqualToString:@"LarpNotchTopOverlay"]) mainOv = (CAShapeLayer *)sub;
            }
            if (!mainOv || mainOv.hidden || fabs(mainPillView.frame.origin.y - (-32.0)) > 0.001 ||
                fabs(mainPillView.frame.size.height - 70.09) > 0.001) {
                fprintf(stderr, "FAIL: mainPill rest dock wrong (y=%.2f h=%.2f ovHid=%d)\n",
                        mainPillView.frame.origin.y, mainPillView.frame.size.height, mainOv ? mainOv.hidden : -1);
                return 1;
            }

            // Hover enter via NSView.setFrame: (top shifts upward to y=-1.0, height grows to 40.59 -> bottom 39.59).
            mainPillView.frame = NSMakeRect(695.5, -1.0, 267.7, 40.59);
            CGRect mainHoverBox = CGPathGetBoundingBox(mainOv.path);
            if (mainOv.hidden || fabs(mainPillView.frame.origin.y - (-32.0)) > 0.001 ||
                fabs(mainPillView.frame.size.height - 71.59) > 0.001 ||
                fabs(mainHoverBox.origin.x - (-16.0)) > 0.05 ||
                fabs(CGRectGetMaxX(mainHoverBox) - 283.7) > 0.05 ||
                fabs(mainHoverBox.origin.y - 0.0) > 0.05) {
                fprintf(stderr, "FAIL: hover NSView.setFrame undocked or lost ears (y=%.2f h=%.2f hid=%d box=[%.2f..%.2f y=%.2f])\n",
                        mainPillView.frame.origin.y, mainPillView.frame.size.height, mainOv.hidden,
                        mainHoverBox.origin.x, CGRectGetMaxX(mainHoverBox), mainHoverBox.origin.y);
                return 1;
            }
            // Hover exit back to y=+0.5, h=37.59.
            mainPillView.frame = NSMakeRect(700.0, 0.5, 258.7, 37.59);
            if (mainOv.hidden || fabs(mainPillView.frame.origin.y - (-32.0)) > 0.001 ||
                fabs(mainPillView.frame.size.height - 70.09) > 0.001) {
                fprintf(stderr, "FAIL: hover exit rest frame wrong (y=%.2f h=%.2f hid=%d)\n",
                        mainPillView.frame.origin.y, mainPillView.frame.size.height, mainOv.hidden);
                return 1;
            }

            // Concurrent CAPresentationModifier spring hover enter & exit (position + bounds).
            if (pmCls) {
                SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
                SEL addPMSel = NSSelectorFromString(@"addPresentationModifier:");
                SEL remPMSel = NSSelectorFromString(@"removePresentationModifier:");
                SEL setValSel = @selector(setValue:);
                SEL setValVelSel = NSSelectorFromString(@"setValue:velocity:");
                SEL valSel = @selector(value);
                id (*initPM)(id, SEL, NSString *, id, BOOL) = (id (*)(id, SEL, NSString *, id, BOOL))[pmCls instanceMethodForSelector:initSel];
                void (*addPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:addPMSel];
                void (*remPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:remPMSel];
                void (*setPMVal)(id, SEL, id) = (void (*)(id, SEL, id))[pmCls instanceMethodForSelector:setValSel];
                void (*setPMValVel)(id, SEL, id, id) = (void (*)(id, SEL, id, id))[pmCls instanceMethodForSelector:setValVelSel];
                id (*getPMVal)(id, SEL) = (id (*)(id, SEL))[pmCls instanceMethodForSelector:valSel];

                id hPosPM = initPM([pmCls alloc], initSel, @"position",
                                   [NSValue valueWithPoint:NSMakePoint(700.0, 0.5)], NO);
                id hBoundsPM = initPM([pmCls alloc], initSel, @"bounds",
                                      [NSValue valueWithRect:NSMakeRect(0, 0, 258.7, 37.59)], NO);
                addPM(mainPill, addPMSel, hPosPM);
                addPM(mainPill, addPMSel, hBoundsPM);

                // Hover peak: rawY=-1.0, rawH=40.59 -> posPM.y=-32.0, boundsPM.h=71.59 (bottom=39.59).
                setPMValVel(hPosPM, setValVelSel,
                            [NSValue valueWithPoint:NSMakePoint(695.5, -1.0)],
                            [NSValue valueWithPoint:NSMakePoint(-10.0, -5.0)]);
                setPMVal(hBoundsPM, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 267.7, 40.59)]);
                CGPoint hp = [getPMVal(hPosPM, valSel) pointValue];
                NSRect hb = [getPMVal(hBoundsPM, valSel) rectValue];
                if (fabs(hp.y - (-32.0)) > 0.001 || fabs(hb.size.height - 71.59) > 0.001 || mainOv.hidden) {
                    fprintf(stderr, "FAIL: hover PM peak expected y=-32.0 h=71.59, got y=%.2f h=%.2f hid=%d\n",
                            hp.y, hb.size.height, mainOv.hidden);
                    return 1;
                }
                // Hover exit back to rawY=0.5, rawH=37.59 -> posPM.y=-32.0, boundsPM.h=70.09 (bottom=38.09).
                setPMVal(hPosPM, setValSel, [NSValue valueWithPoint:NSMakePoint(700.0, 0.5)]);
                setPMVal(hBoundsPM, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 258.7, 37.59)]);
                hp = [getPMVal(hPosPM, valSel) pointValue];
                hb = [getPMVal(hBoundsPM, valSel) rectValue];
                if (fabs(hp.y - (-32.0)) > 0.001 || fabs(hb.size.height - 70.09) > 0.001 || mainOv.hidden) {
                    fprintf(stderr, "FAIL: hover PM exit expected y=-32.0 h=70.09, got y=%.2f h=%.2f hid=%d\n",
                            hp.y, hb.size.height, mainOv.hidden);
                    return 1;
                }
                remPM(mainPill, remPMSel, hPosPM);
                remPM(mainPill, remPMSel, hBoundsPM);

                // Pre-attached modifier before layer docks must be retroactively bound and pinned when docking occurs.
                CALayer *latePill = [[gatedCls alloc] init];
                latePill.name = @"SimpleViewDisplayItem-LATE";
                latePill.anchorPoint = CGPointZero;
                latePill.position = CGPointMake(720.0, 0.0);
                latePill.bounds = CGRectZero;
                [metaSplit addSublayer:latePill];
                id latePosPM = initPM([pmCls alloc], initSel, @"position",
                                      [NSValue valueWithPoint:NSMakePoint(720.0, 0.0)], NO);
                addPM(latePill, addPMSel, latePosPM);
                CGPoint lp = [getPMVal(latePosPM, valSel) pointValue];
                if (fabs(lp.y - (-32.0)) > 0.001) {
                    fprintf(stderr, "FAIL: metaball child PM expected y=-32.0 even while model bounds==0, got %.2f\n", lp.y);
                    return 1;
                }
                remPM(latePill, remPMSel, latePosPM);
                [latePill removeFromSuperlayer];
            }

            // 13. Detached split bubble inside metaball container:
            // - Recognized & squared immediately even before cornerCurve="id1"/cornerRadius>0.
            // - Docks cleanly when growing from bounds=(0,0) to (38.1, 37.5).
            // - Clamps facing ears across the 8.5 pt split gap while keeping full 16 pt outer ears.
            // - Restores main pill's right ear immediately when collapsing back to (0,0).
            CALayer *detachedPill = [[gatedCls alloc] init];
            detachedPill.name = @"SimpleViewDisplayItem-E5178988";
            detachedPill.anchorPoint = CGPointZero;
            detachedPill.cornerCurve = kCACornerCurveContinuous;
            detachedPill.cornerRadius = 0.0;
            detachedPill.position = CGPointMake(967.2, 0.5);
            detachedPill.bounds = CGRectZero;
            [metaSplit addSublayer:detachedPill];

            CAShapeLayer *detOv = nil;
            for (CALayer *sub in detachedPill.sublayers) {
                if ([sub.name isEqualToString:@"LarpNotchTopOverlay"]) detOv = (CAShapeLayer *)sub;
            }
            CGRect mainAloneBox = CGPathGetBoundingBox(mainOv.path);
            if (detachedPill.maskedCorners != expectedFlippedBottom || !detOv || !detOv.hidden ||
                fabs(mainAloneBox.origin.x - (-16.0)) > 0.05 ||
                fabs(CGRectGetMaxX(mainAloneBox) - (258.7 + 16.0)) > 0.05) {
                fprintf(stderr, "FAIL: collapsed detached bubble broke main pill or wasn't prepared (mc=0x%lx detHid=%d main=[%.2f..%.2f])\n",
                        (unsigned long)detachedPill.maskedCorners, detOv ? detOv.hidden : -1,
                        mainAloneBox.origin.x, CGRectGetMaxX(mainAloneBox));
                return 1;
            }

            // Reveal detached bubble at x=967.2 (gap = 967.2 - 958.7 = 8.5 pt -> facing ears clamp to 0.25 pt).
            detachedPill.cornerRadius = 18.75;
            detachedPill.bounds = CGRectMake(0, 0, 38.1, 37.5);
            if (fabs(detachedPill.position.y - (-32.0)) > 0.001 ||
                fabs(detachedPill.bounds.size.height - 70.0) > 0.001 || detOv.hidden) {
                fprintf(stderr, "FAIL: detached split bubble did not dock on reveal (y=%.2f h=%.2f hid=%d)\n",
                        detachedPill.position.y, detachedPill.bounds.size.height, detOv.hidden);
                return 1;
            }
            CGRect mainSplitBox = CGPathGetBoundingBox(mainOv.path);
            CGRect detSplitBox = CGPathGetBoundingBox(detOv.path);
            CGFloat mainRightInMeta = 700.0 + CGRectGetMaxX(mainSplitBox);
            CGFloat detLeftInMeta = 967.2 + detSplitBox.origin.x;
            CGFloat channelGap = detLeftInMeta - mainRightInMeta;
            if (fabs(mainSplitBox.origin.x - (-16.0)) > 0.05 ||
                fabs(CGRectGetMaxX(mainSplitBox) - (258.7 + 0.25)) > 0.05 ||
                fabs(detSplitBox.origin.x - (-0.25)) > 0.05 ||
                fabs(CGRectGetMaxX(detSplitBox) - (38.1 + 16.0)) > 0.05 ||
                channelGap < 7.95) {
                fprintf(stderr, "FAIL: split facing-ear clamping wrong (main=[%.2f..%.2f] det=[%.2f..%.2f] channel=%.2f)\n",
                        mainSplitBox.origin.x, CGRectGetMaxX(mainSplitBox),
                        detSplitBox.origin.x, CGRectGetMaxX(detSplitBox), channelGap);
                return 1;
            }

            // Collapse detached bubble back to (0,0) -> hides detOv and restores main pill's full 16 pt right ear.
            detachedPill.bounds = CGRectZero;
            CGRect mainRestoredBox = CGPathGetBoundingBox(mainOv.path);
            if (!detOv.hidden || fabs(detachedPill.position.y - 0.5) > 0.001 ||
                fabs(CGRectGetMaxX(mainRestoredBox) - (258.7 + 16.0)) > 0.05) {
                fprintf(stderr, "FAIL: collapsing detached bubble did not restore main pill right ear (detHid=%d detY=%.2f mainMaxX=%.2f)\n",
                        detOv.hidden, detachedPill.position.y, CGRectGetMaxX(mainRestoredBox));
                return 1;
            }

            // 14. Transparent backgroundColor (alpha==0) hides overlay & restores sibling right ear
            // even while bounds stay non-zero (MenuBarCore post-merge dismissal pattern).
            metaSplit.bounds = CGRectMake(0, 0, 1710.0, 1112.0);
            CGColorRef blackBg = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 1.0);
            CGColorRef clearBg = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 0.0);
            detachedPill.backgroundColor = blackBg;
            detachedPill.cornerRadius = 0.0;
            detachedPill.bounds = CGRectMake(0, 0, 38.1, 37.5);
            if (detOv.hidden) {
                fprintf(stderr, "FAIL: opaque detachedPill should show detOv\n");
                return 1;
            }
            // Test 15a: With cr==0 on compact 38.1x37.5 circle, top corners are squared directly via
            // maskedCorners + metaball bleed, while detOv draws only the concave ears (no center fill-in).
            CGRect zeroCRBox = CGPathGetBoundingBox(detOv.path);
            if (detachedPill.maskedCorners != expectedFlippedBottom ||
                CGPathContainsPoint(detOv.path, NULL, CGPointMake(19.0, 35.0), false) ||
                fabs(CGRectGetMaxX(zeroCRBox) - (38.1 + 16.0)) > 0.05 ||
                fabs(CGRectGetMaxY(zeroCRBox) - (32.0 + 16.0)) > 0.05) {
                fprintf(stderr, "FAIL: cr==0 detached circle should use native maskedCorners + ear-only overlay (mc=0x%lx maxX=%.2f maxY=%.2f)\n",
                        (unsigned long)detachedPill.maskedCorners, CGRectGetMaxX(zeroCRBox), CGRectGetMaxY(zeroCRBox));
                return 1;
            }
            // Test 15b: Re-applying already-docked bounds height must NOT double-shift height (+32 twice).
            CGFloat dockedDetH = detachedPill.bounds.size.height; // 70.0
            detachedPill.bounds = CGRectMake(0, 0, 38.1, dockedDetH);
            if (fabs(detachedPill.bounds.size.height - dockedDetH) > 0.05) {
                fprintf(stderr, "FAIL: double-shifted detachedPill height (got %.2f expected %.2f)\n",
                        detachedPill.bounds.size.height, dockedDetH);
                return 1;
            }
            // Now dismiss via transparent backgroundColor while bounds remain non-zero.
            detachedPill.backgroundColor = clearBg;
            CGRect mainAfterClear = CGPathGetBoundingBox(mainOv.path);
            if (!detOv.hidden || fabs(CGRectGetMaxX(mainAfterClear) - (258.7 + 16.0)) > 0.05) {
                fprintf(stderr, "FAIL: clear backgroundColor did not hide detOv or restore main right ear (detHid=%d mainMaxX=%.2f)\n",
                        detOv.hidden, CGRectGetMaxX(mainAfterClear));
                return 1;
            }
            detachedPill.backgroundColor = blackBg;
            if (detOv.hidden) {
                fprintf(stderr, "FAIL: restoring opaque backgroundColor did not re-show detOv\n");
                return 1;
            }

            // 16. floatingBubbles option: keeps secondary bubble floating (undocked, allCorners, overlay hidden)
            // while keeping the centered main notch pill docked and squared; live-toggleable.
            NIConfig floatCfg = ear16;
            floatCfg.floatingBubbles = YES;
            NIUpdateCornerConfig(floatCfg, log);
            if (!detOv.hidden || detachedPill.maskedCorners != allCorners ||
                fabs(detachedPill.position.y - 0.5) > 0.05 ||
                fabs(detachedPill.bounds.size.height - 37.5) > 0.05) {
                fprintf(stderr, "FAIL: floatingBubbles=YES did not float detachedPill (hid=%d mc=0x%lx y=%.2f h=%.2f)\n",
                        detOv.hidden, (unsigned long)detachedPill.maskedCorners,
                        detachedPill.position.y, detachedPill.bounds.size.height);
                return 1;
            }
            if (mainOv.hidden || mainPill.maskedCorners != expectedFlippedBottom ||
                fabs(mainPillView.frame.origin.y - (-32.0)) > 0.05) {
                fprintf(stderr, "FAIL: floatingBubbles=YES broke main centered pill (hid=%d mc=0x%lx y=%.2f)\n",
                        mainOv.hidden, (unsigned long)mainPill.maskedCorners, mainPillView.frame.origin.y);
                return 1;
            }
            // Newly updated detached bubble while floatingBubbles=YES stays floating.
            detachedPill.bounds = CGRectMake(0, 0, 38.1, 37.5);
            detachedPill.cornerRadius = 18.75;
            if (!detOv.hidden || detachedPill.maskedCorners != allCorners ||
                fabs(detachedPill.position.y - 0.5) > 0.05) {
                fprintf(stderr, "FAIL: detachedPill re-docked while floatingBubbles=YES (hid=%d mc=0x%lx y=%.2f)\n",
                        detOv.hidden, (unsigned long)detachedPill.maskedCorners, detachedPill.position.y);
                return 1;
            }
            // Toggle floatingBubbles back OFF -> detached bubble re-docks cleanly.
            NIUpdateCornerConfig(ear16, log);
            if (detOv.hidden || detachedPill.maskedCorners != expectedFlippedBottom ||
                fabs(detachedPill.position.y - (-32.0)) > 0.05) {
                fprintf(stderr, "FAIL: floatingBubbles=NO did not re-dock detachedPill (hid=%d mc=0x%lx y=%.2f)\n",
                        detOv.hidden, (unsigned long)detachedPill.maskedCorners, detachedPill.position.y);
                return 1;
            }
            CGColorRelease(blackBg);
            CGColorRelease(clearBg);

            // 17. matchCornerRadius (1:1 dynamic ear scaling): ear radius scales 1:1 with pill cornerRadius.
            NIConfig matchCfg = enabled;
            matchCfg.matchCornerRadius = YES;
            matchCfg.earRadius = 0.0; // must still render 1:1 ears when matchCornerRadius=YES
            NIUpdateCornerConfig(matchCfg, log);

            // Expand metaPillA to w=408, visibleH=156 (docked h=188), cr=44.0 -> 1:1 ears span [-44..452].
            metaPillA.bounds = CGRectMake(0, 0, 408.0, 156.0);
            metaPillA.cornerRadius = 44.0;
            CGRect matchBox = CGPathGetBoundingBox(overlayA.path);
            if (overlayA.hidden || metaPillA.masksToBounds ||
                fabs(matchBox.origin.x - (-44.0)) > 0.05 ||
                fabs(CGRectGetMaxX(matchBox) - 452.0) > 0.05) {
                fprintf(stderr, "FAIL: matchCornerRadius=YES expanded cr=44 ear mismatch (x=[%.2f..%.2f] hid=%d mask=%d)\n",
                        matchBox.origin.x, CGRectGetMaxX(matchBox), overlayA.hidden, metaPillA.masksToBounds);
                return 1;
            }
            // Compact active pill w=260, visibleH=37.6, cr=18.8 -> 1:1 ears scale down to [-18.8..278.8].
            metaPillA.bounds = CGRectMake(0, 0, 260.0, 37.6);
            metaPillA.cornerRadius = 18.8;
            matchBox = CGPathGetBoundingBox(overlayA.path);
            if (overlayA.hidden ||
                fabs(matchBox.origin.x - (-18.8)) > 0.05 ||
                fabs(CGRectGetMaxX(matchBox) - 278.8) > 0.05) {
                fprintf(stderr, "FAIL: matchCornerRadius=YES compact cr=18.8 ear mismatch (x=[%.2f..%.2f] hid=%d)\n",
                        matchBox.origin.x, CGRectGetMaxX(matchBox), overlayA.hidden);
                return 1;
            }
            // Standalone cornerRadius CABasicAnimation mirrors a path animation on overlayA.
            CABasicAnimation *crExpandAnim = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
            crExpandAnim.fromValue = @(18.8);
            crExpandAnim.toValue = @(44.0);
            crExpandAnim.duration = 0.25;
            [metaPillA addAnimation:crExpandAnim forKey:@"crExpand"];
            if (![overlayA animationForKey:@"crExpand"]) {
                fprintf(stderr, "FAIL: matchCornerRadius=YES did not mirror cornerRadius animation onto overlayA\n");
                return 1;
            }
            // Idle hardware-notch pill (no active island/activity): suppress software ears when hardware notch exists.
            NSScreen *mainScr = [NSScreen mainScreen] ?: [[NSScreen screens] firstObject];
            if (mainScr && mainScr.safeAreaInsets.top > 0.5 &&
                mainScr.auxiliaryTopLeftArea.size.width > 0.0 &&
                mainScr.auxiliaryTopRightArea.size.width > 0.0) {
                CGFloat hwNotchLeft = NSMaxX(mainScr.auxiliaryTopLeftArea) - mainScr.frame.origin.x;
                CGFloat hwNotchRight = NSMinX(mainScr.auxiliaryTopRightArea) - mainScr.frame.origin.x;
                CGFloat hwNotchW = hwNotchRight - hwNotchLeft;
                CGFloat hwNotchH = mainScr.safeAreaInsets.top;
                CGPoint savedPos = metaPillA.position;
                metaPillA.position = CGPointMake(hwNotchLeft, 0.5);
                metaPillA.bounds = CGRectMake(0, 0, hwNotchW - 0.6, hwNotchH);
                metaPillA.cornerRadius = 18.55;
                if (!overlayA.hidden || metaPillA.maskedCorners != expectedFlippedBottom) {
                    fprintf(stderr, "FAIL: idle hardware-notch pill should hide ear overlay and keep native maskedCorners (hid=%d mc=0x%lx)\n",
                            overlayA.hidden, (unsigned long)metaPillA.maskedCorners);
                    return 1;
                }
                metaPillA.position = savedPos;
                metaPillA.bounds = CGRectMake(0, 0, 260.0, 37.6);
                metaPillA.cornerRadius = 18.8;
            }
            // Toggle matchCornerRadius OFF -> returns to fixed earRadius (8.0 pt).
            NIUpdateCornerConfig(enabled, log);
            matchBox = CGPathGetBoundingBox(overlayA.path);
            if (fabs(matchBox.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(matchBox) - 268.0) > 0.05) {
                fprintf(stderr, "FAIL: matchCornerRadius=NO did not return to fixed 8pt ears (x=[%.2f..%.2f])\n",
                        matchBox.origin.x, CGRectGetMaxX(matchBox));
                return 1;
            }
        }

        // 18. Dynamic primary <-> secondary bubble swaps with floatingBubbles=YES:
        // Reproduces expanding/collapsing a secondary activity bubble (e.g. Screen Recording + Mic):
        // - Primary docked pill sliding to secondary slot via CAPresentationModifier (including with
        //   decaying additive spring offset) must undock immediately, restore allCorners, hide overlay,
        //   and restore masksToBounds without waiting for model commit.
        // - Secondary bubble (born floating with no overlay) expanding to primary via CAPresentationModifier
        //   must dock both PMs, square top corners, and attach/show LarpNotchTopOverlay.
        // - Direct setPosition:/setBounds:/NSView.setFrame: (including anchorPoint.x=0.5) primary->secondary
        //   transitions must cleanly undock & float; niAddPresentationModifier with secondary initialValue
        //   must never prematurely dock.
        if (alphaFilter && pmCls) {
            NIConfig swapCfg = enabled;
            swapCfg.floatingBubbles = YES;
            swapCfg.matchCornerRadius = YES;
            NIUpdateCornerConfig(swapCfg, log);

            CALayer *metaSwap = [[gatedCls alloc] init];
            metaSwap.name = @"SimpleViewDisplayItem-META-SWAP";
            metaSwap.bounds = CGRectMake(0, 0, 1710.0, 1112.0);
            metaSwap.filters = @[alphaFilter];
            [root addSublayer:metaSwap];

            SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
            SEL addPMSel = NSSelectorFromString(@"addPresentationModifier:");
            SEL remPMSel = NSSelectorFromString(@"removePresentationModifier:");
            SEL setValSel = @selector(setValue:);
            SEL valSel = @selector(value);
            id (*initPM)(id, SEL, NSString *, id, BOOL) = (id (*)(id, SEL, NSString *, id, BOOL))[pmCls instanceMethodForSelector:initSel];
            void (*addPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:addPMSel];
            void (*remPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:remPMSel];
            void (*setPMVal)(id, SEL, id) = (void (*)(id, SEL, id))[pmCls instanceMethodForSelector:setValSel];
            id (*getPMVal)(id, SEL) = (id (*)(id, SEL))[pmCls instanceMethodForSelector:valSel];

            // 18a. Layer A starts as primary centered pill (mic), docked at y=-32, h=70.0, with PMs attached.
            CALayer *pillA = [[gatedCls alloc] init];
            pillA.name = @"SimpleViewDisplayItem-SWAP-A";
            pillA.anchorPoint = CGPointZero;
            pillA.cornerCurve = @"id1";
            pillA.cornerRadius = 18.75;
            pillA.masksToBounds = YES;
            pillA.position = CGPointMake(726.0, 0.5);
            pillA.bounds = CGRectMake(0, 0, 258.0, 37.5);
            [metaSwap addSublayer:pillA];

            CAShapeLayer *ovA = nil;
            for (CALayer *sub in pillA.sublayers) {
                if ([sub.name isEqualToString:@"LarpNotchTopOverlay"]) ovA = (CAShapeLayer *)sub;
            }
            if (!ovA || ovA.hidden || pillA.maskedCorners != expectedFlippedBottom ||
                fabs(pillA.position.y - (-32.0)) > 0.05 || fabs(pillA.bounds.size.height - 70.0) > 0.05) {
                fprintf(stderr, "FAIL 18a: pillA did not start docked as primary (ov=%p hid=%d mc=0x%lx y=%.2f h=%.2f)\n",
                        ovA, ovA ? ovA.hidden : -1, (unsigned long)pillA.maskedCorners,
                        pillA.position.y, pillA.bounds.size.height);
                return 1;
            }

            id posPMA = initPM([pmCls alloc], initSel, @"position",
                               [NSValue valueWithPoint:NSMakePoint(726.0, 0.5)], NO);
            id boundsPMA = initPM([pmCls alloc], initSel, @"bounds",
                                  [NSValue valueWithRect:NSMakeRect(0, 0, 258.0, 37.5)], NO);
            addPM(pillA, addPMSel, posPMA);
            addPM(pillA, addPMSel, boundsPMA);

            // Attach a decaying additive spring delta (still visually near center) while target PM moves right.
            id addSpringA = initPM([pmCls alloc], initSel, @"position",
                                   [NSValue valueWithPoint:NSMakePoint(-320.0, 0.0)], YES);
            addPM(pillA, addPMSel, addSpringA);

            // Swap pillA from primary -> secondary via PMs (like orange mic moving right at 00:05).
            setPMVal(posPMA, setValSel, [NSValue valueWithPoint:NSMakePoint(1055.0, 0.5)]);
            setPMVal(boundsPMA, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 38.1, 37.5)]);

            CGPoint posAVal = [getPMVal(posPMA, valSel) pointValue];
            NSRect bndAVal = [getPMVal(boundsPMA, valSel) rectValue];
            if (!ovA.hidden || pillA.maskedCorners != allCorners || !pillA.masksToBounds ||
                fabs(pillA.position.y - 0.5) > 0.05 || fabs(pillA.bounds.size.height - 37.5) > 0.05 ||
                fabs(posAVal.y - 0.5) > 0.05 || fabs(bndAVal.size.height - 37.5) > 0.05) {
                fprintf(stderr, "FAIL 18a: pillA stayed docked after primary->secondary PM swap (hid=%d mc=0x%lx mask=%d modelY=%.2f modelH=%.2f pmY=%.2f pmH=%.2f)\n",
                        ovA.hidden, (unsigned long)pillA.maskedCorners, pillA.masksToBounds,
                        pillA.position.y, pillA.bounds.size.height, posAVal.y, bndAVal.size.height);
                return 1;
            }
            remPM(pillA, remPMSel, addSpringA);

            // 18b. Layer B is born as a floating secondary bubble (no overlay attached yet), then expands to primary via PMs.
            CALayer *pillB = [[gatedCls alloc] init];
            pillB.name = @"SimpleViewDisplayItem-SWAP-B";
            pillB.anchorPoint = CGPointZero;
            pillB.cornerCurve = @"id1";
            pillB.cornerRadius = 18.75;
            pillB.masksToBounds = YES;
            pillB.position = CGPointMake(995.0, 0.5);
            pillB.bounds = CGRectMake(0, 0, 38.1, 37.5);
            [metaSwap addSublayer:pillB];

            if (pillB.maskedCorners != allCorners || fabs(pillB.position.y - 0.5) > 0.05 ||
                fabs(pillB.bounds.size.height - 37.5) > 0.05) {
                fprintf(stderr, "FAIL 18b: pillB did not start floating (mc=0x%lx y=%.2f h=%.2f)\n",
                        (unsigned long)pillB.maskedCorners, pillB.position.y, pillB.bounds.size.height);
                return 1;
            }
            id posPMB = initPM([pmCls alloc], initSel, @"position",
                               [NSValue valueWithPoint:NSMakePoint(995.0, 0.5)], NO);
            id boundsPMB = initPM([pmCls alloc], initSel, @"bounds",
                                  [NSValue valueWithRect:NSMakeRect(0, 0, 38.1, 37.5)], NO);
            addPM(pillB, addPMSel, posPMB);
            addPM(pillB, addPMSel, boundsPMB);
            if (fabs([getPMVal(posPMB, valSel) pointValue].y - 0.5) > 0.05 ||
                fabs([getPMVal(boundsPMB, valSel) rectValue].size.height - 37.5) > 0.05) {
                fprintf(stderr, "FAIL 18b: addPresentationModifier prematurely docked secondary pillB\n");
                return 1;
            }

            // Expand pillB from secondary -> primary (posPM updates first, then boundsPM).
            setPMVal(posPMB, setValSel, [NSValue valueWithPoint:NSMakePoint(665.0, 0.5)]);
            setPMVal(boundsPMB, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 380.0, 96.0)]);
            CAShapeLayer *ovB = nil;
            for (CALayer *sub in pillB.sublayers) {
                if ([sub.name isEqualToString:@"LarpNotchTopOverlay"]) ovB = (CAShapeLayer *)sub;
            }
            CGPoint posBVal = [getPMVal(posPMB, valSel) pointValue];
            NSRect bndBVal = [getPMVal(boundsPMB, valSel) rectValue];
            if (!ovB || ovB.hidden || pillB.maskedCorners != expectedFlippedBottom ||
                fabs(posBVal.y - (-32.0)) > 0.05 || fabs(bndBVal.size.height - 128.5) > 0.05) {
                fprintf(stderr, "FAIL 18b: pillB did not promote to docked primary (ov=%p hid=%d mc=0x%lx pmY=%.2f pmH=%.2f)\n",
                        ovB, ovB ? ovB.hidden : -1, (unsigned long)pillB.maskedCorners, posBVal.y, bndBVal.size.height);
                return 1;
            }

            // Collapse pillB back from primary -> secondary (boundsPM updates first, then posPM).
            setPMVal(boundsPMB, setValSel, [NSValue valueWithRect:NSMakeRect(0, 0, 38.1, 37.5)]);
            setPMVal(posPMB, setValSel, [NSValue valueWithPoint:NSMakePoint(995.0, 0.5)]);
            posBVal = [getPMVal(posPMB, valSel) pointValue];
            bndBVal = [getPMVal(boundsPMB, valSel) rectValue];
            if (!ovB.hidden || pillB.maskedCorners != allCorners || !pillB.masksToBounds ||
                fabs(pillB.position.y - 0.5) > 0.05 || fabs(pillB.bounds.size.height - 37.5) > 0.05 ||
                fabs(posBVal.y - 0.5) > 0.05 || fabs(bndBVal.size.height - 37.5) > 0.05) {
                fprintf(stderr, "FAIL 18b: pillB did not float on collapse back to secondary (hid=%d mc=0x%lx mask=%d modelY=%.2f modelH=%.2f pmY=%.2f pmH=%.2f)\n",
                        ovB.hidden, (unsigned long)pillB.maskedCorners, pillB.masksToBounds,
                        pillB.position.y, pillB.bounds.size.height, posBVal.y, bndBVal.size.height);
                return 1;
            }

            // 18c. Fresh layer born at (0,0) receiving addPresentationModifier with initial secondary position must never dock.
            CALayer *pillC2 = [[gatedCls alloc] init];
            pillC2.name = @"SimpleViewDisplayItem-SWAP-C2";
            pillC2.anchorPoint = CGPointZero;
            pillC2.cornerCurve = @"id1";
            pillC2.position = CGPointZero;
            pillC2.bounds = CGRectZero;
            [metaSwap addSublayer:pillC2];
            id posPMC2 = initPM([pmCls alloc], initSel, @"position",
                                [NSValue valueWithPoint:NSMakePoint(1010.0, 0.5)], NO);
            addPM(pillC2, addPMSel, posPMC2);
            if (fabs([getPMVal(posPMC2, valSel) pointValue].y - 0.5) > 0.05 ||
                pillC2.maskedCorners != allCorners) {
                fprintf(stderr, "FAIL 18c: fresh layer with secondary initial PM docked unexpectedly (y=%.2f mc=0x%lx)\n",
                        [getPMVal(posPMC2, valSel) pointValue].y, (unsigned long)pillC2.maskedCorners);
                return 1;
            }

            // 18d. Direct setPosition: / setBounds: / NSView.setFrame: (anchorPoint.x=0.5) primary->secondary undocking.
            remPM(pillA, remPMSel, posPMA);
            remPM(pillA, remPMSel, boundsPMA);
            pillA.position = CGPointMake(726.0, 0.5);
            pillA.bounds = CGRectMake(0, 0, 258.0, 37.5);
            if (ovA.hidden || fabs(pillA.position.y - (-32.0)) > 0.05) {
                fprintf(stderr, "FAIL 18d: pillA did not re-dock via direct setters\n");
                return 1;
            }
            pillA.position = CGPointMake(1055.0, -32.0); // simulates moving x while y still held docked -32
            if (!ovA.hidden || pillA.maskedCorners != allCorners ||
                fabs(pillA.position.y - 0.5) > 0.05 || fabs(pillA.bounds.size.height - 37.5) > 0.05) {
                fprintf(stderr, "FAIL 18d: direct setPosition primary->secondary did not undock (hid=%d mc=0x%lx y=%.2f h=%.2f)\n",
                        ovA.hidden, (unsigned long)pillA.maskedCorners, pillA.position.y, pillA.bounds.size.height);
                return 1;
            }

            // Test shouldFloatSecondaryView with anchorPoint.x = 0.5 (frame.origin.x near midX-10 -> center=midX+9 -> left=845 still secondary).
            NSView *anchorContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1710.0, 1112.0)];
            anchorContainer.wantsLayer = YES;
            anchorContainer.layer.bounds = CGRectMake(0, 0, 1710.0, 1112.0);
            Class flippedSwapCls = NSClassFromString(@"TestFlippedPillView");
            NSView *anchorView = [[flippedSwapCls alloc] initWithFrame:NSMakeRect(726.0, 0.5, 258.0, 37.5)];
            CALayer *anchorLayer = [[gatedCls alloc] init];
            anchorLayer.name = @"SimpleViewDisplayItem-SWAP-ANCHOR";
            anchorLayer.anchorPoint = CGPointMake(0.5, 0.0);
            anchorLayer.cornerCurve = @"id1";
            anchorLayer.bounds = CGRectMake(0, 0, 258.0, 37.5);
            anchorLayer.position = CGPointMake(855.0, 0.5);
            anchorView.layer = anchorLayer;
            anchorView.wantsLayer = YES;
            [anchorContainer addSubview:anchorView];
            anchorView.frame = NSMakeRect(726.0, 0.5, 258.0, 37.5);
            if (fabs(anchorView.frame.origin.y - (-1.0)) > 0.05) {
                fprintf(stderr, "FAIL 18d: anchorView did not dock as primary (y=%.2f)\n", anchorView.frame.origin.y);
                return 1;
            }
            // Move anchorView to secondary bubble at frame.origin.x = 850 (left=850 >= midX-8=847, width=38 -> center=869).
            // Old buggy code passed frame.origin.x=850 as posX, subtracting 0.5*38 -> bogus left=831 < 847!
            anchorView.frame = NSMakeRect(850.0, 0.5, 38.0, 37.5);
            if (fabs(anchorView.frame.origin.y - 0.5) > 0.05 || anchorLayer.maskedCorners != allCorners) {
                fprintf(stderr, "FAIL 18d: anchorPoint.x=0.5 secondary NSView stayed docked (y=%.2f mc=0x%lx)\n",
                        anchorView.frame.origin.y, (unsigned long)anchorLayer.maskedCorners);
                return 1;
            }

            remPM(pillB, remPMSel, posPMB);
            remPM(pillB, remPMSel, boundsPMB);
            remPM(pillC2, remPMSel, posPMC2);
            [metaSwap removeFromSuperlayer];
            NIUpdateCornerConfig(enabled, log);
        }

        // 19. CenterHUDCampoZoneBackgroundViewComponent CASDFElementLayer top-bleed (strictly scoped).
        Class sdfElemCls = NSClassFromString(@"CASDFElementLayer");
        if (sdfElemCls) {
            // 19a: Mock CenterHUDCampoZoneBackgroundViewComponent layer tree:
            // flippedRoot -> sdfElementsContainer -> primaryOrb(ap=0.5,0.5) -> primarySDFElement(CASDFElementLayer)
            CALayer *campoRoot = [CALayer layer];
            campoRoot.geometryFlipped = YES;
            campoRoot.bounds = CGRectMake(0.0, 0.0, 1728.0, 1117.0);

            CALayer *sdfContainer = [CALayer layer];
            sdfContainer.name = @"SimpleViewDisplayItem-SDFCONTAINER";
            sdfContainer.bounds = CGRectMake(0.0, 0.0, 1728.0, 1117.0);
            [campoRoot addSublayer:sdfContainer];

            CALayer *primaryOrb = [CALayer layer];
            primaryOrb.name = @"SimpleViewDisplayItem-PRIMARYORB";
            primaryOrb.anchorPoint = CGPointMake(0.5, 0.5);
            primaryOrb.position = CGPointMake(864.0, 0.0);
            primaryOrb.bounds = CGRectMake(0.0, 0.0, 220.0, 110.0);
            [sdfContainer addSublayer:primaryOrb];

            CALayer *primarySDF = (CALayer *)[[sdfElemCls alloc] init];
            primarySDF.name = @"SDFElementViewDisplayItem-PRIMARY";
            primarySDF.anchorPoint = CGPointMake(0.5, 0.5);
            primarySDF.cornerCurve = (CALayerCornerCurve)@"id1";
            primarySDF.cornerRadius = 44.0;
            [primaryOrb addSublayer:primarySDF];
            primarySDF.position = CGPointMake(110.0, 55.0);
            primarySDF.bounds = CGRectMake(0.0, 0.0, 220.0, 110.0);

            // Expect +80 pt top bleed with bottom edge fixed at 55 + 0.5*110 = 110:
            // bledH = 190, bledPosY = 55 - 0.5*80 = 15, top = 15 - 95 = -80, bottom = 15 + 95 = 110.
            if (fabs(primarySDF.bounds.size.height - 190.0) > 0.05 ||
                fabs(primarySDF.position.y - 15.0) > 0.05) {
                fprintf(stderr, "FAIL 19a: primarySDF apY=0.5 bleed wrong (posY=%.2f h=%.2f, want 15.0/190.0)\n",
                        primarySDF.position.y, primarySDF.bounds.size.height);
                return 1;
            }
            CGFloat pBottom = primarySDF.position.y + (1.0 - primarySDF.anchorPoint.y) * primarySDF.bounds.size.height;
            CGFloat pTop = primarySDF.position.y - primarySDF.anchorPoint.y * primarySDF.bounds.size.height;
            if (fabs(pBottom - 110.0) > 0.05 || fabs(pTop - (-80.0)) > 0.05) {
                fprintf(stderr, "FAIL 19a: primarySDF edges wrong (top=%.2f bottom=%.2f, want -80/110)\n", pTop, pBottom);
                return 1;
            }
            if (primarySDF.maskedCorners != allCorners || primarySDF.sublayers.count != 0) {
                fprintf(stderr, "FAIL 19a: primarySDF must keep native maskedCorners and zero overlays (mc=0x%lx subs=%lu)\n",
                        (unsigned long)primarySDF.maskedCorners, (unsigned long)primarySDF.sublayers.count);
                return 1;
            }

            // Expand by exact +80 pt (110 -> 190, rawPosY 55 -> 95) and shrink back (190 -> 110, rawPosY 95 -> 55):
            // ensures no lastBledHeight/lastBledPosY aliasing!
            primarySDF.position = CGPointMake(110.0, 95.0);
            primarySDF.bounds = CGRectMake(0.0, 0.0, 260.0, 190.0);
            if (fabs(primarySDF.position.y - 55.0) > 0.05 || fabs(primarySDF.bounds.size.height - 270.0) > 0.05) {
                fprintf(stderr, "FAIL 19a: primarySDF +80 expand aliased (posY=%.2f h=%.2f, want 55.0/270.0)\n",
                        primarySDF.position.y, primarySDF.bounds.size.height);
                return 1;
            }
            primarySDF.position = CGPointMake(110.0, 55.0);
            primarySDF.bounds = CGRectMake(0.0, 0.0, 220.0, 110.0);
            if (fabs(primarySDF.position.y - 15.0) > 0.05 || fabs(primarySDF.bounds.size.height - 190.0) > 0.05) {
                fprintf(stderr, "FAIL 19a: primarySDF -80 shrink aliased (posY=%.2f h=%.2f, want 15.0/190.0)\n",
                        primarySDF.position.y, primarySDF.bounds.size.height);
                return 1;
            }

            // Test apY = 0.0 and bounds-before-position order on secondarySDFElement:
            CALayer *secondarySDF = (CALayer *)[[sdfElemCls alloc] init];
            secondarySDF.name = @"SDFElementViewDisplayItem-SECONDARY";
            secondarySDF.anchorPoint = CGPointMake(0.5, 0.0);
            [primaryOrb addSublayer:secondarySDF];
            secondarySDF.bounds = CGRectMake(0.0, 0.0, 180.0, 90.0);
            secondarySDF.position = CGPointMake(90.0, 2.0);
            if (fabs(secondarySDF.bounds.size.height - 170.0) > 0.05 ||
                fabs(secondarySDF.position.y - (-78.0)) > 0.05) {
                fprintf(stderr, "FAIL 19a: secondarySDF apY=0.0 wrong (posY=%.2f h=%.2f, want -78.0/170.0)\n",
                        secondarySDF.position.y, secondarySDF.bounds.size.height);
                return 1;
            }

            // Collapsing to 0x0 must unbleed cleanly instead of leaving a 0x80 ghost orb:
            secondarySDF.bounds = CGRectZero;
            if (fabs(secondarySDF.bounds.size.height - 0.0) > 0.05 ||
                fabs(secondarySDF.position.y - 2.0) > 0.05) {
                fprintf(stderr, "FAIL 19a: secondarySDF collapse did not unbleed (posY=%.2f h=%.2f, want 2.0/0.0)\n",
                        secondarySDF.position.y, secondarySDF.bounds.size.height);
                return 1;
            }

            // 19b: Flipped NSView backed by CASDFElementLayer inside full-screen Center HUD window.
            Class flippedCampoCls = NSClassFromString(@"TestFlippedPillView");
            NSView *campoHostView = [[flippedCampoCls alloc] initWithFrame:NSMakeRect(0.0, 0.0, 1728.0, 1117.0)];
            campoHostView.wantsLayer = YES;
            [hudWin.contentView addSubview:campoHostView];

            NSView *campoOrbView = [[flippedCampoCls alloc] initWithFrame:NSZeroRect];
            CALayer *viewSDFLayer = (CALayer *)[[sdfElemCls alloc] init];
            viewSDFLayer.name = @"SDFElementViewDisplayItem-VIEW";
            campoOrbView.layer = viewSDFLayer;
            campoOrbView.wantsLayer = YES;
            [campoHostView addSubview:campoOrbView];

            campoOrbView.frame = NSMakeRect(754.0, 0.0, 220.0, 110.0);
            if (fabs(campoOrbView.frame.origin.y - (-80.0)) > 0.05 ||
                fabs(campoOrbView.frame.size.height - 190.0) > 0.05 ||
                fabs(viewSDFLayer.bounds.size.height - 190.0) > 0.05) {
                fprintf(stderr, "FAIL 19b: flipped NSView Campo SDF bleed wrong (frame=(%.1f,%.1f,%.1f,%.1f) layerH=%.1f)\n",
                        campoOrbView.frame.origin.x, campoOrbView.frame.origin.y,
                        campoOrbView.frame.size.width, campoOrbView.frame.size.height,
                        viewSDFLayer.bounds.size.height);
                return 1;
            }
            campoOrbView.frame = NSMakeRect(744.0, 4.0, 240.0, 120.0);
            if (fabs(campoOrbView.frame.origin.y - (-76.0)) > 0.05 ||
                fabs(campoOrbView.frame.size.height - 200.0) > 0.05) {
                fprintf(stderr, "FAIL 19b: flipped NSView Campo SDF update wrong (y=%.1f h=%.1f, want -76/200)\n",
                        campoOrbView.frame.origin.y, campoOrbView.frame.size.height);
                return 1;
            }

            // 19c: CAPresentationModifier (non-additive shifted, additive untouched, initial-attach double-bleed guard).
            Class pmCls2 = NSClassFromString(@"CAPresentationModifier");
            if (pmCls2) {
                SEL initPMSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
                SEL addPMSel = NSSelectorFromString(@"addPresentationModifier:");
                SEL remPMSel = NSSelectorFromString(@"removePresentationModifier:");
                SEL valSel = @selector(value);
                SEL setValSel = @selector(setValue:);
                SEL setValVelSel = NSSelectorFromString(@"setValue:velocity:");

                id (*initPM)(id, SEL, NSString *, id, BOOL) = (id (*)(id, SEL, NSString *, id, BOOL))[pmCls2 instanceMethodForSelector:initPMSel];
                void (*addPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:addPMSel];
                void (*remPM)(id, SEL, id) = (void (*)(id, SEL, id))[CALayer instanceMethodForSelector:remPMSel];
                id (*getVal)(id, SEL) = (id (*)(id, SEL))[pmCls2 instanceMethodForSelector:valSel];
                void (*setVal)(id, SEL, id) = (void (*)(id, SEL, id))[pmCls2 instanceMethodForSelector:setValSel];
                void (*setValVel)(id, SEL, id, id) = (void (*)(id, SEL, id, id))[pmCls2 instanceMethodForSelector:setValVelSel];

                CALayer *pmSDF = (CALayer *)[[sdfElemCls alloc] init];
                pmSDF.name = @"SDFElementViewDisplayItem-PM";
                pmSDF.anchorPoint = CGPointMake(0.5, 0.5);
                [primaryOrb addSublayer:pmSDF];
                pmSDF.position = CGPointMake(110.0, 55.0);
                pmSDF.bounds = CGRectMake(0.0, 0.0, 220.0, 110.0); // bled -> posY=15, h=190

                // Initial-attach double-bleed guard: PM initialized from already-bled model values must NOT bleed twice.
                CGPoint bledModelPos = pmSDF.position;
                CGRect bledModelBounds = pmSDF.bounds;
                id posPM = initPM([pmCls2 alloc], initPMSel, @"position",
                                  [NSValue valueWithBytes:&bledModelPos objCType:@encode(CGPoint)], NO);
                id boundsPM = initPM([pmCls2 alloc], initPMSel, @"bounds",
                                     [NSValue valueWithBytes:&bledModelBounds objCType:@encode(CGRect)], NO);
                CGPoint springDelta = CGPointMake(0.0, 12.0);
                id addPosPM = initPM([pmCls2 alloc], initPMSel, @"position",
                                     [NSValue valueWithBytes:&springDelta objCType:@encode(CGPoint)], YES);
                addPM(pmSDF, addPMSel, posPM);
                addPM(pmSDF, addPMSel, boundsPM);
                addPM(pmSDF, addPMSel, addPosPM);

                CGPoint gotPos = CGPointZero;
                [(NSValue *)getVal(posPM, valSel) getValue:&gotPos size:sizeof(gotPos)];
                CGRect gotBounds = CGRectZero;
                [(NSValue *)getVal(boundsPM, valSel) getValue:&gotBounds size:sizeof(gotBounds)];
                CGPoint gotAdd = CGPointZero;
                [(NSValue *)getVal(addPosPM, valSel) getValue:&gotAdd size:sizeof(gotAdd)];
                if (fabs(gotPos.y - 15.0) > 0.05 || fabs(gotBounds.size.height - 190.0) > 0.05 ||
                    fabs(gotAdd.y - 12.0) > 0.05) {
                    fprintf(stderr, "FAIL 19c: Campo PM initial attach wrong (posY=%.2f h=%.2f addY=%.2f, want 15/190/12)\n",
                            gotPos.y, gotBounds.size.height, gotAdd.y);
                    return 1;
                }

                // Live setValue: and setValue:velocity: updates shift cleanly.
                CGPoint nextRawPos = CGPointMake(110.0, 70.0);
                CGPoint vel = CGPointMake(0.0, 120.0);
                setValVel(posPM, setValVelSel,
                          [NSValue valueWithBytes:&nextRawPos objCType:@encode(CGPoint)],
                          [NSValue valueWithBytes:&vel objCType:@encode(CGPoint)]);
                CGRect nextRawBounds = CGRectMake(0.0, 0.0, 260.0, 140.0);
                setVal(boundsPM, setValSel, [NSValue valueWithBytes:&nextRawBounds objCType:@encode(CGRect)]);
                [(NSValue *)getVal(posPM, valSel) getValue:&gotPos size:sizeof(gotPos)];
                [(NSValue *)getVal(boundsPM, valSel) getValue:&gotBounds size:sizeof(gotBounds)];
                if (fabs(gotPos.y - 30.0) > 0.05 || fabs(gotBounds.size.height - 220.0) > 0.05) {
                    fprintf(stderr, "FAIL 19c: Campo PM live update wrong (posY=%.2f h=%.2f, want 30/220)\n",
                            gotPos.y, gotBounds.size.height);
                    return 1;
                }

                // 19e: Live toggle squareTopCorners OFF restores exact raw model, NSView.frame, and PM values!
                NIConfig disabledCampo = enabled;
                disabledCampo.squareTopCorners = NO;
                NIUpdateCornerConfig(disabledCampo, log);

                [(NSValue *)getVal(posPM, valSel) getValue:&gotPos size:sizeof(gotPos)];
                [(NSValue *)getVal(boundsPM, valSel) getValue:&gotBounds size:sizeof(gotBounds)];
                if (fabs(primarySDF.position.y - 55.0) > 0.05 || fabs(primarySDF.bounds.size.height - 110.0) > 0.05 ||
                    fabs(campoOrbView.frame.origin.y - 4.0) > 0.05 || fabs(campoOrbView.frame.size.height - 120.0) > 0.05 ||
                    fabs(pmSDF.position.y - 55.0) > 0.05 || fabs(pmSDF.bounds.size.height - 110.0) > 0.05 ||
                    fabs(gotPos.y - 70.0) > 0.05 || fabs(gotBounds.size.height - 140.0) > 0.05) {
                    fprintf(stderr, "FAIL 19e: Campo live-reload OFF did not restore exact raw values (prim=%.1f/%.1f view=%.1f/%.1f pmModel=%.1f/%.1f pmVal=%.1f/%.1f)\n",
                            primarySDF.position.y, primarySDF.bounds.size.height,
                            campoOrbView.frame.origin.y, campoOrbView.frame.size.height,
                            pmSDF.position.y, pmSDF.bounds.size.height,
                            gotPos.y, gotBounds.size.height);
                    return 1;
                }

                // Live toggle back ON re-applies exact +80 bleed across model, NSView, and PMs!
                NIUpdateCornerConfig(enabled, log);
                [(NSValue *)getVal(posPM, valSel) getValue:&gotPos size:sizeof(gotPos)];
                [(NSValue *)getVal(boundsPM, valSel) getValue:&gotBounds size:sizeof(gotBounds)];
                if (fabs(primarySDF.position.y - 15.0) > 0.05 || fabs(primarySDF.bounds.size.height - 190.0) > 0.05 ||
                    fabs(campoOrbView.frame.origin.y - (-76.0)) > 0.05 || fabs(campoOrbView.frame.size.height - 200.0) > 0.05 ||
                    fabs(gotPos.y - 30.0) > 0.05 || fabs(gotBounds.size.height - 220.0) > 0.05) {
                    fprintf(stderr, "FAIL 19e: Campo live-reload ON did not re-apply bleed (prim=%.1f/%.1f view=%.1f/%.1f pmVal=%.1f/%.1f)\n",
                            primarySDF.position.y, primarySDF.bounds.size.height,
                            campoOrbView.frame.origin.y, campoOrbView.frame.size.height,
                            gotPos.y, gotBounds.size.height);
                    return 1;
                }

                remPM(pmSDF, remPMSel, posPM);
                remPM(pmSDF, remPMSel, boundsPM);
                remPM(pmSDF, remPMSel, addPosPM);
            }

            // 19d: CABasicAnimation on Campo CASDFElementLayer (non-additive shifted, additive untouched).
            CABasicAnimation *nonAddPosAnim = [CABasicAnimation animationWithKeyPath:@"position"];
            CGPoint fromP = CGPointMake(110.0, 55.0), toP = CGPointMake(110.0, 75.0);
            nonAddPosAnim.fromValue = [NSValue valueWithBytes:&fromP objCType:@encode(CGPoint)];
            nonAddPosAnim.toValue = [NSValue valueWithBytes:&toP objCType:@encode(CGPoint)];
            [primarySDF addAnimation:nonAddPosAnim forKey:@"campoPos"];
            CABasicAnimation *storedPosAnim = (CABasicAnimation *)[primarySDF animationForKey:@"campoPos"];
            CGPoint storedFromP = CGPointZero, storedToP = CGPointZero;
            [(NSValue *)storedPosAnim.fromValue getValue:&storedFromP size:sizeof(storedFromP)];
            [(NSValue *)storedPosAnim.toValue getValue:&storedToP size:sizeof(storedToP)];
            if (fabs(storedFromP.y - 15.0) > 0.05 || fabs(storedToP.y - 35.0) > 0.05) {
                fprintf(stderr, "FAIL 19d: Campo non-additive position anim wrong (fromY=%.2f toY=%.2f, want 15/35)\n",
                        storedFromP.y, storedToP.y);
                return 1;
            }
            CABasicAnimation *addPosAnim = [CABasicAnimation animationWithKeyPath:@"position.y"];
            addPosAnim.additive = YES;
            addPosAnim.fromValue = @(14.0);
            addPosAnim.toValue = @(0.0);
            [primarySDF addAnimation:addPosAnim forKey:@"campoAddPos"];
            CABasicAnimation *storedAddAnim = (CABasicAnimation *)[primarySDF animationForKey:@"campoAddPos"];
            if (fabs([storedAddAnim.fromValue doubleValue] - 14.0) > 0.05) {
                fprintf(stderr, "FAIL 19d: Campo additive position anim must remain untouched (from=%.2f)\n",
                        [storedAddAnim.fromValue doubleValue]);
                return 1;
            }
            [primarySDF removeAllAnimations];

            // 19f: Strict scoping negative checks.
            CALayer *otherSDF = (CALayer *)[[sdfElemCls alloc] init];
            otherSDF.name = @"SpotlightOrbSDF";
            otherSDF.anchorPoint = CGPointMake(0.5, 0.5);
            [primaryOrb addSublayer:otherSDF];
            otherSDF.position = CGPointMake(110.0, 55.0);
            otherSDF.bounds = CGRectMake(0.0, 0.0, 220.0, 110.0);
            if (fabs(otherSDF.position.y - 55.0) > 0.05 || fabs(otherSDF.bounds.size.height - 110.0) > 0.05) {
                fprintf(stderr, "FAIL 19f: non-Campo CASDFElementLayer was modified (posY=%.2f h=%.2f)\n",
                        otherSDF.position.y, otherSDF.bounds.size.height);
                return 1;
            }

            CALayer *plainNamedLayer = [CALayer layer];
            plainNamedLayer.name = @"SDFElementViewDisplayItem-NOTSDF";
            plainNamedLayer.anchorPoint = CGPointMake(0.5, 0.5);
            [primaryOrb addSublayer:plainNamedLayer];
            plainNamedLayer.position = CGPointMake(110.0, 55.0);
            plainNamedLayer.bounds = CGRectMake(0.0, 0.0, 220.0, 110.0);
            if (fabs(plainNamedLayer.position.y - 55.0) > 0.05 || fabs(plainNamedLayer.bounds.size.height - 110.0) > 0.05) {
                fprintf(stderr, "FAIL 19f: plain CALayer with SDFElement prefix was modified (posY=%.2f h=%.2f)\n",
                        plainNamedLayer.position.y, plainNamedLayer.bounds.size.height);
                return 1;
            }

            // CASDFElementLayer in short menu-bar window (height <= 100) must NOT be modified.
            NSWindow *shortWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(0.0, 1079.0, 1728.0, 38.0)
                                                             styleMask:NSWindowStyleMaskBorderless
                                                               backing:NSBackingStoreBuffered
                                                                 defer:NO];
            NSView *shortHost = [[flippedCampoCls alloc] initWithFrame:NSMakeRect(0.0, 0.0, 1728.0, 38.0)];
            shortHost.wantsLayer = YES;
            shortWin.contentView = shortHost;
            NSView *shortSDFView = [[flippedCampoCls alloc] initWithFrame:NSZeroRect];
            CALayer *shortSDFLayer = (CALayer *)[[sdfElemCls alloc] init];
            shortSDFLayer.name = @"SDFElementViewDisplayItem-MENUBAR";
            shortSDFView.layer = shortSDFLayer;
            shortSDFView.wantsLayer = YES;
            [shortHost addSubview:shortSDFView];
            shortSDFView.frame = NSMakeRect(10.0, 0.0, 100.0, 38.0);
            if (fabs(shortSDFView.frame.origin.y - 0.0) > 0.05 || fabs(shortSDFView.frame.size.height - 38.0) > 0.05) {
                fprintf(stderr, "FAIL 19f: short menu-bar window CASDFElementLayer was modified (y=%.2f h=%.2f)\n",
                        shortSDFView.frame.origin.y, shortSDFView.frame.size.height);
                return 1;
            }
            [campoHostView removeFromSuperview];
        }

        printf("CornerHooks fixture passed (flipped=0x%lx unflipped=0x%lx regular=0x%lx menuItem=0x%lx dockY=%.1f dockH=%.2f eventH=%.2f hudWinH=%.1f)\n",
               (unsigned long)pill.maskedCorners,
               (unsigned long)unflippedPill.maskedCorners,
               (unsigned long)thumbnail.maskedCorners,
               (unsigned long)menuItem.maskedCorners,
               dockA.position.y,
               dockA.bounds.size.height,
               eventView.frame.size.height,
               hudWin.frame.size.height);
        return 0;
    }
}
