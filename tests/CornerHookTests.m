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
        NIConfig enabled = NI_DEFAULT_CONFIG;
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
            // Verify unified flipped path covers top bleed + flat top-corner fill + left/right concave ears.
            // metaPillA is at y=-32, w=310, h=69.59 -> screenTopY=32.0, earRadius=8.0 -> x spans [-8..318].
            CGRect bboxA = CGPathGetBoundingBox(overlayA.path);
            if (fabs(bboxA.origin.x - (-8.0)) > 0.05 || fabs(CGRectGetMaxX(bboxA) - 318.0) > 0.05 ||
                fabs(bboxA.origin.y - 0.0) > 0.05) {
                fprintf(stderr, "FAIL: unified overlayA bbox mismatch (%.2f, %.2f, %.2f, %.2f)\n",
                        bboxA.origin.x, bboxA.origin.y, bboxA.size.width, bboxA.size.height);
                return 1;
            }
            // Flat top-corner fill inside pill bounds (y >= 32.0) + left/right concave fillets (r=8.0, Y-down):
            // Left ear fills inner top-right (-0.8, 32.8) and leaves outer bottom-left cutout (-6.4, 38.4) empty.
            // Right ear fills inner top-left (310.8, 32.8) and leaves outer bottom-right cutout (316.4, 38.4) empty.
            if (!CGPathContainsPoint(overlayA.path, NULL, CGPointMake(1.0, 33.0), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(155.0, 35.0), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(309.0, 33.0), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(-0.8, 32.8), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(-6.4, 38.4), false) ||
                !CGPathContainsPoint(overlayA.path, NULL, CGPointMake(310.8, 32.8), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(316.4, 38.4), false) ||
                CGPathContainsPoint(overlayA.path, NULL, CGPointMake(1.0, 68.5), false)) {
                fprintf(stderr, "FAIL: flipped unified overlayA path geometry wrong\n");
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
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(100.0, topU - 1.0), false) ||
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(-0.8, topU - 0.8), false) ||
                CGPathContainsPoint(overlayU.path, NULL, CGPointMake(-6.4, topU - 6.4), false) ||
                !CGPathContainsPoint(overlayU.path, NULL, CGPointMake(200.8, topU - 0.8), false) ||
                CGPathContainsPoint(overlayU.path, NULL, CGPointMake(206.4, topU - 6.4), false)) {
                fprintf(stderr, "FAIL: unflipped unified overlay path orientation wrong\n");
                return 1;
            }

            // Inserting a pill into a metaball container via insertSublayer:atIndex: must upgrade bleed and attach unified overlay.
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
                fprintf(stderr, "FAIL: insertSublayer:atIndex: failed bleed/unified overlay attach (y=%.2f h=%.2f subs=%lu mask=%d)\n",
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
            bboxA = CGPathGetBoundingBox(overlayA.path);
            if (overlayA.hidden || fabs(bboxA.origin.x - 0.0) > 0.05 || fabs(CGRectGetMaxX(bboxA) - 410.0) > 0.05 || !metaPillA.masksToBounds) {
                fprintf(stderr, "FAIL: live reload earRadius=0 should keep flat top fill [0..410] without ears and restore masksToBounds=YES (x=[%.2f..%.2f] hid=%d mask=%d)\n",
                        bboxA.origin.x, CGRectGetMaxX(bboxA), overlayA.hidden, metaPillA.masksToBounds);
                return 1;
            }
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

            NIUpdateCornerConfig(enabled, log);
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
