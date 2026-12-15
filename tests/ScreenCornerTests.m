#import "LarpNotch.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <math.h>
#import <stdio.h>

static CGPathRef createSyntheticBezelPath(CGFloat W, CGFloat H, CGFloat topCornerR) {
    CGMutablePathRef p = CGPathCreateMutable();
    static const CGFloat k = 0.5522847498307936;
    CGFloat kr = k * topCornerR;
    // AppKit Y-up: sharp bottom corners, rounded top corners (matching MacBook Pro display bezel).
    CGPathMoveToPoint(p, NULL, 0.0, 0.0);
    CGPathAddLineToPoint(p, NULL, W, 0.0);
    CGPathAddLineToPoint(p, NULL, W, H - topCornerR);
    if (topCornerR > 0.0) {
        CGPathAddCurveToPoint(p, NULL,
                              W, H - topCornerR + kr,
                              W - topCornerR + kr, H,
                              W - topCornerR, H);
    } else {
        CGPathAddLineToPoint(p, NULL, W, H);
    }
    CGPathAddLineToPoint(p, NULL, topCornerR, H);
    if (topCornerR > 0.0) {
        CGPathAddCurveToPoint(p, NULL,
                              topCornerR - kr, H,
                              0.0, H - topCornerR + kr,
                              0.0, H - topCornerR);
    } else {
        CGPathAddLineToPoint(p, NULL, 0.0, H);
    }
    CGPathCloseSubpath(p);
    return p;
}

