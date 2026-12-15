#import "LarpNotch.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <string.h>
#import <math.h>

typedef struct {
    CGSize minXMinY; // visual bottom-left
    CGSize maxXMinY; // visual bottom-right
    CGSize maxXMaxY; // visual top-right
    CGSize minXMaxY; // visual top-left
} NICACornerRadii;

typedef struct {
    __unsafe_unretained NSWindow *window;
    CGFloat distFromScreenTop;
    CGFloat leftMargin;
    CGFloat rightMargin;
} NISpotAttachmentMetrics;

typedef void (*SpotSetRadiusIMP)(CALayer *, SEL, CGFloat);
typedef void (*SpotSetCornerRadiiIMP)(CALayer *, SEL, NICACornerRadii);
typedef NICACornerRadii (*SpotGetCornerRadiiIMP)(CALayer *, SEL);
typedef void (*SpotSetMaskedCornersIMP)(CALayer *, SEL, CACornerMask);
typedef void (*SpotSetPositionIMP)(CALayer *, SEL, CGPoint);
typedef void (*SpotSetBoundsIMP)(CALayer *, SEL, CGRect);
typedef void (*SpotSetHiddenIMP)(CALayer *, SEL, BOOL);
typedef void (*SpotSetOpacityIMP)(CALayer *, SEL, float);
typedef void (*SpotSetTransformIMP)(CALayer *, SEL, CATransform3D);
typedef void (*SpotAddSublayerIMP)(CALayer *, SEL, CALayer *);
typedef void (*SpotInsertSublayerAtIndexIMP)(CALayer *, SEL, CALayer *, unsigned int);
typedef void (*SpotSetSublayersIMP)(CALayer *, SEL, NSArray<CALayer *> *);
typedef void (*SpotAddAnimationIMP)(CALayer *, SEL, CAAnimation *, NSString *);
typedef void (*SpotAddPMIMP)(CALayer *, SEL, id);
typedef void (*SpotRemPMIMP)(CALayer *, SEL, id);
typedef void (*SpotPMSetValueIMP)(id, SEL, id);
typedef void (*SpotPMSetValueVelIMP)(id, SEL, id, id);
typedef void (*SpotWinSetFrameIMP)(NSWindow *, SEL, NSRect, BOOL);
typedef void (*SpotWinSetFrameAnimIMP)(NSWindow *, SEL, NSRect, BOOL, BOOL);
typedef void (*SpotWinSetOriginIMP)(NSWindow *, SEL, NSPoint);
typedef void (*SpotWinOrderIMP)(NSWindow *, SEL, NSWindowOrderingMode, NSInteger);

@protocol NISpotPM <NSObject>
- (NSString *)keyPath;
- (BOOL)additive;
- (id)value;
- (void)setValue:(id)value;
- (void)setValue:(id)value velocity:(id)velocity;
@end

@interface NISpotLayerState : NSObject {
@public
    BOOL squared;
    BOOL hadCustomRadii;
    NICACornerRadii origRadii;
    CACornerMask origMaskedCorners;
    id companionRadiiPM;
    CAShapeLayer *earLayer;
    __weak CALayer *earHost;
    CGFloat earWidth;
    CGFloat earHeight;
    CGFloat earCR;
    CGFloat earLeftR;
    CGFloat earRightR;
    CGFloat earDistTop;
    CGPoint earOriginInHost;
    BOOL earFlipped;
}
@end

@implementation NISpotLayerState
@end

@interface NISpotPMBinding : NSObject {
@public
    __weak CALayer *layer;
}
@end

@implementation NISpotPMBinding
@end

@interface NISpotWeakLayerBox : NSObject {
@public
    __weak CALayer *layer;
}
@end

@implementation NISpotWeakLayerBox
@end

static SpotSetRadiusIMP origSetCornerRadius;
static SpotSetCornerRadiiIMP origSetCornerRadii;
static SpotGetCornerRadiiIMP origGetCornerRadii;
static SpotSetMaskedCornersIMP origSetMaskedCorners;
static SpotSetPositionIMP origSetPosition;
static SpotSetBoundsIMP origSetBounds;
static SpotSetHiddenIMP origSetHidden;
static SpotSetOpacityIMP origSetOpacity;
static SpotSetTransformIMP origSetTransform;
static SpotAddSublayerIMP origAddSublayer;
static SpotInsertSublayerAtIndexIMP origInsertSublayerAtIndex;
static SpotSetSublayersIMP origSetSublayers;
static SpotAddAnimationIMP origAddAnimation;
static SpotAddPMIMP origAddPM;
static SpotRemPMIMP origRemPM;
static SpotPMSetValueIMP origPMSetValue;
static SpotPMSetValueVelIMP origPMSetValueVel;
static SpotWinSetFrameIMP origWinSetFrame;
static SpotWinSetFrameAnimIMP origWinSetFrameAnim;
static SpotWinSetOriginIMP origWinSetFrameOrigin;
static SpotWinSetOriginIMP origWinSetFrameTopLeft;
static SpotWinOrderIMP origWinOrderWindow;

static SEL selSetCornerRadii;
static SEL selCornerRadii;
static Class sdfElementClass;
static os_log_t spotLog;
static BOOL spotlightSquareEnabled;
static BOOL spotlightMatchCornerRadius;
static CGFloat spotlightEarRadius;
static NSHashTable<CALayer *> *trackedLayers;
static atomic_bool installed;
static atomic_bool loggedSquare;
static atomic_bool loggedSDFSquare;
static atomic_bool loggedEars;
static const void *const kSpotStateKey = &kSpotStateKey;
static const void *const kSpotPMBindKey = &kSpotPMBindKey;
static const void *const kSpotEarHostSDFKey = &kSpotEarHostSDFKey;
static _Thread_local BOOL inSpotUpdate;

static const CGFloat kSpotTopBleed = 16.0;
static const char *const kCACornerRadiiType = "{CACornerRadii={CGSize=dd}{CGSize=dd}{CGSize=dd}{CGSize=dd}}";

static BOOL isZeroRadii(NICACornerRadii r) {
    return r.minXMinY.width == 0.0 && r.minXMinY.height == 0.0 &&
           r.maxXMinY.width == 0.0 && r.maxXMinY.height == 0.0 &&
           r.maxXMaxY.width == 0.0 && r.maxXMaxY.height == 0.0 &&
           r.minXMaxY.width == 0.0 && r.minXMaxY.height == 0.0;
}

static BOOL radiiEqual(NICACornerRadii a, NICACornerRadii b) {
    return fabs(a.minXMinY.width - b.minXMinY.width) < 0.001 &&
           fabs(a.minXMinY.height - b.minXMinY.height) < 0.001 &&
           fabs(a.maxXMinY.width - b.maxXMinY.width) < 0.001 &&
           fabs(a.maxXMinY.height - b.maxXMinY.height) < 0.001 &&
           fabs(a.maxXMaxY.width - b.maxXMaxY.width) < 0.001 &&
           fabs(a.maxXMaxY.height - b.maxXMaxY.height) < 0.001 &&
           fabs(a.minXMaxY.width - b.minXMaxY.width) < 0.001 &&
           fabs(a.minXMaxY.height - b.minXMaxY.height) < 0.001;
}

static CGFloat bottomRadiusFromRadii(NICACornerRadii r) {
    return fmax(fmax(r.minXMinY.width, r.minXMinY.height),
                fmax(r.maxXMinY.width, r.maxXMinY.height));
}

static NICACornerRadii squaredTopRadiiFromUniform(CGFloat r) {
    if (r < 0.0) r = 0.0;
    return (NICACornerRadii){
        .minXMinY = CGSizeMake(r, r),
        .maxXMinY = CGSizeMake(r, r),
        .maxXMaxY = CGSizeZero,
        .minXMaxY = CGSizeZero,
    };
}

static NICACornerRadii squaredTopRadiiFromRadii(NICACornerRadii r) {
    r.maxXMaxY = CGSizeZero;
    r.minXMaxY = CGSizeZero;
    return r;
}

static NSValue *valueForCornerRadii(NICACornerRadii r) {
    return [NSValue valueWithBytes:&r objCType:kCACornerRadiiType];
}

static BOOL extractCornerRadii(id val, NICACornerRadii *outRadii) {
    if (![val isKindOfClass:[NSValue class]]) return NO;
    NSUInteger size = 0;
    NSGetSizeAndAlignment([(NSValue *)val objCType], &size, NULL);
    if (size != sizeof(NICACornerRadii)) return NO;
    NICACornerRadii r;
    [(NSValue *)val getValue:&r size:sizeof(r)];
    if (outRadii) *outRadii = r;
    return YES;
}

static NSDictionary *spotEarNoActionsDict(void) {
    static NSDictionary *dict;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSNull *n = [NSNull null];
        dict = @{
            @"position": n,
            @"bounds": n,
            @"opacity": n,
            @"hidden": n,
            @"sublayers": n,
            @"path": n,
        };
    });
    return dict;
}

static BOOL isFluidWindow(NSWindow *win) {
    if (!win) return NO;
    const char *clsName = class_getName(object_getClass(win));
    return clsName && strstr(clsName, "FluidWindow") != NULL;
}

