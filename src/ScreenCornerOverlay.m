#import "LarpNotch.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>
#import <notify.h>
#import <stdatomic.h>

@interface NIScreenCornerWindow : NSWindow
@end

@implementation NIScreenCornerWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

typedef CGError (*SLSDisplayGetCornerRadiiFn)(CGDirectDisplayID display,
                                              double *outBottomRight,
                                              double *outBottomLeft,
                                              double *outTopRight,
                                              double *outTopLeft);

static os_log_t screenCornerLog;
static BOOL screenCornersEnabled;
static CGFloat screenCornerRadiusOverride;
static atomic_bool overlayInstalled;
static NSMutableArray<NSWindow *> *cornerWindows;

static BOOL queryDisplayTopCornerRadii(CGDirectDisplayID displayID,
                                       CGFloat *outTopLeft,
                                       CGFloat *outTopRight) {
    static SLSDisplayGetCornerRadiiFn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        fn = (SLSDisplayGetCornerRadiiFn)dlsym(RTLD_DEFAULT, "SLSDisplayGetCornerRadii");
        if (!fn) {
            void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
            if (sl)
                fn = (SLSDisplayGetCornerRadiiFn)dlsym(sl, "SLSDisplayGetCornerRadii");
        }
    });
    if (!fn) return NO;

    double br = 0.0, bl = 0.0, tr = 0.0, tl = 0.0;
    if (fn(displayID, &br, &bl, &tr, &tl) != kCGErrorSuccess)
        return NO;

    if (outTopLeft) *outTopLeft = (isfinite(tl) && tl > 0.0) ? (CGFloat)tl : 0.0;
    if (outTopRight) *outTopRight = (isfinite(tr) && tr > 0.0) ? (CGFloat)tr : 0.0;
    return (tl > 0.5 || tr > 0.5);
}