static CGPathRef createCGPathFromNSBezier(NSBezierPath *bp) {
    if (!bp) return NULL;
    CGMutablePathRef path = CGPathCreateMutable();
    NSInteger count = [bp elementCount];
    NSPoint pts[3];
    for (NSInteger i = 0; i < count; i++) {
        switch ([bp elementAtIndex:i associatedPoints:pts]) {
            case NSBezierPathElementMoveTo:
                CGPathMoveToPoint(path, NULL, pts[0].x, pts[0].y);
                break;
            case NSBezierPathElementLineTo:
                CGPathAddLineToPoint(path, NULL, pts[0].x, pts[0].y);
                break;
            case NSBezierPathElementCubicCurveTo:
                CGPathAddCurveToPoint(path, NULL, pts[0].x, pts[0].y, pts[1].x, pts[1].y, pts[2].x, pts[2].y);
                break;
            case NSBezierPathElementQuadraticCurveTo:
                CGPathAddQuadCurveToPoint(path, NULL, pts[0].x, pts[0].y, pts[1].x, pts[1].y);
                break;
            case NSBezierPathElementClosePath:
                CGPathCloseSubpath(path);
                break;
        }
    }
    return path;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];

        // 1. Synthetic top-rounded display (1710x1112, topCornerR=24) -> bottom-left and bottom-right masks.
        CGSize sz = CGSizeMake(1710.0, 1112.0);
        CGPathRef roundedBezel = createSyntheticBezelPath(sz.width, sz.height, 24.0);
        CGSize blBox = CGSizeZero, brBox = CGSizeZero;
        CGPathRef blMask = NICreateBottomCornerMaskPath(roundedBezel, sz, NO, &blBox);
        CGPathRef brMask = NICreateBottomCornerMaskPath(roundedBezel, sz, YES, &brBox);
        if (!blMask || !brMask || blBox.width < 24.0 || blBox.height < 24.0 ||
            brBox.width < 24.0 || brBox.height < 24.0) {
            fprintf(stderr, "FAIL: synthetic bottom corner mask creation failed (bl=%.1fx%.1f br=%.1fx%.1f)\n",
                    blBox.width, blBox.height, brBox.width, brBox.height);
            return 1;
        }
        // Bottom-left: corner tip filled (evenOdd=true), interior & flat edges transparent.
        if (!CGPathContainsPoint(blMask, NULL, CGPointMake(1.0, 1.0), true) ||
            CGPathContainsPoint(blMask, NULL, CGPointMake(12.0, 12.0), true) ||
            CGPathContainsPoint(blMask, NULL, CGPointMake(blBox.width - 0.5, 0.5), true) ||
            CGPathContainsPoint(blMask, NULL, CGPointMake(0.5, blBox.height - 0.5), true)) {
            fprintf(stderr, "FAIL: synthetic bottom-left mask geometry wrong\n");
            return 1;
        }
        // Bottom-right: corner tip filled, interior & flat edges transparent.
        if (!CGPathContainsPoint(brMask, NULL, CGPointMake(brBox.width - 1.0, 1.0), true) ||
            CGPathContainsPoint(brMask, NULL, CGPointMake(brBox.width - 12.0, 12.0), true) ||
            CGPathContainsPoint(brMask, NULL, CGPointMake(0.5, 0.5), true) ||
            CGPathContainsPoint(brMask, NULL, CGPointMake(brBox.width - 0.5, brBox.height - 0.5), true)) {
            fprintf(stderr, "FAIL: synthetic bottom-right mask geometry wrong\n");
            return 1;
        }
        // 1b. Custom radius override scaling (e.g. 12pt vs 24pt top corner radius -> half-size corner box).
        CGSize scaledBLBox = CGSizeZero, scaledBRBox = CGSizeZero;
        CGPathRef scaledBL = NICreateBottomCornerMaskPathWithRadius(roundedBezel, sz, NO, 12.0, 24.0, &scaledBLBox);
        CGPathRef scaledBR = NICreateBottomCornerMaskPathWithRadius(roundedBezel, sz, YES, 12.0, 24.0, &scaledBRBox);
        if (!scaledBL || !scaledBR ||
            scaledBLBox.width < 12.0 || scaledBLBox.width > 16.0 ||
            scaledBRBox.width < 12.0 || scaledBRBox.width > 16.0 ||
            !CGPathContainsPoint(scaledBL, NULL, CGPointMake(0.5, 0.5), true) ||
            CGPathContainsPoint(scaledBL, NULL, CGPointMake(scaledBLBox.width - 0.5, 0.5), true) ||
            !CGPathContainsPoint(scaledBR, NULL, CGPointMake(scaledBRBox.width - 0.5, 0.5), true) ||
            CGPathContainsPoint(scaledBR, NULL, CGPointMake(0.5, 0.5), true)) {
            fprintf(stderr, "FAIL: custom radius scaled bottom corner mask invalid (bl=%.1fx%.1f br=%.1fx%.1f)\n",
                    scaledBLBox.width, scaledBLBox.height, scaledBRBox.width, scaledBRBox.height);
            return 1;
        }
        CGPathRelease(scaledBL);
        CGPathRelease(scaledBR);

        // 1c. Fallback continuous curve mask with explicit radius.
        CGSize fbBox = CGSizeZero;
        CGPathRef fbMask = NICreateFallbackBottomCornerMaskPath(23.67, NO, &fbBox);
        if (!fbMask || fbBox.width < 24.0 ||
            !CGPathContainsPoint(fbMask, NULL, CGPointMake(0.5, 0.5), true) ||
            CGPathContainsPoint(fbMask, NULL, CGPointMake(20.0, 20.0), true)) {
            fprintf(stderr, "FAIL: fallback bottom corner mask invalid\n");
            return 1;
        }
        CGPathRelease(fbMask);

        CGPathRelease(blMask);
        CGPathRelease(brMask);
        CGPathRelease(roundedBezel);

        // 2. Sharp rectangular display (external monitor with 0 corner radius) -> returns NULL.
        CGPathRef sharpBezel = createSyntheticBezelPath(sz.width, sz.height, 0.0);
        if (NICreateBottomCornerMaskPath(sharpBezel, sz, NO, NULL) != NULL ||
            NICreateBottomCornerMaskPath(sharpBezel, sz, YES, NULL) != NULL) {
            fprintf(stderr, "FAIL: sharp rectangular bezel should not produce bottom corner masks\n");
            return 1;
        }
        CGPathRelease(sharpBezel);

        // 3. Real hardware NSScreen bezelPath check (when available on built-in MacBook display).
        NSScreen *mainScr = [NSScreen mainScreen];
        BOOL testedReal = NO;
        SEL bezelSel = NSSelectorFromString(@"bezelPath");
        if (mainScr && [mainScr respondsToSelector:bezelSel]) {
            id raw = ((id (*)(id, SEL))objc_msgSend)(mainScr, bezelSel);
            if ([raw isKindOfClass:[NSBezierPath class]]) {
                CGPathRef realBezel = createCGPathFromNSBezier((NSBezierPath *)raw);
                if (realBezel) {
                    CGSize rBLBox = CGSizeZero, rBRBox = CGSizeZero;
                    CGPathRef rBL = NICreateBottomCornerMaskPath(realBezel, mainScr.frame.size, NO, &rBLBox);
                    CGPathRef rBR = NICreateBottomCornerMaskPath(realBezel, mainScr.frame.size, YES, &rBRBox);
                    if (mainScr.safeAreaInsets.top > 0.5) {
                        if (!rBL || !rBR ||
                            !CGPathContainsPoint(rBL, NULL, CGPointMake(0.5, 0.5), true) ||
                            CGPathContainsPoint(rBL, NULL, CGPointMake(rBLBox.width - 1.0, 0.5), true) ||
                            !CGPathContainsPoint(rBR, NULL, CGPointMake(rBRBox.width - 0.5, 0.5), true) ||
                            CGPathContainsPoint(rBR, NULL, CGPointMake(1.0, 0.5), true)) {
                            fprintf(stderr, "FAIL: real NSScreen bezelPath bottom corner masks invalid\n");
                            return 1;
                        }
                        testedReal = YES;
                    }
                    if (rBL) CGPathRelease(rBL);
                    if (rBR) CGPathRelease(rBR);
                    CGPathRelease(realBezel);
                }
            }
        }

        printf("ScreenCornerOverlay fixture passed (box=%.0fx%.0f realBezel=%d)\n",
               blBox.width, blBox.height, testedReal);
        return 0;
    }
}