static NSWindow *hostingWindowForLayer(CALayer *layer, NSView **outRootView, CALayer **outRootLayer) {
    NSView *topView = nil;
    CALayer *topViewLayer = nil;
    for (CALayer *cur = layer; cur; cur = cur.superlayer) {
        if ([cur.delegate isKindOfClass:[NSView class]]) {
            NSView *v = (NSView *)cur.delegate;
            if (v.window) {
                topView = v;
                topViewLayer = cur;
            }
        }
    }
    if (!topView || !topView.window) return nil;
    if (outRootView) *outRootView = topView;
    if (outRootLayer) *outRootLayer = topViewLayer;
    return topView.window;
}

static NSScreen *screenForWindow(NSWindow *win) {
    if (!win) return nil;
    if (win.screen) return win.screen;
    NSRect wf = win.frame;
    CGFloat midX = NSMidX(wf);
    for (NSScreen *s in [NSScreen screens]) {
        NSRect sf = s.frame;
        if (midX >= NSMinX(sf) && midX <= NSMaxX(sf))
            return s;
    }
    return [NSScreen mainScreen];
}

static BOOL isSDFElementLayer(CALayer *layer) {
    if (!layer) return NO;
    if (sdfElementClass && [layer isKindOfClass:sdfElementClass]) return YES;
    const char *clsName = class_getName(object_getClass(layer));
    return clsName && strcmp(clsName, "CASDFElementLayer") == 0;
}

static BOOL isCandidateSpotlightTopLayer(CALayer *layer) {
    if (!layer) return NO;
    if ([layer.name isEqualToString:@"LarpNotchSpotlightEars"]) return NO;
    if (isSDFElementLayer(layer)) return YES;
    // Also include the main dark backing/shadow/clip CALayers that hug the top bezel of FluidWindow.
    CGRect b = layer.bounds;
    if (b.size.width < 150.0 || b.size.height < 24.0) return NO;
    if (layer.cornerRadius >= 8.0) return YES;
    if (origGetCornerRadii) {
        NICACornerRadii r = origGetCornerRadii(layer, selCornerRadii);
        if (!isZeroRadii(r)) return YES;
    }
    return NO;
}

static BOOL measureLayerTopBezelAttachment(CALayer *layer, NISpotAttachmentMetrics *outMetrics) {
    if (!layer) return NO;
    CGRect b = layer.bounds;
    if (b.size.width < 150.0 || b.size.height < 24.0) return NO;

    NSView *rootView = nil;
    CALayer *rootLayer = nil;
    NSWindow *win = hostingWindowForLayer(layer, &rootView, &rootLayer);
    if (!isFluidWindow(win) || !rootView || !rootLayer) return NO;

    NSScreen *screen = screenForWindow(win);
    if (!screen) return NO;
    CGFloat screenTop = NSMaxY(screen.frame);

    CGRect rectInRoot = [layer convertRect:b toLayer:rootLayer];
    if (!isfinite(rectInRoot.origin.x) || !isfinite(rectInRoot.origin.y) ||
        !isfinite(rectInRoot.size.width) || !isfinite(rectInRoot.size.height))
        return NO;

    NSRect rectInView = rectInRoot;
    if (rootLayer.isGeometryFlipped != rootView.isFlipped) {
        CGFloat rootH = rootLayer.bounds.size.height;
        rectInView.origin.y = rootH - NSMaxY(rectInRoot);
    }

    NSRect rectInWin = [rootView convertRect:rectInView toView:nil];
    NSRect rectOnScreen = [win convertRectToScreen:rectInWin];
    CGFloat layerTopOnScreen = NSMaxY(rectOnScreen);
    CGFloat distFromScreenTop = screenTop - layerTopOnScreen;

    if (outMetrics) {
        outMetrics->window = win;
        outMetrics->distFromScreenTop = distFromScreenTop;
        outMetrics->leftMargin = fmax(0.0, CGRectGetMinX(rectInRoot));
        outMetrics->rightMargin = fmax(0.0, rootLayer.bounds.size.width - CGRectGetMaxX(rectInRoot));
    }

    // Main CASDFElementLayer sits at dist ~ 0 pt; companion shadow/backing bleeds ~9 pt above screenTop.
    // Floating secondary chips sit ~39+ pt below screenTop; detached/dragged Spotlight sits > 12 pt below.
    return distFromScreenTop >= -16.0 && distFromScreenTop <= 8.0;
}

static BOOL isLayerAttachedToTopBezel(CALayer *layer, NSWindow **outWindow) {
    NISpotAttachmentMetrics m = {0};
    BOOL attached = measureLayerTopBezelAttachment(layer, &m);
    if (outWindow) *outWindow = m.window;
    return attached;
}

static BOOL isSpotlightLayerFlipped(CALayer *layer) {
    if (!layer) return NO;
    if (layer.contentsAreFlipped) return YES;
    for (CALayer *cur = layer; cur; cur = cur.superlayer) {
        if (cur.isGeometryFlipped) return YES;
        if ([cur.delegate isKindOfClass:[NSView class]] && ((NSView *)cur.delegate).isFlipped)
            return YES;
    }
    return NO;
}

static CACornerMask bottomCornersMaskForLayer(CALayer *layer) {
    BOOL flipped = isSpotlightLayerFlipped(layer);
    return flipped
        ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
        : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
}