static CGPathRef createCGPathFromBezierPath(NSBezierPath *bp) {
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

CGPathRef NICreateFallbackBottomCornerMaskPath(CGFloat radius, BOOL isRight, CGSize *outBoxSize) {
    if (!isfinite(radius) || radius < 1.0) return NULL;
    CGFloat box = ceil(radius) + 1.0;
    if (outBoxSize) *outBoxSize = CGSizeMake(box, box);

    static const CGFloat k = 0.5522847498307936;
    CGFloat kr = k * radius;
    CGMutablePathRef p = CGPathCreateMutable();
    if (!isRight) {
        // Bottom-left corner (AppKit Y-up: (0,0) is screen bottom-left)
        CGPathMoveToPoint(p, NULL, 0.0, 0.0);
        CGPathAddLineToPoint(p, NULL, radius, 0.0);
        CGPathAddCurveToPoint(p, NULL,
                              radius - kr, 0.0,
                              0.0, radius - kr,
                              0.0, radius);
        CGPathCloseSubpath(p);
    } else {
        // Bottom-right corner (AppKit Y-up: (box,0) is screen bottom-right)
        CGPathMoveToPoint(p, NULL, box, 0.0);
        CGPathAddLineToPoint(p, NULL, box, radius);
        CGPathAddCurveToPoint(p, NULL,
                              box, radius - kr,
                              box - radius + kr, 0.0,
                              box - radius, 0.0);
        CGPathCloseSubpath(p);
    }
    return p;
}

CGPathRef NICreateBottomCornerMaskPathWithRadius(CGPathRef bezelPath,
                                                 CGSize screenSize,
                                                 BOOL isRight,
                                                 CGFloat overrideRadius,
                                                 CGFloat referenceTopRadius,
                                                 CGSize *outBoxSize) {
    if (!bezelPath || screenSize.width < 100.0 || screenSize.height < 100.0)
        return NULL;

    const CGFloat W = screenSize.width;
    const CGFloat H = screenSize.height;

    __block CGFloat leftFlatX = W;
    __block CGFloat rightFlatX = 0.0;
    __block CGFloat topFlatY = 0.0;
    __block BOOL foundTopFlatY = NO;
    __block CGFloat cornerW = 0.0;
    __block CGFloat cornerH = 0.0;
    __block CGPoint prevPt = CGPointZero;
    __block BOOL hasPrevPt = NO;

    CGPathApplyWithBlock(bezelPath, ^(const CGPathElement *el) {
        CGPoint endPt = CGPointZero;
        BOOL isCurve = NO;
        switch (el->type) {
            case kCGPathElementMoveToPoint:
            case kCGPathElementAddLineToPoint:
                endPt = el->points[0];
                break;
            case kCGPathElementAddQuadCurveToPoint:
                endPt = el->points[1];
                isCurve = YES;
                break;
            case kCGPathElementAddCurveToPoint:
                endPt = el->points[2];
                isCurve = YES;
                break;
            case kCGPathElementCloseSubpath:
                hasPrevPt = NO;
                return;
        }

        if (endPt.x < 2.0 && endPt.y < H * 0.5 && endPt.x < leftFlatX)
            leftFlatX = endPt.x;
        if (endPt.x > W - 2.0 && endPt.y < H * 0.5 && endPt.x > rightFlatX)
            rightFlatX = endPt.x;
        if (endPt.x >= 20.0 && endPt.x <= W - 20.0 && endPt.y > H - 2.0) {
            if (!foundTopFlatY || endPt.y < topFlatY) {
                topFlatY = endPt.y;
                foundTopFlatY = YES;
            }
        }
        // Handle both clockwise and counter-clockwise curve windings by checking both endpoints.
        if (isCurve) {
            CGPoint cands[2] = { endPt, hasPrevPt ? prevPt : endPt };
            for (int k = 0; k < 2; k++) {
                CGPoint pt = cands[k];
                if (pt.x < W * 0.25 && pt.y > H * 0.5) {
                    if (pt.x > cornerW) cornerW = pt.x;
                    CGFloat d = H - pt.y;
                    if (d > cornerH) cornerH = d;
                }
            }
        }
        prevPt = endPt;
        hasPrevPt = YES;
    });

    if (cornerW < 2.0 || cornerH < 2.0 || cornerW > W * 0.25 || cornerH > H * 0.25)
        return NULL;

    if (leftFlatX > 2.0) leftFlatX = 0.0;
    if (rightFlatX < W - 2.0) rightFlatX = W;
    if (!foundTopFlatY) topFlatY = H;

    CGFloat scale = 1.0;
    if (isfinite(overrideRadius) && overrideRadius > 0.0) {
        CGFloat refR = (isfinite(referenceTopRadius) && referenceTopRadius > 0.5)
            ? referenceTopRadius
            : cornerW;
        if (refR > 0.5) {
            CGFloat maxScaleX = (W * 0.35) / cornerW;
            CGFloat maxScaleY = (H * 0.35) / cornerH;
            CGFloat maxScale = fmin(4.0, fmin(maxScaleX, maxScaleY));
            scale = fmin(fmax(overrideRadius / refR, 0.05), maxScale);
        }
    }

    CGFloat scaledW = cornerW * scale;
    CGFloat scaledH = cornerH * scale;
    CGFloat boxW = ceil(scaledW) + 2.0;
    CGFloat boxH = ceil(scaledH) + 2.0;
    if (outBoxSize) *outBoxSize = CGSizeMake(boxW, boxH);

    // Vertically mirror the display's hardware top bezel path (y' = topFlatY - y), optionally
    // scaling uniformly about the corner apex to match bottomCornerRadius, and combine with the
    // corner bounding box using even-odd fill so the visible interior becomes transparent while
    // the outside corner matches the physical top bezel curve to the sub-pixel.
    CGMutablePathRef mask = CGPathCreateMutable();
    CGPathAddRect(mask, NULL, CGRectMake(0.0, 0.0, boxW, boxH));
    CGFloat apexX = isRight ? rightFlatX : leftFlatX;
    CGFloat tx = (isRight ? boxW : 0.0) - scale * apexX;
    CGFloat ty = scale * topFlatY;
    CGAffineTransform xform = CGAffineTransformMake(scale, 0.0, 0.0, -scale, tx, ty);
    CGPathAddPath(mask, &xform, bezelPath);
    return mask;
}

CGPathRef NICreateBottomCornerMaskPath(CGPathRef bezelPath, CGSize screenSize, BOOL isRight, CGSize *outBoxSize) {
    return NICreateBottomCornerMaskPathWithRadius(bezelPath, screenSize, isRight, 0.0, 0.0, outBoxSize);
}

static NSWindow *createCornerWindow(NSRect frame, CGPathRef maskPath, CGFloat scale) {
    NIScreenCornerWindow *win =
        [[NIScreenCornerWindow alloc] initWithContentRect:frame
                                                styleMask:NSWindowStyleMaskBorderless
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    win.opaque = NO;
    win.backgroundColor = [NSColor clearColor];
    win.hasShadow = NO;
    win.ignoresMouseEvents = YES;
    win.releasedWhenClosed = NO;
    // Place strictly above WindowServer's composited cursor window (kCGCursorWindowLevelKey = 2147483630)
    // so bottom rounded corners clip/overlay the mouse cursor whenever software cursor compositing is active.
    win.level = (NSWindowLevel)CGWindowLevelForKey(kCGMaximumWindowLevelKey);
    win.collectionBehavior =
        NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorStationary |
        NSWindowCollectionBehaviorFullScreenAuxiliary |
        NSWindowCollectionBehaviorIgnoresCycle;

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0.0, 0.0, frame.size.width, frame.size.height)];
    content.wantsLayer = YES;
    win.contentView = content;

    CALayer *root = content.layer;
    root.masksToBounds = YES;
    root.backgroundColor = nil;
    root.contentsScale = scale > 0.0 ? scale : 2.0;

    CGColorRef black = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 1.0);
    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.name = @"LarpNotchScreenBottomCorner";
    shape.frame = CGRectMake(0.0, 0.0, frame.size.width, frame.size.height);
    shape.masksToBounds = YES;
    shape.fillColor = black;
    shape.fillRule = kCAFillRuleEvenOdd;
    shape.contentsScale = scale > 0.0 ? scale : 2.0;
    shape.path = maskPath;
    CGColorRelease(black);

    [root addSublayer:shape];
    [win orderFrontRegardless];
    return win;
}

