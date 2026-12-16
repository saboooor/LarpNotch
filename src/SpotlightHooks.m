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

typedef enum {
    NISpotSDFRolePrimary = 0,   // Glass displacement, fill, or plain/unknown SDF
    NISpotSDFRoleAuxiliary = 1, // Gradient / contour / specular highlight SDF
    NISpotSDFRoleShadow = 2,    // Shadow-only or subtractive SDF (never drives ears)
} NISpotSDFRole;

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
typedef void (*SpotRemoveFromSuperlayerIMP)(CALayer *, SEL);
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
}
@end

@implementation NISpotLayerState
@end

// Exactly ONE ear overlay CAShapeLayer per FluidWindow, driven by the single primary
// visible top-bezel-attached CASDFElementLayer (preventing stacked/orphaned ears during
// Siri listening mode and Spotlight<->Siri transitions).
@interface NISpotWindowEarState : NSObject {
@public
    CAShapeLayer *earLayer;
    __weak CALayer *earHost;
    __weak CALayer *primarySDF;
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

@implementation NISpotWindowEarState
@end

@interface NISpotPMBinding : NSObject {
@public
    __weak CALayer *layer;
}
@end

@implementation NISpotPMBinding
@end

@interface NISpotWeakWindowBox : NSObject {
@public
    __weak NSWindow *window;
}
@end

@implementation NISpotWeakWindowBox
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
static SpotRemoveFromSuperlayerIMP origRemoveFromSuperlayer;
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
static SEL selSDFOperation;
static SEL selSDFEffect;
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
static const void *const kSpotWindowEarKey = &kSpotWindowEarKey;
static const void *const kSpotPMBindKey = &kSpotPMBindKey;
static const void *const kSpotEarHostWindowKey = &kSpotEarHostWindowKey;
static _Thread_local BOOL inSpotUpdate;

static const CGFloat kSpotTopBleed = 16.0;
static const char *const kCACornerRadiiType = "{CACornerRadii={CGSize=dd}{CGSize=dd}{CGSize=dd}{CGSize=dd}}";

static void syncPrimarySpotlightEarsForWindow(NSWindow *win, CALayer *updatedSDF,
                                              id updatedPM, id updatedVal);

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
        if (origGetCornerRadii) {
            NICACornerRadii cur = origGetCornerRadii(layer, selCornerRadii);
            st->hadCustomRadii = !isZeroRadii(cur);
            st->origRadii = cur;
        }
        objc_setAssociatedObject(layer, kSpotStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

static NISpotWindowEarState *windowEarStateForWindow(NSWindow *win, BOOL create) {
    if (!win) return nil;
    NISpotWindowEarState *ws = objc_getAssociatedObject(win, kSpotWindowEarKey);
    if (!ws && create) {
        ws = [NISpotWindowEarState new];
        ws->earWidth = -1.0;
        ws->earHeight = -1.0;
        ws->earCR = -1.0;
        ws->earLeftR = -1.0;
        ws->earRightR = -1.0;
        ws->earDistTop = -9999.0;
        objc_setAssociatedObject(win, kSpotWindowEarKey, ws, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return ws;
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
    while (cur && steps < 48) {
        if (cur == ancestor) return YES;
        cur = cur.superlayer;
        steps++;
    }
    return NO;
}

static BOOL isAncestorOfAnyTrackedSDFInWindow(CALayer *ancestor, NSWindow *win) {
    if (!ancestor || !win || !trackedLayers) return NO;
    for (CALayer *layer in [trackedLayers allObjects]) {
        if (!isSDFElementLayer(layer)) continue;
        if (isAncestorOfLayer(ancestor, layer) && hostingWindowForLayer(layer, NULL, NULL) == win)
            return YES;
    }
    return NO;
}

static NISpotSDFRole sdfRoleForElementLayer(CALayer *sdfLayer) {
    if (!sdfLayer) return NISpotSDFRolePrimary;
    if (selSDFOperation && [sdfLayer respondsToSelector:selSDFOperation]) {
        id (*getOp)(id, SEL) = (id (*)(id, SEL))[sdfLayer methodForSelector:selSDFOperation];
        id op = getOp ? getOp(sdfLayer, selSDFOperation) : nil;
        if ([op isKindOfClass:[NSString class]]) {
            NSString *s = [(NSString *)op lowercaseString];
            if ([s containsString:@"sub"] || [s containsString:@"diff"] || [s containsString:@"xor"])
                return NISpotSDFRoleShadow;
        }
    }
    if (selSDFEffect) {
        CALayer *cur = sdfLayer.superlayer;
        int steps = 0;
        while (cur && steps < 10) {
            const char *cls = class_getName(object_getClass(cur));
            if (cls && strstr(cls, "SDFLayer") != NULL && [cur respondsToSelector:selSDFEffect]) {
                id (*getEff)(id, SEL) = (id (*)(id, SEL))[cur methodForSelector:selSDFEffect];
                id eff = getEff ? getEff(cur, selSDFEffect) : nil;
                if (eff) {
                    const char *ecls = class_getName(object_getClass(eff));
                    if (ecls) {
                        if (strstr(ecls, "Shadow") != NULL)
                            return NISpotSDFRoleShadow;
                        if (strstr(ecls, "Gradient") != NULL || strstr(ecls, "Highlight") != NULL)
                            return NISpotSDFRoleAuxiliary;
                    }
                }
                break;
            }
            cur = cur.superlayer;
            steps++;
        }
    }
    return NISpotSDFRolePrimary;
}

static CALayer *earHostForSDFElement(CALayer *sdfLayer, CALayer *cachedHost) {
    if (!sdfLayer) return nil;
    if (cachedHost && isAncestorOfLayer(cachedHost, sdfLayer))
        return cachedHost;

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
        CGFloat d = [(NSNumber *)val doubleValue];
        bounds->size.width = additive ? (bounds->size.width + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"bounds.size.height"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        bounds->size.height = additive ? (bounds->size.height + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"cornerRadius"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        *cr = additive ? (*cr + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"cornerRadii"]) {
        NICACornerRadii r;
        if (extractCornerRadii(val, &r)) {
            CGFloat br = bottomRadiusFromRadii(r);
            *cr = additive ? (*cr + br) : br;
            return YES;
        }
    } else if ([kp isEqualToString:@"opacity"] && [val isKindOfClass:[NSNumber class]] && opacity) {
        float d = [(NSNumber *)val floatValue];
        *opacity = additive ? (*opacity + d) : d;
        return YES;
    }
    return NO;
}

static float effectiveSingleLayerOpacity(CALayer *layer, id updatedPM, id updatedVal) {
    if (!layer || layer.hidden) return 0.0f;
    float op = layer.opacity;
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if ([layer respondsToSelector:modsSel]) {
        NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
        NSArray *mods = getMods ? getMods(layer, modsSel) : nil;
        for (id modifier in mods) {
            id<NISpotPM> pm = (id<NISpotPM>)modifier;
            if ([pm additive]) continue;
            if (![[pm keyPath] isEqualToString:@"opacity"]) continue;
            id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
            if ([val isKindOfClass:[NSNumber class]]) op = [(NSNumber *)val floatValue];
        }
        for (id modifier in mods) {
            id<NISpotPM> pm = (id<NISpotPM>)modifier;
            if (![pm additive]) continue;
            if (![[pm keyPath] isEqualToString:@"opacity"]) continue;
            id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
            if ([val isKindOfClass:[NSNumber class]]) op += [(NSNumber *)val floatValue];
        }
    }
    if (op < 0.0f) op = 0.0f;
    if (op > 1.0f) op = 1.0f;
    return op;
}

// Walks from `layer` upward, stopping before `stopExclusive` (or through the full chain
// when `stopExclusive == nil`), returning 0.0f if any layer in the chain is hidden or zero-opacity.
static float effectiveLayerChainOpacity(CALayer *layer, CALayer *stopExclusive,
                                        id updatedPM, id updatedVal) {
    if (!layer) return 0.0f;
    float total = 1.0f;
    int steps = 0;
    for (CALayer *cur = layer; cur && cur != stopExclusive && steps < 48; cur = cur.superlayer, steps++) {
        float op = effectiveSingleLayerOpacity(cur, updatedPM, updatedVal);
        total *= op;
        if (total <= 0.001f) return 0.0f;
    }
    return total;
}

static void effectiveSpotlightGeometry(CALayer *layer, NISpotLayerState *st,
                                       id updatedPM, id updatedVal,
                                       CGRect *outBounds, CGFloat *outCR, float *outOpacity) {
    CGRect effBounds = layer ? layer.bounds : CGRectZero;
    CGFloat effCR = 0.0;
    float effOpacity = layer ? layer.opacity : 0.0f;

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

static void projectSpotlightGeometryToHost(CALayer *sdfLayer, CALayer *host,
                                           CGRect effBounds, CGFloat effCR,
                                           CGPoint *outOriginInHost,
                                           CGFloat *outHostW, CGFloat *outHostH, CGFloat *outHostCR) {
    CGRect modelBounds = sdfLayer.bounds;
    CGRect modelInHost = [sdfLayer convertRect:modelBounds toLayer:host];
    BOOL valid = isfinite(modelInHost.origin.x) && isfinite(modelInHost.origin.y) &&
                 isfinite(modelInHost.size.width) && isfinite(modelInHost.size.height) &&
                 modelInHost.size.width > 0.0 && modelInHost.size.height > 0.0;
    if (!valid) {
        CGPoint pt = [sdfLayer convertPoint:CGPointZero toLayer:host];
        if (!isfinite(pt.x) || !isfinite(pt.y)) pt = CGPointZero;
        if (outOriginInHost) *outOriginInHost = pt;
        if (outHostW) *outHostW = effBounds.size.width;
        if (outHostH) *outHostH = effBounds.size.height;
        if (outHostCR) *outHostCR = effCR;
        return;
    }

    CGFloat sx = (modelBounds.size.width > 0.001) ? (modelInHost.size.width / modelBounds.size.width) : 1.0;
    CGFloat sy = (modelBounds.size.height > 0.001) ? (modelInHost.size.height / modelBounds.size.height) : 1.0;
    CGPoint ap = sdfLayer.anchorPoint;
    CGFloat dw = effBounds.size.width - modelBounds.size.width;
    CGFloat dh = effBounds.size.height - modelBounds.size.height;

    if (outOriginInHost)
        *outOriginInHost = CGPointMake(modelInHost.origin.x - dw * ap.x * sx,
                                       modelInHost.origin.y - dh * ap.y * sy);
    if (outHostW) *outHostW = fmax(0.0, effBounds.size.width * sx);
    if (outHostH) *outHostH = fmax(0.0, effBounds.size.height * sy);
    if (outHostCR) *outHostCR = fmax(0.0, effCR * fmin(sx, sy));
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

static void hideWindowSpotlightEars(NISpotWindowEarState *ws) {
    if (!ws) return;
    ws->primarySDF = nil;
    if (ws->earHost) {
        objc_setAssociatedObject(ws->earHost, kSpotEarHostWindowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ws->earHost = nil;
    }
    if (!ws->earLayer) return;
    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;
    [ws->earLayer removeAllAnimations];
    if (origSetHidden)
        origSetHidden(ws->earLayer, @selector(setHidden:), YES);
    else
        ws->earLayer.hidden = YES;
    inSpotUpdate = prev;
}

typedef struct {
    __unsafe_unretained CALayer *layer;
    __unsafe_unretained CALayer *host;
    NISpotAttachmentMetrics metrics;
    NISpotSDFRole role;
    BOOL isFlush;
    BOOL isOpaque;
    BOOL flipped;
    CGPoint originInHost;
    CGFloat hostW;
    CGFloat hostH;
    CGFloat hostCR;
    CGFloat leftR;
    CGFloat rightR;
    float fullOpacity;
} NISpotEarCandidate;

static BOOL candidateBeatsBest(const NISpotEarCandidate *cand, const NISpotEarCandidate *best,
                               CALayer *currentPrimary) {
    if (!best->layer) return YES;
    if (cand->isFlush != best->isFlush) return cand->isFlush;
    if (cand->role != best->role) return cand->role < best->role;
    if (cand->isOpaque != best->isOpaque) return cand->isOpaque;

    // Slight hysteresis (0.5 pt) for the already-active primary layer prevents flicker
    // between equal-sized concentric SDF siblings.
    CGFloat candW = cand->hostW + (cand->layer == currentPrimary ? 0.5 : 0.0);
    CGFloat bestW = best->hostW + (best->layer == currentPrimary ? 0.5 : 0.0);
    if (fabs(candW - bestW) > 0.25) return candW > bestW;

    if (fabs(cand->hostH - best->hostH) > 0.25) return cand->hostH > best->hostH;

    CGFloat candDist = fabs(cand->metrics.distFromScreenTop);
    CGFloat bestDist = fabs(best->metrics.distFromScreenTop);
    if (fabs(candDist - bestDist) > 0.1) return candDist < bestDist;

    return cand->layer == currentPrimary;
}

static void syncPrimarySpotlightEarsForWindow(NSWindow *win, CALayer *updatedSDF,
                                              id updatedPM, id updatedVal) {
    if (!isFluidWindow(win)) return;
    NISpotWindowEarState *existingWS = windowEarStateForWindow(win, NO);
    if (!spotlightSquareEnabled) {
        hideWindowSpotlightEars(existingWS);
        return;
    }

    NSMutableArray<CALayer *> *candidates = [NSMutableArray array];
    if (trackedLayers) {
        for (CALayer *layer in [trackedLayers allObjects]) {
            if (isSDFElementLayer(layer))
                [candidates addObject:layer];
        }
    }
    if (updatedSDF && isSDFElementLayer(updatedSDF) && ![candidates containsObject:updatedSDF])
        [candidates addObject:updatedSDF];

    CALayer *currentPrimary = existingWS ? existingWS->primarySDF : nil;
    CALayer *currentHost = existingWS ? existingWS->earHost : nil;

    NISpotEarCandidate best = {0};
    for (CALayer *sdfLayer in candidates) {
        NISpotSDFRole role = sdfRoleForElementLayer(sdfLayer);
        if (role == NISpotSDFRoleShadow) continue;

        NISpotAttachmentMetrics m = {0};
        if (!measureLayerTopBezelAttachment(sdfLayer, &m) || m.window != win)
            continue;

        float fullOpacity = effectiveLayerChainOpacity(sdfLayer, nil, updatedPM, updatedVal);
        if (fullOpacity <= 0.001f) continue;

        NISpotLayerState *st = stateForLayer(sdfLayer, NO);
        CGRect effBounds = CGRectZero;
        CGFloat effCR = 0.0;
        effectiveSpotlightGeometry(sdfLayer, st,
                                   (sdfLayer == updatedSDF ? updatedPM : nil),
                                   (sdfLayer == updatedSDF ? updatedVal : nil),
                                   &effBounds, &effCR, NULL);

        CALayer *host = earHostForSDFElement(sdfLayer, (sdfLayer == currentPrimary) ? currentHost : nil);
        if (!host) continue;

        CGPoint originInHost = CGPointZero;
        CGFloat hostW = 0.0, hostH = 0.0, hostCR = 0.0;
        projectSpotlightGeometryToHost(sdfLayer, host, effBounds, effCR,
                                       &originInHost, &hostW, &hostH, &hostCR);
        if (hostW < 150.0 || hostH < 24.0) continue;

        BOOL flipped = isSpotlightLayerFlipped(sdfLayer);
        CGFloat leftR = 0.0, rightR = 0.0;
        computeSpotlightEarRadii(win, hostW, hostH, hostCR,
                                 m.distFromScreenTop, m.leftMargin, m.rightMargin,
                                 flipped, &leftR, &rightR);
        if (leftR <= 0.01 && rightR <= 0.01) continue;

        NISpotEarCandidate cand = {
            .layer = sdfLayer,
            .host = host,
            .metrics = m,
            .role = role,
            .isFlush = (m.distFromScreenTop >= -3.0 && m.distFromScreenTop <= 6.0),
            .isOpaque = (fullOpacity >= 0.95f),
            .flipped = flipped,
            .originInHost = originInHost,
            .hostW = hostW,
            .hostH = hostH,
            .hostCR = hostCR,
            .leftR = leftR,
            .rightR = rightR,
            .fullOpacity = fullOpacity,
        };
        if (candidateBeatsBest(&cand, &best, currentPrimary))
            best = cand;
    }

    if (!best.layer || !best.host) {
        hideWindowSpotlightEars(existingWS);
        return;
    }

    NISpotWindowEarState *ws = existingWS ?: windowEarStateForWindow(win, YES);
    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;

    BOOL newlyCreated = NO;
    if (!ws->earLayer) {
        CGColorRef black = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 1.0);
        ws->earLayer = [CAShapeLayer layer];
        ws->earLayer.name = @"LarpNotchSpotlightEars";
        ws->earLayer.anchorPoint = CGPointZero;
        ws->earLayer.masksToBounds = NO;
        ws->earLayer.fillColor = black;
        ws->earLayer.actions = spotEarNoActionsDict();
        CGColorRelease(black);
        newlyCreated = YES;
    }

    if (ws->primarySDF != best.layer) {
        [ws->earLayer removeAllAnimations];
        ws->primarySDF = best.layer;
    }

    if (ws->earHost != best.host) {
        if (ws->earHost)
            objc_setAssociatedObject(ws->earHost, kSpotEarHostWindowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ws->earHost = best.host;
    }
    NISpotWeakWindowBox *box = [NISpotWeakWindowBox new];
    box->window = win;
    objc_setAssociatedObject(best.host, kSpotEarHostWindowKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (ws->earLayer.superlayer != best.host) {
        if (origAddSublayer)
            origAddSublayer(best.host, @selector(addSublayer:), ws->earLayer);
        else
            [best.host addSublayer:ws->earLayer];
    }

    BOOL geomChanged = (ws->earFlipped != best.flipped ||
                        fabs(ws->earWidth - best.hostW) > 0.001 ||
                        fabs(ws->earHeight - best.hostH) > 0.001 ||
                        fabs(ws->earCR - best.hostCR) > 0.001 ||
                        fabs(ws->earLeftR - best.leftR) > 0.001 ||
                        fabs(ws->earRightR - best.rightR) > 0.001 ||
                        fabs(ws->earDistTop - best.metrics.distFromScreenTop) > 0.001 ||
                        fabs(ws->earOriginInHost.x - best.originInHost.x) > 0.001 ||
                        fabs(ws->earOriginInHost.y - best.originInHost.y) > 0.001 ||
                        !ws->earLayer.path);

    if (geomChanged) {
        ws->earFlipped = best.flipped;
        ws->earWidth = best.hostW;
        ws->earHeight = best.hostH;
        ws->earCR = best.hostCR;
        ws->earLeftR = best.leftR;
        ws->earRightR = best.rightR;
        ws->earDistTop = best.metrics.distFromScreenTop;
        ws->earOriginInHost = best.originInHost;

        CGRect earBounds = CGRectMake(0.0, 0.0, best.hostW, best.hostH);
        if (origSetBounds)
            origSetBounds(ws->earLayer, @selector(setBounds:), earBounds);
        else
            ws->earLayer.bounds = earBounds;

        if (origSetPosition)
            origSetPosition(ws->earLayer, @selector(setPosition:), best.originInHost);
        else
            ws->earLayer.position = best.originInHost;

        CGPathRef path = createSpotlightEarsPath(best.hostW, best.hostH,
                                                 best.leftR, best.rightR,
                                                 best.metrics.distFromScreenTop, best.flipped);
        ws->earLayer.path = path;
        if (path) CGPathRelease(path);
    }

    // Apply only the opacity of layers strictly below `host` so we don't double-multiply
    // opacity that CoreAnimation already inherits from `host` and its ancestors.
    float relOpacity = effectiveLayerChainOpacity(best.layer, best.host, updatedPM, updatedVal);
    if (fabsf(ws->earLayer.opacity - relOpacity) > 0.001f) {
        if (origSetOpacity)
            origSetOpacity(ws->earLayer, @selector(setOpacity:), relOpacity);
        else
            ws->earLayer.opacity = relOpacity;
    }

    if (origSetHidden)
        origSetHidden(ws->earLayer, @selector(setHidden:), NO);
    else
        ws->earLayer.hidden = NO;

    inSpotUpdate = prev;

    if (newlyCreated && !atomic_load(&loggedEars) && !atomic_exchange(&loggedEars, true)) {
        os_log(spotLog,
               "Attached unified concave bezel ears on Spotlight %{public}s (host=%{public}s bounds=%.1fx%.1f cr=%.1f earR=(%.1f,%.1f) margin=(%.1f,%.1f))",
               class_getName(object_getClass(best.layer)),
               class_getName(object_getClass(best.host)),
               best.hostW, best.hostH, best.hostCR, best.leftR, best.rightR,
               best.metrics.leftMargin, best.metrics.rightMargin);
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

static void restoreLayerTopCorners(CALayer *layer, BOOL deferEarSync) {
    if (!layer) return;
    NISpotLayerState *st = stateForLayer(layer, NO);
    BOOL wasSquared = st && st->squared;

    if (st && st->squared) {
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

    if (!deferEarSync && (wasSquared || isSDFElementLayer(layer))) {
        NSWindow *win = hostingWindowForLayer(layer, NULL, NULL);
        if (isFluidWindow(win))
            syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
    }
}

static void applySquaredTopCornersIfAttachedImpl(CALayer *layer, BOOL deferEarSync) {
    if (!layer || inSpotUpdate) return;
    if (!spotlightSquareEnabled) {
        restoreLayerTopCorners(layer, deferEarSync);
        return;
    }
    if (!isCandidateSpotlightTopLayer(layer)) {
        if (stateForLayer(layer, NO))
            restoreLayerTopCorners(layer, deferEarSync);
        return;
    }

    NISpotAttachmentMetrics metrics = {0};
    if (!measureLayerTopBezelAttachment(layer, &metrics)) {
        restoreLayerTopCorners(layer, deferEarSync);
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
        if (st->squared) restoreLayerTopCorners(layer, deferEarSync);
        else if (!deferEarSync && isSDFElementLayer(layer) && metrics.window)
            syncPrimarySpotlightEarsForWindow(metrics.window, nil, nil, nil);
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
        if (!deferEarSync && metrics.window)
            syncPrimarySpotlightEarsForWindow(metrics.window, layer, nil, nil);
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

static void applySquaredTopCornersIfAttached(CALayer *layer) {
    applySquaredTopCornersIfAttachedImpl(layer, NO);
}

static void walkAndSyncLayerTreeImpl(CALayer *layer, NSMutableSet<CALayer *> *visited) {
    if (!layer || [visited containsObject:layer]) return;
    [visited addObject:layer];
    if (isCandidateSpotlightTopLayer(layer) || stateForLayer(layer, NO) != nil)
        applySquaredTopCornersIfAttachedImpl(layer, YES);
    NSArray<CALayer *> *subs = [layer.sublayers copy];
    for (CALayer *sub in subs)
        walkAndSyncLayerTreeImpl(sub, visited);
}

static void walkAndSyncLayerTree(CALayer *layer, NSMutableSet<CALayer *> *visited) {
    if (!layer) return;
    walkAndSyncLayerTreeImpl(layer, visited);
    NSWindow *win = hostingWindowForLayer(layer, NULL, NULL);
    if (isFluidWindow(win))
        syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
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
                if (isSDFElementLayer(self) && metrics.window)
                    syncPrimarySpotlightEarsForWindow(metrics.window, self, nil, nil);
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

static void syncIfAncestorOfPrimarySDF(CALayer *self) {
    if (!trackedLayers || trackedLayers.count == 0) return;
    NSWindow *win = hostingWindowForLayer(self, NULL, NULL);
    if (!isFluidWindow(win)) return;
    NISpotWindowEarState *ws = windowEarStateForWindow(win, NO);
    if (ws && ws->primarySDF && isAncestorOfLayer(self, ws->primarySDF))
        syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
}

static void niSpotSetBounds(CALayer *self, SEL cmd, CGRect bounds) {
    origSetBounds(self, cmd, bounds);
    if (!inSpotUpdate) {
        if (isCandidateSpotlightTopLayer(self) || stateForLayer(self, NO) != nil)
            applySquaredTopCornersIfAttached(self);
        else
            syncIfAncestorOfPrimarySDF(self);
    }
}

static void niSpotSetPosition(CALayer *self, SEL cmd, CGPoint pos) {
    origSetPosition(self, cmd, pos);
    if (!inSpotUpdate) {
        if (isCandidateSpotlightTopLayer(self) || stateForLayer(self, NO) != nil)
            applySquaredTopCornersIfAttached(self);
        else
            syncIfAncestorOfPrimarySDF(self);
    }
}

static void niSpotSetHidden(CALayer *self, SEL cmd, BOOL hidden) {
    origSetHidden(self, cmd, hidden);
    if (!inSpotUpdate) {
        if (isSDFElementLayer(self) && stateForLayer(self, NO) != nil) {
            applySquaredTopCornersIfAttached(self);
        } else if (trackedLayers && trackedLayers.count > 0) {
            NSWindow *win = hostingWindowForLayer(self, NULL, NULL);
            if (isFluidWindow(win) && isAncestorOfAnyTrackedSDFInWindow(self, win))
                syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
        }
    }
}

static void niSpotSetOpacity(CALayer *self, SEL cmd, float opacity) {
    origSetOpacity(self, cmd, opacity);
    if (!inSpotUpdate) {
        if (isSDFElementLayer(self) && stateForLayer(self, NO) != nil) {
            applySquaredTopCornersIfAttached(self);
        } else if (trackedLayers && trackedLayers.count > 0) {
            NSWindow *win = hostingWindowForLayer(self, NULL, NULL);
            if (isFluidWindow(win) && isAncestorOfAnyTrackedSDFInWindow(self, win))
                syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
        }
    }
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
    NSWindow *affectedWin = nil;
    if (!inSpotUpdate) {
        NISpotWeakWindowBox *box = objc_getAssociatedObject(self, kSpotEarHostWindowKey);
        if (box && box->window) {
            affectedWin = box->window;
        } else if (trackedLayers && trackedLayers.count > 0) {
            NSWindow *w = hostingWindowForLayer(self, NULL, NULL);
            if (isFluidWindow(w) && windowEarStateForWindow(w, NO) != nil)
                affectedWin = w;
        }
    }
    origSetSublayers(self, cmd, sublayers);
    if (!inSpotUpdate) {
        if (sublayers.count > 0) {
            NSMutableSet<CALayer *> *visited = [NSMutableSet set];
            for (CALayer *sub in [sublayers copy])
                walkAndSyncLayerTreeImpl(sub, visited);
            if (!affectedWin) {
                NSWindow *w = hostingWindowForLayer(self, NULL, NULL);
                if (isFluidWindow(w)) affectedWin = w;
            }
        }
        if (affectedWin && isFluidWindow(affectedWin))
            syncPrimarySpotlightEarsForWindow(affectedWin, nil, nil, nil);
    }
}

static void niSpotRemoveFromSuperlayer(CALayer *self, SEL cmd) {
    NSWindow *affectedWin = nil;
    if (!inSpotUpdate && self.superlayer && trackedLayers && trackedLayers.count > 0) {
        NSWindow *w = hostingWindowForLayer(self, NULL, NULL);
        if (isFluidWindow(w)) {
            NISpotWindowEarState *ws = windowEarStateForWindow(w, NO);
            if (ws && (self == ws->primarySDF ||
                       self == ws->earHost ||
                       self == ws->earLayer ||
                       isSDFElementLayer(self) ||
                       stateForLayer(self, NO) != nil ||
                       (ws->primarySDF && isAncestorOfLayer(self, ws->primarySDF)) ||
                       (ws->earHost && isAncestorOfLayer(self, ws->earHost)))) {
                affectedWin = w;
            }
        }
    }
    origRemoveFromSuperlayer(self, cmd);
    if (affectedWin)
        syncPrimarySpotlightEarsForWindow(affectedWin, nil, nil, nil);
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
    if (!metrics || !metrics->window) return;
    NISpotWindowEarState *ws = windowEarStateForWindow(metrics->window, NO);
    if (!ws || !ws->earLayer || ws->earLayer.hidden || ws->primarySDF != sdfLayer) return;

    NISpotLayerState *st = stateForLayer(sdfLayer, NO);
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

    CALayer *host = ws->earHost ?: ws->earLayer.superlayer;
    CGFloat fromW = fromBounds.size.width, fromH = fromBounds.size.height, fromHostCR = fromCR;
    CGFloat toW = toBounds.size.width, toH = toBounds.size.height, toHostCR = toCR;
    if (host) {
        projectSpotlightGeometryToHost(sdfLayer, host, fromBounds, fromCR, NULL, &fromW, &fromH, &fromHostCR);
        projectSpotlightGeometryToHost(sdfLayer, host, toBounds, toCR, NULL, &toW, &toH, &toHostCR);
    }

    BOOL flipped = isSpotlightLayerFlipped(sdfLayer);
    CGFloat fromLeftR = 0.0, fromRightR = 0.0, toLeftR = 0.0, toRightR = 0.0;
    computeSpotlightEarRadii(metrics->window, fromW, fromH, fromHostCR,
                             metrics->distFromScreenTop, metrics->leftMargin, metrics->rightMargin,
                             flipped, &fromLeftR, &fromRightR);
    computeSpotlightEarRadii(metrics->window, toW, toH, toHostCR,
                             metrics->distFromScreenTop, metrics->leftMargin, metrics->rightMargin,
                             flipped, &toLeftR, &toRightR);

    CGPathRef fromPath = createSpotlightEarsPath(fromW, fromH,
                                                 fromLeftR, fromRightR, metrics->distFromScreenTop, flipped);
    CGPathRef toPath = createSpotlightEarsPath(toW, toH,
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
        origAddAnimation(ws->earLayer, @selector(addAnimation:forKey:), pathAnim, earKey);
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

    id<NISpotPM> pm = (id<NISpotPM>)modifier;
    NSString *kp = [pm keyPath];

    if (!isCandidateSpotlightTopLayer(layer)) {
        if ([kp isEqualToString:@"opacity"] && trackedLayers && trackedLayers.count > 0) {
            NSWindow *win = hostingWindowForLayer(layer, NULL, NULL);
            if (isFluidWindow(win) && isAncestorOfAnyTrackedSDFInWindow(layer, win))
                syncPrimarySpotlightEarsForWindow(win, nil, modifier, val);
        }
        return val;
    }

    NISpotAttachmentMetrics metrics = {0};
    if (!measureLayerTopBezelAttachment(layer, &metrics)) return val;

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
        stateForLayer(layer, YES);
        if (trackedLayers) [trackedLayers addObject:layer];
        if (metrics.window)
            syncPrimarySpotlightEarsForWindow(metrics.window, layer, modifier, val);
    }

    return result;
}

static void niSpotAddPM(CALayer *self, SEL cmd, id modifier) {
    if (!inSpotUpdate && modifier) {
        BOOL shouldBind = isCandidateSpotlightTopLayer(self);
        if (!shouldBind && trackedLayers && trackedLayers.count > 0 &&
            [[(id<NISpotPM>)modifier keyPath] isEqualToString:@"opacity"]) {
            NSWindow *win = hostingWindowForLayer(self, NULL, NULL);
            if (isFluidWindow(win) && isAncestorOfAnyTrackedSDFInWindow(self, win))
                shouldBind = YES;
        }
        if (shouldBind) {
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
        if (!inSpotUpdate) {
            if (isSDFElementLayer(self) && isSpotEarPMKeyPath(kp)) {
                applySquaredTopCornersIfAttached(self);
            } else if ([kp isEqualToString:@"opacity"] && trackedLayers && trackedLayers.count > 0) {
                NSWindow *win = hostingWindowForLayer(self, NULL, NULL);
                if (isFluidWindow(win) && isAncestorOfAnyTrackedSDFInWindow(self, win))
                    syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
            }
        }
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
    walkAndSyncLayerTreeImpl(root, visited);
    syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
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
    NSMutableSet<NSWindow *> *syncedWindows = [NSMutableSet set];
    for (NSWindow *win in [[NSApplication sharedApplication] windows]) {
        if (!isFluidWindow(win)) continue;
        CALayer *root = win.contentView.superview.layer ?: win.contentView.layer;
        if (root) walkAndSyncLayerTreeImpl(root, visited);
        syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
        [syncedWindows addObject:win];
    }
    for (CALayer *layer in [trackedLayers allObjects]) {
        if (![visited containsObject:layer]) {
            [visited addObject:layer];
            applySquaredTopCornersIfAttachedImpl(layer, YES);
        }
        NSWindow *win = hostingWindowForLayer(layer, NULL, NULL);
        if (isFluidWindow(win) && ![syncedWindows containsObject:win]) {
            syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
            [syncedWindows addObject:win];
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
    selSDFOperation = NSSelectorFromString(@"operation");
    selSDFEffect = NSSelectorFromString(@"effect");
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
    Method mRemSuper = class_getInstanceMethod(layerCls, @selector(removeFromSuperlayer));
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

    if (checkSig(mRemSuper, "v16@0:8")) {
        origRemoveFromSuperlayer = (SpotRemoveFromSuperlayerIMP)method_getImplementation(mRemSuper);
        method_setImplementation(mRemSuper, (IMP)niSpotRemoveFromSuperlayer);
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
    os_log(log, "Installed SpotlightHooks (cornerRadiiABI=%d sdfClass=%d matchCornerRadius=%d earRadius=%.1f pmHook=%d remSuper=%d)",
           hasRadiiABI, sdfElementClass != Nil, spotlightMatchCornerRadius, spotlightEarRadius, pmHooked, origRemoveFromSuperlayer != NULL);

    // Sync any already-created FluidWindows once AppKit finishes launching.
    dispatch_async(dispatch_get_main_queue(), ^{
        NIUpdateSpotlightConfig(config, log);
    });
    return YES;
}