static NISpotLayerState *stateForLayer(CALayer *layer, BOOL create) {
    if (!layer) return nil;
    NISpotLayerState *st = objc_getAssociatedObject(layer, kSpotStateKey);
    if (!st && create) {
        st = [NISpotLayerState new];
        st->origMaskedCorners = layer.maskedCorners;
        st->earWidth = -1.0;
        st->earHeight = -1.0;
        st->earCR = -1.0;
        st->earLeftR = -1.0;
        st->earRightR = -1.0;
        st->earDistTop = -9999.0;
        if (origGetCornerRadii) {
            NICACornerRadii cur = origGetCornerRadii(layer, selCornerRadii);
            st->hadCustomRadii = !isZeroRadii(cur);
            st->origRadii = cur;
        }
        objc_setAssociatedObject(layer, kSpotStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

static CGFloat desiredSpotlightEarRadius(CGFloat cr) {
    if (!spotlightSquareEnabled) return 0.0;
    if (spotlightMatchCornerRadius)
        return (cr > 0.0) ? cr : 0.0;
    return (spotlightEarRadius > 0.0) ? spotlightEarRadius : 0.0;
}

static BOOL isAncestorOfLayer(CALayer *ancestor, CALayer *layer) {
    if (!ancestor || !layer) return NO;
    CALayer *cur = layer.superlayer;
    int steps = 0;
    while (cur && steps < 16) {
        if (cur == ancestor) return YES;
        cur = cur.superlayer;
        steps++;
    }
    return NO;
}

static CALayer *earHostForSDFElement(CALayer *sdfLayer, NISpotLayerState *st) {
    if (!sdfLayer) return nil;
    if (st && st->earHost && isAncestorOfLayer(st->earHost, sdfLayer))
        return st->earHost;

    // Walk up past CASDFLayer / CABackdropLayer / SwiftUI.SDFLayer so the ear CAShapeLayer
    // renders as normal RGBA geometry outside the SDF compositor.
    CALayer *highestSDF = nil;
    CALayer *cur = sdfLayer.superlayer;
    int steps = 0;
    while (cur && steps < 12) {
        const char *cls = class_getName(object_getClass(cur));
        if (cls && (strstr(cls, "SDFLayer") != NULL || strstr(cls, "BackdropLayer") != NULL))
            highestSDF = cur;
        cur = cur.superlayer;
        steps++;
    }

    CALayer *host = highestSDF ? highestSDF.superlayer : sdfLayer.superlayer;
    if (!host) return nil;

    // Step up from SwiftUI.SDFLayer's wrapper CALayer to the bar container layer (which also
    // holds Spotlight's black top-merge overlays) when it shares the same unclipped bounds
    // and zero-offset origin, keeping ears on top of the dark bar and behind foreground text.
    CALayer *parent = host.superlayer;
    if (parent && !parent.masksToBounds &&
        fabs(parent.bounds.size.width - sdfLayer.bounds.size.width) <= 2.0 &&
        fabs(parent.bounds.size.height - sdfLayer.bounds.size.height) <= 2.0 &&
        fabs(host.position.x) <= 0.5 && fabs(host.position.y) <= 0.5) {
        host = parent;
    }
    return host;
}

static BOOL applySpotPMValueToGeometry(NSString *kp, id val, BOOL additive,
                                       CGRect *bounds, CGFloat *cr, float *opacity) {
    if (!kp || !val) return NO;
    if ([kp isEqualToString:@"bounds"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGRect)) == 0 || strcmp(t, @encode(NSRect)) == 0)) {
            CGRect r = CGRectZero;
            [(NSValue *)val getValue:&r size:sizeof(r)];
            if (additive) {
                bounds->origin.x += r.origin.x;
                bounds->origin.y += r.origin.y;
                bounds->size.width += r.size.width;
                bounds->size.height += r.size.height;
            } else {
                *bounds = r;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.size"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGSize)) == 0 || strcmp(t, @encode(NSSize)) == 0)) {
            CGSize s = CGSizeZero;
            [(NSValue *)val getValue:&s size:sizeof(s)];
            if (additive) {
                bounds->size.width += s.width;
                bounds->size.height += s.height;
            } else {
                bounds->size = s;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.size.width"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat w = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) bounds->size.width += w;
        else bounds->size.width = w;
        return YES;
    } else if ([kp isEqualToString:@"bounds.size.height"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat h = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) bounds->size.height += h;
        else bounds->size.height = h;
        return YES;
    } else if (cr && [kp isEqualToString:@"cornerRadius"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat v = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) *cr += v;
        else *cr = v;
        return YES;
    } else if (cr && [kp isEqualToString:@"cornerRadii"]) {
        NICACornerRadii r;
        if (extractCornerRadii(val, &r) && !isZeroRadii(r)) {
            CGFloat b = bottomRadiusFromRadii(r);
            if (additive) *cr += b;
            else *cr = b;
            return YES;
        }
    } else if (opacity && [kp isEqualToString:@"opacity"] && [val isKindOfClass:[NSNumber class]]) {
        float op = [(NSNumber *)val floatValue];
        if (additive) *opacity += op;
        else *opacity = op;
        return YES;
    }
    return NO;
}

static void effectiveSpotlightGeometry(CALayer *layer, NISpotLayerState *st,
                                       id updatedPM, id updatedVal,
                                       CGRect *outBounds, CGFloat *outCR, float *outOpacity) {
    CGRect effBounds = layer ? layer.bounds : CGRectZero;
    float effOpacity = layer ? layer.opacity : 0.0f;
    CGFloat effCR = 0.0;
    if (st && st->hadCustomRadii && !isZeroRadii(st->origRadii))
        effCR = bottomRadiusFromRadii(st->origRadii);
    else if (layer)
        effCR = layer.cornerRadius;

    if (layer) {
        SEL modsSel = NSSelectorFromString(@"presentationModifiers");
        NSArray *mods = nil;
        if ([layer respondsToSelector:modsSel]) {
            NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
            mods = getMods ? getMods(layer, modsSel) : nil;
        }
        for (id modifier in mods) {
            id<NISpotPM> pm = (id<NISpotPM>)modifier;
            if ([pm additive]) continue;
            if (st && modifier == st->companionRadiiPM) continue;
            id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
            applySpotPMValueToGeometry([pm keyPath], val, NO, &effBounds, &effCR, &effOpacity);
        }
        for (id modifier in mods) {
            id<NISpotPM> pm = (id<NISpotPM>)modifier;
            if (![pm additive]) continue;
            if (st && modifier == st->companionRadiiPM) continue;
            id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
            applySpotPMValueToGeometry([pm keyPath], val, YES, &effBounds, &effCR, &effOpacity);
        }
    }

    if (effBounds.size.width < 0.0) effBounds.size.width = 0.0;
    if (effBounds.size.height < 0.0) effBounds.size.height = 0.0;
    if (effCR < 0.0) effCR = 0.0;
    if (effOpacity < 0.0f) effOpacity = 0.0f;
    if (effOpacity > 1.0f) effOpacity = 1.0f;

    if (outBounds) *outBounds = effBounds;
    if (outCR) *outCR = effCR;
    if (outOpacity) *outOpacity = effOpacity;
}

static CGFloat hardwareNotchEarScaleForSpotlight(NSWindow *win, CGFloat w, CGFloat visibleH) {
    NSScreen *screen = screenForWindow(win);
    if (!screen) return 1.0;
    CGFloat notchH = screen.safeAreaInsets.top;
    if (notchH <= 0.5) return 1.0;
    NSRect auxL = screen.auxiliaryTopLeftArea;
    NSRect auxR = screen.auxiliaryTopRightArea;
    if (auxL.size.width <= 0.0 || auxR.size.width <= 0.0) return 1.0;

    CGFloat notchW = NSMinX(auxR) - NSMaxX(auxL);
    if (notchW <= 1.0) return 1.0;

    CGFloat excessW = fmax(0.0, w - (notchW + 2.5));
    CGFloat excessH = fmax(0.0, visibleH - (notchH + 2.5));
    if (excessW <= 0.0 && excessH <= 0.0)
        return 0.0;
    return fmin(1.0, fmax(excessW / 16.0, excessH / 10.0));
}

static void computeSpotlightEarRadii(NSWindow *win, CGFloat w, CGFloat h, CGFloat cr,
                                     CGFloat distFromScreenTop,
                                     CGFloat leftMargin, CGFloat rightMargin,
                                     BOOL flipped,
                                     CGFloat *outLeftR, CGFloat *outRightR) {
    CGFloat yScreenTop = flipped ? -distFromScreenTop : (h + distFromScreenTop);
    CGFloat visibleH = flipped ? fmax(0.0, h - fmax(0.0, yScreenTop))
                               : fmax(0.0, fmin(h, yScreenTop));
    CGFloat desired = desiredSpotlightEarRadius(cr) * hardwareNotchEarScaleForSpotlight(win, w, visibleH);
    if (desired <= 0.0 || w <= 0.0 || h <= 0.0) {
        if (outLeftR) *outLeftR = 0.0;
        if (outRightR) *outRightR = 0.0;
        return;
    }
    CGFloat maxSafeDepth = (cr > 0.0 && visibleH > cr) ? (visibleH - cr) : (visibleH * 0.5);
    if (maxSafeDepth < 0.0) maxSafeDepth = 0.0;
    CGFloat maxGeom = fmin(maxSafeDepth, w * 0.5);

    CGFloat maxLeft = fmin(maxGeom, fmax(0.0, leftMargin - 0.5));
    CGFloat maxRight = fmin(maxGeom, fmax(0.0, rightMargin - 0.5));

    if (outLeftR) *outLeftR = fmin(desired, maxLeft);
    if (outRightR) *outRightR = fmin(desired, maxRight);
}

static CGPathRef createSpotlightEarsPath(CGFloat w, CGFloat h, CGFloat leftR, CGFloat rightR,
                                         CGFloat distFromScreenTop, BOOL flipped) {
    if (w <= 0.0 || h <= 0.0) return NULL;

    CGFloat rL = fmax(0.0, leftR);
    CGFloat rR = fmax(0.0, rightR);
    // Tiny inward overlap along the solid-black upper vertical edge prevents any 0.5 px
    // antialiasing seam while tapering cleanly back to x=0 / x=w before bottom corner tangency.
    CGFloat ovL = (rL > 0.0) ? fmin(0.75, w * 0.1) : 0.0;
    CGFloat ovR = (rR > 0.0) ? fmin(0.75, w * 0.1) : 0.0;

    static const CGFloat k = 0.5522847498307936;
    CGFloat krL = k * rL;
    CGFloat krR = k * rR;

    CGMutablePathRef p = CGPathCreateMutable();
    if (flipped) {
        CGFloat yScreenTop = -distFromScreenTop;
        CGFloat yTop = yScreenTop - kSpotTopBleed;
        CGFloat yEarBottomL = yScreenTop + rL;
        CGFloat yEarBottomR = yScreenTop + rR;

        // Left concave bezel ear: (-rL, yScreenTop) -> (0, yEarBottomL)
        CGPathMoveToPoint(p, NULL, -rL, yTop);
        CGPathAddLineToPoint(p, NULL, ovL, yTop);
        CGPathAddLineToPoint(p, NULL, ovL, yScreenTop + rL * 0.5);
        CGPathAddLineToPoint(p, NULL, 0.0, yEarBottomL);
        CGPathAddCurveToPoint(p, NULL,
                              0.0, yEarBottomL - krL,
                              -rL + krL, yScreenTop,
                              -rL, yScreenTop);
        CGPathCloseSubpath(p);

        // Right concave bezel ear: (w + rR, yScreenTop) -> (w, yEarBottomR)
        CGPathMoveToPoint(p, NULL, w - ovR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yScreenTop);
        CGPathAddCurveToPoint(p, NULL,
                              w + rR - krR, yScreenTop,
                              w, yEarBottomR - krR,
                              w, yEarBottomR);
        CGPathAddLineToPoint(p, NULL, w - ovR, yScreenTop + rR * 0.5);
        CGPathAddLineToPoint(p, NULL, w - ovR, yTop);
        CGPathCloseSubpath(p);
    } else {
        CGFloat yScreenTop = h + distFromScreenTop;
        CGFloat yTop = yScreenTop + kSpotTopBleed;
        CGFloat yEarBottomL = yScreenTop - rL;
        CGFloat yEarBottomR = yScreenTop - rR;

        // Left concave bezel ear
        CGPathMoveToPoint(p, NULL, -rL, yTop);
        CGPathAddLineToPoint(p, NULL, ovL, yTop);
        CGPathAddLineToPoint(p, NULL, ovL, yScreenTop - rL * 0.5);
        CGPathAddLineToPoint(p, NULL, 0.0, yEarBottomL);
        CGPathAddCurveToPoint(p, NULL,
                              0.0, yEarBottomL + krL,
                              -rL + krL, yScreenTop,
                              -rL, yScreenTop);
        CGPathCloseSubpath(p);

        // Right concave bezel ear
        CGPathMoveToPoint(p, NULL, w - ovR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yScreenTop);
        CGPathAddCurveToPoint(p, NULL,
                              w + rR - krR, yScreenTop,
                              w, yEarBottomR + krR,
                              w, yEarBottomR);
        CGPathAddLineToPoint(p, NULL, w - ovR, yScreenTop - rR * 0.5);
        CGPathAddLineToPoint(p, NULL, w - ovR, yTop);
        CGPathCloseSubpath(p);
    }
    return p;
}

static void hideSpotlightEars(NISpotLayerState *st) {
    if (!st || !st->earLayer) return;
    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;
    [st->earLayer removeAllAnimations];
    if (origSetHidden)
        origSetHidden(st->earLayer, @selector(setHidden:), YES);
    else
        st->earLayer.hidden = YES;
    inSpotUpdate = prev;
}

static void syncSpotlightEarsForLayer(CALayer *sdfLayer, NISpotLayerState *st,
                                      const NISpotAttachmentMetrics *metrics,
                                      id updatedPM, id updatedVal) {
    if (!sdfLayer || !st || !isSDFElementLayer(sdfLayer)) return;

    CGRect effBounds = CGRectZero;
    CGFloat effCR = 0.0;
    float effOpacity = 0.0f;
    effectiveSpotlightGeometry(sdfLayer, st, updatedPM, updatedVal, &effBounds, &effCR, &effOpacity);

    BOOL flipped = isSpotlightLayerFlipped(sdfLayer);
    CGFloat leftR = 0.0, rightR = 0.0;
    computeSpotlightEarRadii(metrics->window, effBounds.size.width, effBounds.size.height, effCR,
                             metrics->distFromScreenTop, metrics->leftMargin, metrics->rightMargin,
                             flipped, &leftR, &rightR);

    BOOL shouldShow = spotlightSquareEnabled && !sdfLayer.hidden && effOpacity > 0.001f &&
                      effBounds.size.width >= 1.0 && effBounds.size.height >= 1.0 &&
                      (leftR > 0.01 || rightR > 0.01);
    if (!shouldShow) {
        hideSpotlightEars(st);
        return;
    }

    CALayer *host = earHostForSDFElement(sdfLayer, st);
    if (!host) {
        hideSpotlightEars(st);
        return;
    }

    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;

    BOOL newlyCreated = NO;
    if (!st->earLayer) {
        CGColorRef black = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 1.0);
        st->earLayer = [CAShapeLayer layer];
        st->earLayer.name = @"LarpNotchSpotlightEars";
        st->earLayer.anchorPoint = CGPointZero;
        st->earLayer.masksToBounds = NO;
        st->earLayer.fillColor = black;
        st->earLayer.actions = spotEarNoActionsDict();
        CGColorRelease(black);
        newlyCreated = YES;
    }

    st->earHost = host;
    NISpotWeakLayerBox *box = [NISpotWeakLayerBox new];
    box->layer = sdfLayer;
    objc_setAssociatedObject(host, kSpotEarHostSDFKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (st->earLayer.superlayer != host) {
        if (origAddSublayer)
            origAddSublayer(host, @selector(addSublayer:), st->earLayer);
        else
            [host addSublayer:st->earLayer];
    }

    CGPoint originInHost = [sdfLayer convertPoint:CGPointZero toLayer:host];
    if (!isfinite(originInHost.x) || !isfinite(originInHost.y))
        originInHost = CGPointZero;

    BOOL geomChanged = (st->earFlipped != flipped ||
                        fabs(st->earWidth - effBounds.size.width) > 0.001 ||
                        fabs(st->earHeight - effBounds.size.height) > 0.001 ||
                        fabs(st->earCR - effCR) > 0.001 ||
                        fabs(st->earLeftR - leftR) > 0.001 ||
                        fabs(st->earRightR - rightR) > 0.001 ||
                        fabs(st->earDistTop - metrics->distFromScreenTop) > 0.001 ||
                        fabs(st->earOriginInHost.x - originInHost.x) > 0.001 ||
                        fabs(st->earOriginInHost.y - originInHost.y) > 0.001 ||
                        !st->earLayer.path);

    if (geomChanged) {
        st->earFlipped = flipped;
        st->earWidth = effBounds.size.width;
        st->earHeight = effBounds.size.height;
        st->earCR = effCR;
        st->earLeftR = leftR;
        st->earRightR = rightR;
        st->earDistTop = metrics->distFromScreenTop;
        st->earOriginInHost = originInHost;

        CGRect earBounds = CGRectMake(0.0, 0.0, effBounds.size.width, effBounds.size.height);
        if (origSetBounds)
            origSetBounds(st->earLayer, @selector(setBounds:), earBounds);
        else
            st->earLayer.bounds = earBounds;

        if (origSetPosition)
            origSetPosition(st->earLayer, @selector(setPosition:), originInHost);
        else
            st->earLayer.position = originInHost;

        CGPathRef path = createSpotlightEarsPath(effBounds.size.width, effBounds.size.height,
                                                 leftR, rightR, metrics->distFromScreenTop, flipped);
        st->earLayer.path = path;
        if (path) CGPathRelease(path);
    }

    if (fabsf(st->earLayer.opacity - effOpacity) > 0.001f) {
        if (origSetOpacity)
            origSetOpacity(st->earLayer, @selector(setOpacity:), effOpacity);
        else
            st->earLayer.opacity = effOpacity;
    }

    if (origSetHidden)
        origSetHidden(st->earLayer, @selector(setHidden:), NO);
    else
        st->earLayer.hidden = NO;

    inSpotUpdate = prev;

    if (newlyCreated && !atomic_load(&loggedEars) && !atomic_exchange(&loggedEars, true)) {
        os_log(spotLog,
               "Attached concave bezel ears on Spotlight %{public}s (host=%{public}s bounds=%.1fx%.1f cr=%.1f earR=(%.1f,%.1f) margin=(%.1f,%.1f))",
               class_getName(object_getClass(sdfLayer)),
               class_getName(object_getClass(host)),
               effBounds.size.width, effBounds.size.height, effCR, leftR, rightR,
               metrics->leftMargin, metrics->rightMargin);
    }
}

static void syncCompanionRadiiPM(CALayer *layer, NISpotLayerState *st, CGFloat radius, BOOL active) {
    if (!layer || !st) return;
    if (!active) {
        if (st->companionRadiiPM && origRemPM) {
            origRemPM(layer, NSSelectorFromString(@"removePresentationModifier:"), st->companionRadiiPM);
            st->companionRadiiPM = nil;
        }
        return;
    }
    if (!origAddPM || !origPMSetValue) return;
    Class pmCls = NSClassFromString(@"CAPresentationModifier");
    if (!pmCls) return;
    NICACornerRadii sq = squaredTopRadiiFromUniform(radius);
    NSValue *val = valueForCornerRadii(sq);
    if (!st->companionRadiiPM) {
        SEL initSel = NSSelectorFromString(@"initWithKeyPath:initialValue:additive:");
        if ([pmCls instancesRespondToSelector:initSel]) {
            id (*initFn)(id, SEL, NSString *, id, BOOL) =
                (id (*)(id, SEL, NSString *, id, BOOL))[pmCls instanceMethodForSelector:initSel];
            id pm = initFn([pmCls alloc], initSel, @"cornerRadii", val, NO);
            if (pm) {
                st->companionRadiiPM = pm;
                origAddPM(layer, NSSelectorFromString(@"addPresentationModifier:"), pm);
            }
        }
    } else {
        origPMSetValue(st->companionRadiiPM, @selector(setValue:), val);
    }
}

static void restoreLayerTopCorners(CALayer *layer) {
    if (!layer) return;
    NISpotLayerState *st = stateForLayer(layer, NO);
    if (!st) return;

    hideSpotlightEars(st);
    if (!st->squared) return;

    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;
    st->squared = NO;
    syncCompanionRadiiPM(layer, st, 0.0, NO);
    [layer removeAnimationForKey:@"LarpNotchCornerRadiiSync"];

    if (origSetCornerRadii) {
        if (st->hadCustomRadii) {
            origSetCornerRadii(layer, selSetCornerRadii, st->origRadii);
        } else {
            // Clear cornerRadii so QuartzCore falls back to scalar cornerRadius.
            [layer setValue:nil forKey:@"cornerRadii"];
        }
    }
    if (origSetMaskedCorners) {
        CACornerMask allCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                  kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        CACornerMask restoreMask = st->origMaskedCorners ? st->origMaskedCorners : allCorners;
        if (layer.maskedCorners != restoreMask)
            origSetMaskedCorners(layer, @selector(setMaskedCorners:), restoreMask);
    }
    inSpotUpdate = prev;
}

static void applySquaredTopCornersIfAttached(CALayer *layer) {
    if (!layer || inSpotUpdate) return;
    if (!spotlightSquareEnabled) {
        restoreLayerTopCorners(layer);
        return;
    }
    if (!isCandidateSpotlightTopLayer(layer)) {
        if (stateForLayer(layer, NO))
            restoreLayerTopCorners(layer);
        return;
    }

    NISpotAttachmentMetrics metrics = {0};
    if (!measureLayerTopBezelAttachment(layer, &metrics)) {
        restoreLayerTopCorners(layer);
        return;
    }

    NISpotLayerState *st = stateForLayer(layer, YES);
    if (trackedLayers) [trackedLayers addObject:layer];

    CGFloat cr = layer.cornerRadius;
    NICACornerRadii targetRadii;
    if (st->hadCustomRadii && !isZeroRadii(st->origRadii)) {
        targetRadii = squaredTopRadiiFromRadii(st->origRadii);
    } else if (cr > 0.0) {
        targetRadii = squaredTopRadiiFromUniform(cr);
    } else {
        // No radius to square right now.
        if (st->squared) restoreLayerTopCorners(layer);
        else hideSpotlightEars(st);
        return;
    }

    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;
    st->squared = YES;

    if (origSetCornerRadii && origGetCornerRadii) {
        NICACornerRadii cur = origGetCornerRadii(layer, selCornerRadii);
        if (!radiiEqual(cur, targetRadii))
            origSetCornerRadii(layer, selSetCornerRadii, targetRadii);
    }
    if (origSetMaskedCorners) {
        CACornerMask bottomMask = bottomCornersMaskForLayer(layer);
        if (layer.maskedCorners != bottomMask)
            origSetMaskedCorners(layer, @selector(setMaskedCorners:), bottomMask);
    }
    inSpotUpdate = prev;

    if (isSDFElementLayer(layer)) {
        syncSpotlightEarsForLayer(layer, st, &metrics, nil, nil);
        if (!atomic_load(&loggedSDFSquare) && !atomic_exchange(&loggedSDFSquare, true)) {
            os_log(spotLog,
                   "Squared top corners on CASDFElementLayer in %{public}s (bounds=%.1fx%.1f cr=%.1f)",
                   metrics.window ? class_getName(object_getClass(metrics.window)) : "(null)",
                   layer.bounds.size.width, layer.bounds.size.height, cr);
        }
    } else if (!atomic_load(&loggedSquare) && !atomic_exchange(&loggedSquare, true)) {
        os_log(spotLog,
               "Squared top corners on %{public}s in %{public}s (bounds=%.1fx%.1f cr=%.1f)",
               class_getName(object_getClass(layer)),
               metrics.window ? class_getName(object_getClass(metrics.window)) : "(null)",
               layer.bounds.size.width, layer.bounds.size.height, cr);
    }
}

static void walkAndSyncLayerTree(CALayer *layer, NSMutableSet<CALayer *> *visited) {
    if (!layer || [visited containsObject:layer]) return;
    [visited addObject:layer];
    if (isCandidateSpotlightTopLayer(layer) || stateForLayer(layer, NO) != nil)
        applySquaredTopCornersIfAttached(layer);
    NSArray<CALayer *> *subs = [layer.sublayers copy];
    for (CALayer *sub in subs)
        walkAndSyncLayerTree(sub, visited);
}

static void niSpotSetCornerRadius(CALayer *self, SEL cmd, CGFloat radius) {
    origSetCornerRadius(self, cmd, radius);
    if (!inSpotUpdate)
        applySquaredTopCornersIfAttached(self);
}

static void niSpotSetCornerRadii(CALayer *self, SEL cmd, NICACornerRadii radii) {
    if (!inSpotUpdate) {
        NISpotLayerState *st = stateForLayer(self, NO);
        BOOL nonZero = !isZeroRadii(radii);
        if (st) {
            st->hadCustomRadii = nonZero;
            st->origRadii = radii;
        }
        if (spotlightSquareEnabled && nonZero && isCandidateSpotlightTopLayer(self)) {
            NISpotAttachmentMetrics metrics = {0};
            if (measureLayerTopBezelAttachment(self, &metrics)) {
                st = stateForLayer(self, YES);
                st->hadCustomRadii = YES;
                st->origRadii = radii;
                st->squared = YES;
                if (trackedLayers) [trackedLayers addObject:self];
                origSetCornerRadii(self, cmd, squaredTopRadiiFromRadii(radii));
                if (origSetMaskedCorners) {
                    CACornerMask bottomMask = bottomCornersMaskForLayer(self);
                    if (self.maskedCorners != bottomMask) {
                        BOOL prev = inSpotUpdate;
                        inSpotUpdate = YES;
                        origSetMaskedCorners(self, @selector(setMaskedCorners:), bottomMask);
                        inSpotUpdate = prev;
                    }
                }
                if (isSDFElementLayer(self))
                    syncSpotlightEarsForLayer(self, st, &metrics, nil, nil);
                return;
            }
        }
    }
    origSetCornerRadii(self, cmd, radii);
}

static void niSpotSetMaskedCorners(CALayer *self, SEL cmd, CACornerMask corners) {
    if (!inSpotUpdate) {
        NISpotLayerState *st = stateForLayer(self, NO);
        if (st) st->origMaskedCorners = corners;
        if (spotlightSquareEnabled && isCandidateSpotlightTopLayer(self) &&
            isLayerAttachedToTopBezel(self, NULL)) {
            st = stateForLayer(self, YES);
            st->origMaskedCorners = corners;
            origSetMaskedCorners(self, cmd, bottomCornersMaskForLayer(self));
            return;
        }
    }
    origSetMaskedCorners(self, cmd, corners);
}

static void niSpotSetBounds(CALayer *self, SEL cmd, CGRect bounds) {
    origSetBounds(self, cmd, bounds);
    if (!inSpotUpdate)
        applySquaredTopCornersIfAttached(self);
}

static void niSpotSetPosition(CALayer *self, SEL cmd, CGPoint pos) {
    origSetPosition(self, cmd, pos);
    if (!inSpotUpdate)
        applySquaredTopCornersIfAttached(self);
}

static void niSpotSetHidden(CALayer *self, SEL cmd, BOOL hidden) {
    origSetHidden(self, cmd, hidden);
    if (!inSpotUpdate && isSDFElementLayer(self) && stateForLayer(self, NO) != nil)
        applySquaredTopCornersIfAttached(self);
}

static void niSpotSetOpacity(CALayer *self, SEL cmd, float opacity) {
    origSetOpacity(self, cmd, opacity);
    if (!inSpotUpdate && isSDFElementLayer(self) && stateForLayer(self, NO) != nil)
        applySquaredTopCornersIfAttached(self);
}

static void niSpotSetTransform(CALayer *self, SEL cmd, CATransform3D transform) {
    origSetTransform(self, cmd, transform);
    if (!inSpotUpdate) {
        if (isCandidateSpotlightTopLayer(self)) {
            applySquaredTopCornersIfAttached(self);
        } else if (self.sublayers.count > 0) {
            NSWindow *win = hostingWindowForLayer(self, NULL, NULL);
            if (isFluidWindow(win)) {
                NSMutableSet<CALayer *> *visited = [NSMutableSet set];
                walkAndSyncLayerTree(self, visited);
            }
        }
    }
}

static void niSpotAddSublayer(CALayer *self, SEL cmd, CALayer *sublayer) {
    origAddSublayer(self, cmd, sublayer);
    if (!inSpotUpdate && sublayer) {
        NSMutableSet<CALayer *> *visited = [NSMutableSet set];
        walkAndSyncLayerTree(sublayer, visited);
    }
}

static void niSpotInsertSublayerAtIndex(CALayer *self, SEL cmd, CALayer *sublayer, unsigned int idx) {
    origInsertSublayerAtIndex(self, cmd, sublayer, idx);
    if (!inSpotUpdate && sublayer) {
        NSMutableSet<CALayer *> *visited = [NSMutableSet set];
        walkAndSyncLayerTree(sublayer, visited);
    }
}

static void niSpotSetSublayers(CALayer *self, SEL cmd, NSArray<CALayer *> *sublayers) {
    origSetSublayers(self, cmd, sublayers);
    if (!inSpotUpdate) {
        if (sublayers.count > 0) {
            NSMutableSet<CALayer *> *visited = [NSMutableSet set];
            for (CALayer *sub in [sublayers copy])
                walkAndSyncLayerTree(sub, visited);
        }
        // Re-attach Spotlight ear overlay if SwiftUI replaced the host layer's sublayers array.
        NISpotWeakLayerBox *box = objc_getAssociatedObject(self, kSpotEarHostSDFKey);
        if (box && box->layer)
            applySquaredTopCornersIfAttached(box->layer);
    }
}

static CAAnimation *buildMirroredCornerRadiiAnimation(CAAnimation *anim, CGFloat fallbackRadius) {
    if ([anim isKindOfClass:[CABasicAnimation class]]) {
        CABasicAnimation *src = (CABasicAnimation *)anim;
        if (![src.keyPath isEqualToString:@"cornerRadius"] || src.isAdditive) return nil;
        CABasicAnimation *dst = [src copy];
        dst.keyPath = @"cornerRadii";
        dst.byValue = nil;
        if ([src.fromValue isKindOfClass:[NSNumber class]]) {
            dst.fromValue = valueForCornerRadii(squaredTopRadiiFromUniform([src.fromValue doubleValue]));
        }
        if ([src.toValue isKindOfClass:[NSNumber class]]) {
            dst.toValue = valueForCornerRadii(squaredTopRadiiFromUniform([src.toValue doubleValue]));
        } else if (dst.fromValue) {
            dst.toValue = valueForCornerRadii(squaredTopRadiiFromUniform(fallbackRadius));
        }
        return (dst.fromValue || dst.toValue) ? dst : nil;
    }
    if ([anim isKindOfClass:[CAKeyframeAnimation class]]) {
        CAKeyframeAnimation *src = (CAKeyframeAnimation *)anim;
        if (![src.keyPath isEqualToString:@"cornerRadius"] || src.isAdditive || src.values.count == 0)
            return nil;
        NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:src.values.count];
        for (id v in src.values) {
            if (![v isKindOfClass:[NSNumber class]]) return nil;
            [mapped addObject:valueForCornerRadii(squaredTopRadiiFromUniform([v doubleValue]))];
        }
        CAKeyframeAnimation *dst = [src copy];
        dst.keyPath = @"cornerRadii";
        dst.values = mapped;
        return dst;
    }
    return nil;
}

static CAAnimation *squaredCornerRadiiAnimation(CAAnimation *anim, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if ([anim isKindOfClass:[CABasicAnimation class]]) {
        CABasicAnimation *src = (CABasicAnimation *)anim;
        if (![src.keyPath isEqualToString:@"cornerRadii"] || src.isAdditive) return anim;
        CABasicAnimation *dst = [src copy];
        BOOL changed = NO;
        NICACornerRadii r;
        if (extractCornerRadii(src.fromValue, &r)) {
            dst.fromValue = valueForCornerRadii(squaredTopRadiiFromRadii(r));
            changed = YES;
        }
        if (extractCornerRadii(src.toValue, &r)) {
            dst.toValue = valueForCornerRadii(squaredTopRadiiFromRadii(r));
            changed = YES;
        }
        if (changed) {
            if (outChanged) *outChanged = YES;
            return dst;
        }
    } else if ([anim isKindOfClass:[CAKeyframeAnimation class]]) {
        CAKeyframeAnimation *src = (CAKeyframeAnimation *)anim;
        if (![src.keyPath isEqualToString:@"cornerRadii"] || src.isAdditive || src.values.count == 0)
            return anim;
        NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:src.values.count];
        BOOL changed = NO;
        for (id v in src.values) {
            NICACornerRadii r;
            if (extractCornerRadii(v, &r)) {
                [mapped addObject:valueForCornerRadii(squaredTopRadiiFromRadii(r))];
                changed = YES;
            } else {
                [mapped addObject:v];
            }
        }
        if (changed) {
            CAKeyframeAnimation *dst = [src copy];
            dst.values = mapped;
            if (outChanged) *outChanged = YES;
            return dst;
        }
    }
    return anim;
}

static BOOL isSpotEarMirrorKeyPath(NSString *kp) {
    return kp && ([kp isEqualToString:@"bounds"] ||
                  [kp isEqualToString:@"bounds.size"] ||
                  [kp isEqualToString:@"bounds.size.width"] ||
                  [kp isEqualToString:@"bounds.size.height"] ||
                  [kp isEqualToString:@"cornerRadius"] ||
                  [kp isEqualToString:@"cornerRadii"]);
}

static void mirrorSpotlightEarAnimation(CALayer *sdfLayer, CAAnimation *anim, NSString *key,
                                        const NISpotAttachmentMetrics *metrics) {
    if (!sdfLayer || !anim || !spotlightSquareEnabled || !isSDFElementLayer(sdfLayer)) return;
    NISpotLayerState *st = stateForLayer(sdfLayer, NO);
    if (!st || !st->earLayer || st->earLayer.hidden) return;

    CGRect baseBounds = CGRectZero;
    CGFloat baseCR = 0.0;
    float baseOp = 1.0f;
    effectiveSpotlightGeometry(sdfLayer, st, nil, nil, &baseBounds, &baseCR, &baseOp);

    CGRect fromBounds = baseBounds;
    CGRect toBounds = baseBounds;
    CGFloat fromCR = baseCR;
    CGFloat toCR = baseCR;
    CABasicAnimation *templateAnim = nil;
    BOOL anyMatched = NO;

    if ([anim isKindOfClass:[CABasicAnimation class]]) {
        CABasicAnimation *basic = (CABasicAnimation *)anim;
        if (isSpotEarMirrorKeyPath(basic.keyPath)) {
            BOOL mf = basic.fromValue && applySpotPMValueToGeometry(basic.keyPath, basic.fromValue, basic.isAdditive, &fromBounds, &fromCR, NULL);
            BOOL mt = basic.toValue && applySpotPMValueToGeometry(basic.keyPath, basic.toValue, basic.isAdditive, &toBounds, &toCR, NULL);
            if (mf || mt) {
                anyMatched = YES;
                templateAnim = basic;
            }
        }
    } else if ([anim isKindOfClass:[CAAnimationGroup class]]) {
        for (CAAnimation *child in ((CAAnimationGroup *)anim).animations) {
            if (![child isKindOfClass:[CABasicAnimation class]]) continue;
            CABasicAnimation *basic = (CABasicAnimation *)child;
            if (!isSpotEarMirrorKeyPath(basic.keyPath)) continue;
            BOOL mf = basic.fromValue && applySpotPMValueToGeometry(basic.keyPath, basic.fromValue, basic.isAdditive, &fromBounds, &fromCR, NULL);
            BOOL mt = basic.toValue && applySpotPMValueToGeometry(basic.keyPath, basic.toValue, basic.isAdditive, &toBounds, &toCR, NULL);
            if (mf || mt) {
                anyMatched = YES;
                if (!templateAnim) templateAnim = basic;
            }
        }
    }

    if (!anyMatched || !templateAnim) return;
    if (fromBounds.size.width < 0.0) fromBounds.size.width = 0.0;
    if (fromBounds.size.height < 0.0) fromBounds.size.height = 0.0;
    if (toBounds.size.width < 0.0) toBounds.size.width = 0.0;
    if (toBounds.size.height < 0.0) toBounds.size.height = 0.0;
    if (fromCR < 0.0) fromCR = 0.0;
    if (toCR < 0.0) toCR = 0.0;

    BOOL flipped = isSpotlightLayerFlipped(sdfLayer);
    CGFloat fromLeftR = 0.0, fromRightR = 0.0, toLeftR = 0.0, toRightR = 0.0;
    computeSpotlightEarRadii(metrics->window, fromBounds.size.width, fromBounds.size.height, fromCR,
                             metrics->distFromScreenTop, metrics->leftMargin, metrics->rightMargin,
                             flipped, &fromLeftR, &fromRightR);
    computeSpotlightEarRadii(metrics->window, toBounds.size.width, toBounds.size.height, toCR,
                             metrics->distFromScreenTop, metrics->leftMargin, metrics->rightMargin,
                             flipped, &toLeftR, &toRightR);

    CGPathRef fromPath = createSpotlightEarsPath(fromBounds.size.width, fromBounds.size.height,
                                                 fromLeftR, fromRightR, metrics->distFromScreenTop, flipped);
    CGPathRef toPath = createSpotlightEarsPath(toBounds.size.width, toBounds.size.height,
                                               toLeftR, toRightR, metrics->distFromScreenTop, flipped);
    if (fromPath && toPath) {
        CABasicAnimation *pathAnim = [templateAnim copy];
        pathAnim.keyPath = @"path";
        pathAnim.additive = NO;
        pathAnim.fromValue = (__bridge id)fromPath;
        pathAnim.toValue = (__bridge id)toPath;
        pathAnim.byValue = nil;
        NSString *earKey = key ? [@"LarpNotchEarSync." stringByAppendingString:key] : @"LarpNotchEarSync";
        BOOL prev = inSpotUpdate;
        inSpotUpdate = YES;
        origAddAnimation(st->earLayer, @selector(addAnimation:forKey:), pathAnim, earKey);
        inSpotUpdate = prev;
    }
    if (fromPath) CGPathRelease(fromPath);
    if (toPath) CGPathRelease(toPath);
}

static void niSpotAddAnimation(CALayer *self, SEL cmd, CAAnimation *anim, NSString *key) {
    if (!inSpotUpdate && spotlightSquareEnabled && anim && origSetCornerRadii &&
        isCandidateSpotlightTopLayer(self)) {
        NISpotAttachmentMetrics metrics = {0};
        if (measureLayerTopBezelAttachment(self, &metrics)) {
            applySquaredTopCornersIfAttached(self);
            BOOL changed = NO;
            CAAnimation *adj = squaredCornerRadiiAnimation(anim, &changed);
            if (changed) anim = adj;

            CAAnimation *mirror = buildMirroredCornerRadiiAnimation(anim, self.cornerRadius);
            if (mirror) {
                BOOL prev = inSpotUpdate;
                inSpotUpdate = YES;
                origAddAnimation(self, cmd, mirror, @"LarpNotchCornerRadiiSync");
                inSpotUpdate = prev;
            }
            mirrorSpotlightEarAnimation(self, anim, key, &metrics);
        }
    }
    origAddAnimation(self, cmd, anim, key);
}

static BOOL isSpotEarPMKeyPath(NSString *kp) {
    return kp && ([kp isEqualToString:@"bounds"] ||
                  [kp isEqualToString:@"bounds.size"] ||
                  [kp isEqualToString:@"bounds.size.width"] ||
                  [kp isEqualToString:@"bounds.size.height"] ||
                  [kp isEqualToString:@"cornerRadius"] ||
                  [kp isEqualToString:@"cornerRadii"] ||
                  [kp isEqualToString:@"opacity"]);
}

static id processSpotlightPMValue(CALayer *layer, id modifier, id val, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!spotlightSquareEnabled || !layer || !modifier || !val) return val;
    if (!isCandidateSpotlightTopLayer(layer)) return val;

    NISpotAttachmentMetrics metrics = {0};
    if (!measureLayerTopBezelAttachment(layer, &metrics)) return val;

    id<NISpotPM> pm = (id<NISpotPM>)modifier;
    NSString *kp = [pm keyPath];
    id result = val;

    if (![pm additive]) {
        if ([kp isEqualToString:@"cornerRadii"]) {
            NICACornerRadii r;
            if (extractCornerRadii(val, &r) && !isZeroRadii(r)) {
                if (outChanged) *outChanged = YES;
                result = valueForCornerRadii(squaredTopRadiiFromRadii(r));
            }
        } else if ([kp isEqualToString:@"cornerRadius"] && [val isKindOfClass:[NSNumber class]]) {
            NISpotLayerState *st = stateForLayer(layer, YES);
            st->squared = YES;
            if (trackedLayers) [trackedLayers addObject:layer];
            syncCompanionRadiiPM(layer, st, [(NSNumber *)val doubleValue], YES);
        }
    }

    if (isSDFElementLayer(layer) && isSpotEarPMKeyPath(kp)) {
        NISpotLayerState *st = stateForLayer(layer, YES);
        if (trackedLayers) [trackedLayers addObject:layer];
        syncSpotlightEarsForLayer(layer, st, &metrics, modifier, val);
    }

    return result;
}