static void publishCornerWindowIDs(uint32_t blWID, uint32_t brWID) {
    static int cornerToken = -1;
    if (cornerToken < 0) {
        int tok = 0;
        if (notify_register_check("com.local.notchisland.cornerwindows", &tok) == NOTIFY_STATUS_OK) {
            cornerToken = tok;
        }
    }
    if (cornerToken >= 0) {
        uint64_t packed = ((uint64_t)blWID << 32) | (uint64_t)brWID;
        notify_set_state(cornerToken, packed);
        notify_post("com.local.notchisland.cornerwindows");
    }
}

static void teardownCornerWindows(void) {
    if (!cornerWindows) return;
    BOOL hadWindows = cornerWindows.count > 0;
    for (NSWindow *win in cornerWindows) {
        [win orderOut:nil];
        [win close];
    }
    [cornerWindows removeAllObjects];
    if (hadWindows) {
        publishCornerWindowIDs(0, 0);
    }
}

static void rebuildCornerWindows(void) {
    if (!NSApp) return;
    teardownCornerWindows();
    if (!screenCornersEnabled) return;
    if (!cornerWindows) cornerWindows = [NSMutableArray array];

    SEL bezelSel = NSSelectorFromString(@"bezelPath");
    NSUInteger screenCount = 0;

    for (NSScreen *screen in [NSScreen screens]) {
        NSRect sf = screen.frame;
        if (sf.size.width < 100.0 || sf.size.height < 100.0) continue;

        // Built-in display only.
        NSNumber *screenNumber = screen.deviceDescription[@"NSScreenNumber"];
        if (!screenNumber) continue;
        CGDirectDisplayID displayID = (CGDirectDisplayID)[screenNumber unsignedIntValue];
        if (!CGDisplayIsBuiltin(displayID)) continue;

        CGFloat topLeftR = 0.0, topRightR = 0.0;
        queryDisplayTopCornerRadii(displayID, &topLeftR, &topRightR);

        CGPathRef leftMask = NULL;
        CGPathRef rightMask = NULL;
        CGSize leftBox = CGSizeZero;
        CGSize rightBox = CGSizeZero;

        if ([screen respondsToSelector:bezelSel]) {
            id raw = ((id (*)(id, SEL))objc_msgSend)(screen, bezelSel);
            if ([raw isKindOfClass:[NSBezierPath class]]) {
                CGPathRef bezel = createCGPathFromBezierPath((NSBezierPath *)raw);
                if (bezel) {
                    leftMask = NICreateBottomCornerMaskPathWithRadius(
                        bezel, sf.size, NO, screenCornerRadiusOverride, topLeftR, &leftBox);
                    rightMask = NICreateBottomCornerMaskPathWithRadius(
                        bezel, sf.size, YES, screenCornerRadiusOverride, topRightR, &rightBox);
                    CGPathRelease(bezel);
                }
            }
        }

        if (!leftMask || !rightMask) {
            if (leftMask) { CGPathRelease(leftMask); leftMask = NULL; }
            if (rightMask) { CGPathRelease(rightMask); rightMask = NULL; }
            CGFloat fallbackLeft = screenCornerRadiusOverride > 0.0
                ? screenCornerRadiusOverride
                : (topLeftR > 0.5 ? topLeftR : 16.0);
            CGFloat fallbackRight = screenCornerRadiusOverride > 0.0
                ? screenCornerRadiusOverride
                : (topRightR > 0.5 ? topRightR : 16.0);
            leftMask = NICreateFallbackBottomCornerMaskPath(fallbackLeft, NO, &leftBox);
            rightMask = NICreateFallbackBottomCornerMaskPath(fallbackRight, YES, &rightBox);
        }

        if (leftMask && rightMask && leftBox.width > 0.0 && rightBox.width > 0.0) {
            CGFloat scale = screen.backingScaleFactor;
            NSRect blFrame = NSMakeRect(sf.origin.x, sf.origin.y, leftBox.width, leftBox.height);
            NSRect brFrame = NSMakeRect(NSMaxX(sf) - rightBox.width, sf.origin.y, rightBox.width, rightBox.height);
            NSWindow *blWin = createCornerWindow(blFrame, leftMask, scale);
            NSWindow *brWin = createCornerWindow(brFrame, rightMask, scale);
            [cornerWindows addObject:blWin];
            [cornerWindows addObject:brWin];
            if (screenCount == 0 && blWin.windowNumber > 0 && brWin.windowNumber > 0) {
                publishCornerWindowIDs((uint32_t)blWin.windowNumber, (uint32_t)brWin.windowNumber);
            }
            screenCount++;
        }

        if (leftMask) CGPathRelease(leftMask);
        if (rightMask) CGPathRelease(rightMask);
    }

    if (screenCornerLog) {
        os_log(screenCornerLog, "Updated bottom screen rounded corners: active=%d overrideRadius=%.2f pt builtinScreens=%lu windows=%lu",
               screenCornersEnabled, screenCornerRadiusOverride, (unsigned long)screenCount, (unsigned long)cornerWindows.count);
    }
}