static void niSpotAddPM(CALayer *self, SEL cmd, id modifier) {
    if (!inSpotUpdate && modifier && isCandidateSpotlightTopLayer(self)) {
        NISpotPMBinding *b = [NISpotPMBinding new];
        b->layer = self;
        objc_setAssociatedObject(modifier, kSpotPMBindKey, b, OBJC_ASSOCIATION_RETAIN);
        BOOL changed = NO;
        id curVal = [(id<NISpotPM>)modifier value];
        id adj = processSpotlightPMValue(self, modifier, curVal, &changed);
        if (changed && origPMSetValue) {
            BOOL prev = inSpotUpdate;
            inSpotUpdate = YES;
            origPMSetValue(modifier, @selector(setValue:), adj);
            inSpotUpdate = prev;
        }
    }
    origAddPM(self, cmd, modifier);
}

static void niSpotRemPM(CALayer *self, SEL cmd, id modifier) {
    origRemPM(self, cmd, modifier);
    if (modifier) {
        id<NISpotPM> pm = (id<NISpotPM>)modifier;
        NSString *kp = [pm keyPath];
        if ([kp isEqualToString:@"cornerRadius"]) {
            NISpotLayerState *st = stateForLayer(self, NO);
            if (st) syncCompanionRadiiPM(self, st, 0.0, NO);
        }
        objc_setAssociatedObject(modifier, kSpotPMBindKey, nil, OBJC_ASSOCIATION_RETAIN);
        if (!inSpotUpdate && isSDFElementLayer(self) && isSpotEarPMKeyPath(kp))
            applySquaredTopCornersIfAttached(self);
    }
}

static void niSpotPMSetValue(id self, SEL cmd, id val) {
    if (!inSpotUpdate) {
        NISpotPMBinding *b = objc_getAssociatedObject(self, kSpotPMBindKey);
        if (b && b->layer) {
            BOOL changed = NO;
            id adj = processSpotlightPMValue(b->layer, self, val, &changed);
            if (changed) val = adj;
        }
    }
    origPMSetValue(self, cmd, val);
}

static void niSpotPMSetValueVel(id self, SEL cmd, id val, id vel) {
    if (!inSpotUpdate) {
        NISpotPMBinding *b = objc_getAssociatedObject(self, kSpotPMBindKey);
        if (b && b->layer) {
            BOOL changed = NO;
            id adj = processSpotlightPMValue(b->layer, self, val, &changed);
            if (changed) val = adj;
        }
    }
    origPMSetValueVel(self, cmd, val, vel);
}

static void refreshFluidWindow(NSWindow *win) {
    if (!isFluidWindow(win)) return;
    CALayer *root = win.contentView.superview.layer ?: win.contentView.layer;
    if (!root) return;
    NSMutableSet<CALayer *> *visited = [NSMutableSet set];
    walkAndSyncLayerTree(root, visited);
}

static void niSpotWinSetFrame(NSWindow *self, SEL cmd, NSRect frame, BOOL display) {
    origWinSetFrame(self, cmd, frame, display);
    if (!inSpotUpdate && isFluidWindow(self))
        refreshFluidWindow(self);
}