void NIUpdateScreenCornerOverlayConfig(NIConfig config, os_log_t log) {
    if (log) screenCornerLog = log;
    BOOL nextEnabled = config.enabled && config.bottomCornersEnabled;
    CGFloat nextRadius = config.bottomCornerRadius;
    if (!atomic_load(&overlayInstalled)) {
        NIInstallScreenCornerOverlay(config, log);
        return;
    }
    if (nextEnabled == screenCornersEnabled && fabs(nextRadius - screenCornerRadiusOverride) < 1e-4) {
        return;
    }
    screenCornersEnabled = nextEnabled;
    screenCornerRadiusOverride = nextRadius;
    if ([NSThread isMainThread]) {
        rebuildCornerWindows();
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            rebuildCornerWindows();
        });
    }
}

void NIInstallScreenCornerOverlay(NIConfig config, os_log_t log) {
    screenCornerLog = log;
    screenCornersEnabled = config.enabled && config.bottomCornersEnabled;
    screenCornerRadiusOverride = config.bottomCornerRadius;
    if (atomic_exchange(&overlayInstalled, true)) {
        NIUpdateScreenCornerOverlayConfig(config, log);
        return;
    }

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSNotificationName name in @[NSApplicationDidFinishLaunchingNotification,
                                      NSApplicationDidChangeScreenParametersNotification]) {
        [nc addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            (void)note;
            rebuildCornerWindows();
        }];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        rebuildCornerWindows();
    });
}