static void niSpotWinSetFrameAnim(NSWindow *self, SEL cmd, NSRect frame, BOOL display, BOOL animate) {
    origWinSetFrameAnim(self, cmd, frame, display, animate);
    if (!inSpotUpdate && isFluidWindow(self))
        refreshFluidWindow(self);
}

static void niSpotWinSetFrameOrigin(NSWindow *self, SEL cmd, NSPoint pt) {
    origWinSetFrameOrigin(self, cmd, pt);
    if (!inSpotUpdate && isFluidWindow(self))
        refreshFluidWindow(self);
}

static void niSpotWinSetFrameTopLeft(NSWindow *self, SEL cmd, NSPoint pt) {
    origWinSetFrameTopLeft(self, cmd, pt);
    if (!inSpotUpdate && isFluidWindow(self))
        refreshFluidWindow(self);
}

static void niSpotWinOrderWindow(NSWindow *self, SEL cmd, NSWindowOrderingMode place, NSInteger otherWin) {
    origWinOrderWindow(self, cmd, place, otherWin);
    if (!inSpotUpdate && place != NSWindowOut && isFluidWindow(self))
        refreshFluidWindow(self);
}

static BOOL checkSig(Method m, const char *expected) {
    return m && strcmp(method_getTypeEncoding(m), expected) == 0;
}

void NIUpdateSpotlightConfig(NIConfig config, os_log_t log) {
    BOOL effective = config.enabled && config.squareTopCorners;
    if (!atomic_load(&installed)) {
        if (!effective) return;
        if (!NIInstallSpotlightHooks(config, log)) return;
    }

    spotlightSquareEnabled = effective;
    spotlightMatchCornerRadius = config.matchCornerRadius;
    spotlightEarRadius = (config.earRadius > 0.0) ? config.earRadius : 0.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    NSMutableSet<CALayer *> *visited = [NSMutableSet set];
    for (NSWindow *win in [[NSApplication sharedApplication] windows]) {
        if (!isFluidWindow(win)) continue;
        CALayer *root = win.contentView.superview.layer ?: win.contentView.layer;
        if (root) walkAndSyncLayerTree(root, visited);
    }
    for (CALayer *layer in [trackedLayers allObjects]) {
        if (![visited containsObject:layer]) {
            [visited addObject:layer];
            applySquaredTopCornersIfAttached(layer);
        }
    }

    [CATransaction commit];
    os_log(log, "Live-reloaded Spotlight hooks: enabled=%d squareTopCorners=%d matchCornerRadius=%d earRadius=%.1f pt (checked %lu layers)",
           config.enabled, spotlightSquareEnabled, spotlightMatchCornerRadius, spotlightEarRadius, (unsigned long)visited.count);
}

BOOL NIInstallSpotlightHooks(NIConfig config, os_log_t log) {
    if (!config.enabled || !config.squareTopCorners) {
        os_log(log, "Spotlight hooks inactive (enabled=%d squareTopCorners=%d)",
               config.enabled, config.squareTopCorners);
        return NO;
    }
    if (atomic_load(&installed)) return NO;

    Class layerCls = [CALayer class];
    selSetCornerRadii = NSSelectorFromString(@"setCornerRadii:");
    selCornerRadii = NSSelectorFromString(@"cornerRadii");
    sdfElementClass = NSClassFromString(@"CASDFElementLayer");

    Method mRadius = class_getInstanceMethod(layerCls, @selector(setCornerRadius:));
    Method mRadiiSet = class_getInstanceMethod(layerCls, selSetCornerRadii);
    Method mRadiiGet = class_getInstanceMethod(layerCls, selCornerRadii);
    Method mMask = class_getInstanceMethod(layerCls, @selector(setMaskedCorners:));
    Method mBounds = class_getInstanceMethod(layerCls, @selector(setBounds:));
    Method mPos = class_getInstanceMethod(layerCls, @selector(setPosition:));
    Method mHidden = class_getInstanceMethod(layerCls, @selector(setHidden:));
    Method mOpacity = class_getInstanceMethod(layerCls, @selector(setOpacity:));
    Method mTransform = class_getInstanceMethod(layerCls, @selector(setTransform:));
    Method mAdd = class_getInstanceMethod(layerCls, @selector(addSublayer:));
    Method mIns = class_getInstanceMethod(layerCls, @selector(insertSublayer:atIndex:));
    Method mSetSubs = class_getInstanceMethod(layerCls, @selector(setSublayers:));
    Method mAnim = class_getInstanceMethod(layerCls, @selector(addAnimation:forKey:));
    Method mWinFrame = class_getInstanceMethod([NSWindow class], @selector(setFrame:display:));
    Method mWinFrameAnim = class_getInstanceMethod([NSWindow class], @selector(setFrame:display:animate:));
    Method mWinOrigin = class_getInstanceMethod([NSWindow class], @selector(setFrameOrigin:));
    Method mWinTopLeft = class_getInstanceMethod([NSWindow class], @selector(setFrameTopLeftPoint:));
    Method mWinOrder = class_getInstanceMethod([NSWindow class], @selector(orderWindow:relativeTo:));

    if (!checkSig(mRadius, "v24@0:8d16") ||
        !checkSig(mMask, "v24@0:8Q16") ||
        !checkSig(mBounds, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16") ||
        !checkSig(mPos, "v32@0:8{CGPoint=dd}16") ||
        !checkSig(mHidden, "v20@0:8B16") ||
        !checkSig(mOpacity, "v20@0:8f16") ||
        !checkSig(mAdd, "v24@0:8@16") ||
        !checkSig(mIns, "v28@0:8@16I24") ||
        !checkSig(mSetSubs, "v24@0:8@16") ||
        !checkSig(mAnim, "v32@0:8@16@24") ||
        !checkSig(mWinFrame, "v52@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16B48") ||
        !checkSig(mWinFrameAnim, "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16B48B52")) {
        os_log_error(log, "SpotlightHooks CALayer/NSWindow ABI unavailable");
        return NO;
    }

    BOOL hasRadiiABI =
        checkSig(mRadiiSet, "v80@0:8{CACornerRadii={CGSize=dd}{CGSize=dd}{CGSize=dd}{CGSize=dd}}16") &&
        checkSig(mRadiiGet, "{CACornerRadii={CGSize=dd}{CGSize=dd}{CGSize=dd}{CGSize=dd}}16@0:8");

    spotLog = log;
    spotlightSquareEnabled = config.enabled && config.squareTopCorners;
    spotlightMatchCornerRadius = config.matchCornerRadius;
    spotlightEarRadius = (config.earRadius > 0.0) ? config.earRadius : 0.0;
    trackedLayers = [NSHashTable weakObjectsHashTable];

    origSetCornerRadius = (SpotSetRadiusIMP)method_getImplementation(mRadius);
    origSetMaskedCorners = (SpotSetMaskedCornersIMP)method_getImplementation(mMask);
    origSetBounds = (SpotSetBoundsIMP)method_getImplementation(mBounds);
    origSetPosition = (SpotSetPositionIMP)method_getImplementation(mPos);
    origSetHidden = (SpotSetHiddenIMP)method_getImplementation(mHidden);
    origSetOpacity = (SpotSetOpacityIMP)method_getImplementation(mOpacity);
    origAddSublayer = (SpotAddSublayerIMP)method_getImplementation(mAdd);
    origInsertSublayerAtIndex = (SpotInsertSublayerAtIndexIMP)method_getImplementation(mIns);
    origSetSublayers = (SpotSetSublayersIMP)method_getImplementation(mSetSubs);
    origAddAnimation = (SpotAddAnimationIMP)method_getImplementation(mAnim);
    origWinSetFrame = (SpotWinSetFrameIMP)method_getImplementation(mWinFrame);
    origWinSetFrameAnim = (SpotWinSetFrameAnimIMP)method_getImplementation(mWinFrameAnim);

    method_setImplementation(mRadius, (IMP)niSpotSetCornerRadius);
    method_setImplementation(mMask, (IMP)niSpotSetMaskedCorners);
    method_setImplementation(mBounds, (IMP)niSpotSetBounds);
    method_setImplementation(mPos, (IMP)niSpotSetPosition);
    method_setImplementation(mHidden, (IMP)niSpotSetHidden);
    method_setImplementation(mOpacity, (IMP)niSpotSetOpacity);
    method_setImplementation(mAdd, (IMP)niSpotAddSublayer);
    method_setImplementation(mIns, (IMP)niSpotInsertSublayerAtIndex);
    method_setImplementation(mSetSubs, (IMP)niSpotSetSublayers);
    method_setImplementation(mAnim, (IMP)niSpotAddAnimation);
    method_setImplementation(mWinFrame, (IMP)niSpotWinSetFrame);
    method_setImplementation(mWinFrameAnim, (IMP)niSpotWinSetFrameAnim);

    if (hasRadiiABI) {
        origSetCornerRadii = (SpotSetCornerRadiiIMP)method_getImplementation(mRadiiSet);
        origGetCornerRadii = (SpotGetCornerRadiiIMP)method_getImplementation(mRadiiGet);
        method_setImplementation(mRadiiSet, (IMP)niSpotSetCornerRadii);
    }

    if (checkSig(mTransform, "v144@0:8{CATransform3D=dddddddddddddddd}16")) {
        origSetTransform = (SpotSetTransformIMP)method_getImplementation(mTransform);
        method_setImplementation(mTransform, (IMP)niSpotSetTransform);
    }
    if (checkSig(mWinOrigin, "v32@0:8{CGPoint=dd}16")) {
        origWinSetFrameOrigin = (SpotWinSetOriginIMP)method_getImplementation(mWinOrigin);
        method_setImplementation(mWinOrigin, (IMP)niSpotWinSetFrameOrigin);
    }
    if (checkSig(mWinTopLeft, "v32@0:8{CGPoint=dd}16")) {
        origWinSetFrameTopLeft = (SpotWinSetOriginIMP)method_getImplementation(mWinTopLeft);
        method_setImplementation(mWinTopLeft, (IMP)niSpotWinSetFrameTopLeft);
    }
    if (checkSig(mWinOrder, "v32@0:8q16q24")) {
        origWinOrderWindow = (SpotWinOrderIMP)method_getImplementation(mWinOrder);
        method_setImplementation(mWinOrder, (IMP)niSpotWinOrderWindow);
    }

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSNotificationName name in @[NSWindowDidMoveNotification, NSWindowDidResizeNotification]) {
        [nc addObserverForName:name object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:[NSWindow class]]) {
                NSWindow *w = (NSWindow *)note.object;
                if (isFluidWindow(w)) refreshFluidWindow(w);
            }
        }];
    }

    BOOL pmHooked = NO;
    Class pmCls = NSClassFromString(@"CAPresentationModifier");
    Method mAddPM = class_getInstanceMethod(layerCls, NSSelectorFromString(@"addPresentationModifier:"));
    Method mRemPM = class_getInstanceMethod(layerCls, NSSelectorFromString(@"removePresentationModifier:"));
    Method mPMVal = pmCls ? class_getInstanceMethod(pmCls, @selector(setValue:)) : NULL;
    Method mPMValVel = pmCls ? class_getInstanceMethod(pmCls, @selector(setValue:velocity:)) : NULL;
    if (checkSig(mAddPM, "v24@0:8@16") &&
        checkSig(mRemPM, "v24@0:8@16") &&
        checkSig(mPMVal, "v24@0:8@16") &&
        checkSig(mPMValVel, "v32@0:8@16@24")) {
        origAddPM = (SpotAddPMIMP)method_getImplementation(mAddPM);
        origRemPM = (SpotRemPMIMP)method_getImplementation(mRemPM);
        origPMSetValue = (SpotPMSetValueIMP)method_getImplementation(mPMVal);
        origPMSetValueVel = (SpotPMSetValueVelIMP)method_getImplementation(mPMValVel);
        method_setImplementation(mAddPM, (IMP)niSpotAddPM);
        method_setImplementation(mRemPM, (IMP)niSpotRemPM);
        method_setImplementation(mPMVal, (IMP)niSpotPMSetValue);
        method_setImplementation(mPMValVel, (IMP)niSpotPMSetValueVel);
        pmHooked = YES;
    }

    atomic_store(&installed, true);
    os_log(log, "Installed SpotlightHooks (cornerRadiiABI=%d sdfClass=%d matchCornerRadius=%d earRadius=%.1f pmHook=%d)",
           hasRadiiABI, sdfElementClass != Nil, spotlightMatchCornerRadius, spotlightEarRadius, pmHooked);

    // Sync any already-created FluidWindows once AppKit finishes launching.
    dispatch_async(dispatch_get_main_queue(), ^{
        NIUpdateSpotlightConfig(config, log);
    });
    return YES;
}
