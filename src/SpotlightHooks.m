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

@class NISpotWindowEarState;

@interface NISpotDisplayLinkProxy : NSObject {
@public
    __weak NISpotWindowEarState *state;
}
- (void)tick:(CADisplayLink *)link;
@end

// One overlay per FluidWindow. The glass and its black backing can trade
// visibility during an expansion without creating a second set of ears.
@interface NISpotWindowEarState : NSObject {
@public
    __weak NSWindow *window;
    CAShapeLayer *earLayer;
    __weak CALayer *earHost;
    __weak CALayer *earSource;
    CADisplayLink *displayLink;
    CGFloat glassLeftMargin;
    CGFloat glassRightMargin;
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
- (void)dealloc {
    [displayLink invalidate];
    displayLink = nil;
}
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

@interface NISpotWeakLayerBox : NSObject {
@public
    __weak CALayer *layer;
}
@end

@implementation NISpotWeakLayerBox
@end

typedef struct {
    CGRect bounds;
    CGPoint position;
    CATransform3D transform;
    CGFloat cornerRadius;
    float opacity;
} NISpotLayerGeom;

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
static void (*origSpotRemoveAnimation)(CALayer *, SEL, NSString *);
static void (*origSpotRemoveAllAnimations)(CALayer *, SEL);
static void (*origSpotSetMask)(CALayer *, SEL, CALayer *);
static void (*origSpotSetMasksToBounds)(CALayer *, SEL, BOOL);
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
static SEL selPresentationModifiers;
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
static const void *const kSpotMaskOwnerKey = &kSpotMaskOwnerKey;
static _Thread_local BOOL inSpotUpdate;
static _Thread_local BOOL inSpotVisibility;

static const CGFloat kSpotTopBleed = 16.0;
// The recorded pulse leaves up to 10 pt exposed per side at 2x scale.
static const CGFloat kSpotJoinInset = 12.0;
static const char *const kCACornerRadiiType = "{CACornerRadii={CGSize=dd}{CGSize=dd}{CGSize=dd}{CGSize=dd}}";

static void syncPrimarySpotlightEarsForWindow(NSWindow *win, CALayer *updatedSource,
                                              id updatedPM, id updatedVal);
static void syncSpotlightEarsFromPresentation(NISpotWindowEarState *ws);
static BOOL measureLayerTopBezelAttachmentWithPM(CALayer *layer, id updatedPM, id updatedVal,
                                                 NISpotAttachmentMetrics *outMetrics);

@implementation NISpotDisplayLinkProxy
- (void)tick:(CADisplayLink *)link {
    NISpotWindowEarState *ws = state;
    if (!ws) {
        [link invalidate];
        return;
    }
    syncSpotlightEarsFromPresentation(ws);
}
@end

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
            kCAOnOrderIn: n,
            kCAOnOrderOut: n,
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
    // Asking a presentation layer for its parent can recursively evaluate
    // the animation currently constructing it. AppKit owns only the model tree.
    if (![NSThread isMainThread] || layer.modelLayer != layer) return nil;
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

// The top fill may outlive the glass during a crossfade. Only consider a
// solid, near-black backing. A clear wrapper or an outline cannot anchor ears.
static BOOL isSpotlightBackingFill(CALayer *layer) {
    CGRect b = layer.bounds;
    if (b.size.width < 150 || b.size.height < 24 ||
        [layer.name isEqualToString:@"LarpNotchSpotlightEars"]) return NO;
    CGColorRef color = layer.backgroundColor;
    if (!color && [layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        if (!shape.path || !CGPathContainsPoint(shape.path, NULL,
            CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b)), [shape.fillRule isEqual:kCAFillRuleEvenOdd]))
            return NO;
        color = shape.fillColor;
    }
    if (!color || CGColorGetAlpha(color) < 0.98) return NO;
    CGColorSpaceModel model = CGColorSpaceGetModel(CGColorGetColorSpace(color));
    if (model != kCGColorSpaceModelMonochrome && model != kCGColorSpaceModelRGB) return NO;
    const CGFloat *components = CGColorGetComponents(color);
    for (size_t i = 0; i + 1 < CGColorGetNumberOfComponents(color); ++i) {
        if (components[i] > 0.1) return NO;
    }
    return YES;
}

static BOOL isEarSourceLayer(CALayer *layer) {
    return isSDFElementLayer(layer) || isSpotlightBackingFill(layer);
}

static BOOL isCandidateSpotlightTopLayer(CALayer *layer) {
    if (!layer) return NO;
    if ([layer.name isEqualToString:@"LarpNotchSpotlightEars"]) return NO;
    if (isEarSourceLayer(layer)) return YES;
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
    return measureLayerTopBezelAttachmentWithPM(layer, nil, nil, outMetrics);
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
        ws->window = win;
        ws->earWidth = -1.0;
        ws->earHeight = -1.0;
        ws->earCR = -1.0;
        ws->earLeftR = -1.0;
        ws->earRightR = -1.0;
        ws->earDistTop = -9999.0;
        objc_setAssociatedObject(win, kSpotWindowEarKey, ws, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (ws && !ws->window) {
        ws->window = win;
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

static BOOL isAncestorOfTrackedEarSource(CALayer *ancestor, NSWindow *win) {
    if (!ancestor || !win || !trackedLayers) return NO;
    for (CALayer *layer in [trackedLayers allObjects]) {
        if (!isEarSourceLayer(layer)) continue;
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

static CALayer *earHostForSource(CALayer *source) {
    if (!source) return nil;

    // Walk up past CASDFLayer / CABackdropLayer / SwiftUI.SDFLayer so the ear CAShapeLayer
    // renders as normal RGBA geometry outside the SDF compositor.
    CALayer *highestSDF = nil;
    CALayer *cur = source.superlayer;
    int steps = 0;
    while (cur && steps < 12) {
        const char *cls = class_getName(object_getClass(cur));
        if (cls && (strstr(cls, "SDFLayer") != NULL || strstr(cls, "BackdropLayer") != NULL))
            highestSDF = cur;
        cur = cur.superlayer;
        steps++;
    }

    CALayer *host = highestSDF ? highestSDF.superlayer : source.superlayer;
    if (!host) return nil;

    // Step up from SwiftUI.SDFLayer's wrapper CALayer to the bar container layer (which also
    // holds Spotlight's black top-merge overlays) when it shares the same unclipped bounds
    // and zero-offset origin, keeping ears on top of the dark bar and behind foreground text.
    CALayer *parent = host.superlayer;
    if (parent && !parent.masksToBounds &&
        fabs(parent.bounds.size.width - source.bounds.size.width) <= 2.0 &&
        fabs(parent.bounds.size.height - source.bounds.size.height) <= 2.0 &&
        fabs(host.position.x) <= 0.5 && fabs(host.position.y) <= 0.5) {
        host = parent;
    }
    // Clipping can change during expansion. Re-evaluate the whole chain
    // before projecting the geometry, so a masked wrapper cannot crop the ears.
    for (CALayer *ancestor = host; ancestor.superlayer; ancestor = ancestor.superlayer) {
        if (ancestor.masksToBounds || ancestor.mask)
            host = ancestor.superlayer;
    }
    return host;
}

static CALayer *maskOwnerForLayer(CALayer *layer) {
    CALayer *cur = layer;
    for (int steps = 0; cur && steps < 6; cur = cur.superlayer, steps++) {
        NISpotWeakLayerBox *box = objc_getAssociatedObject(cur, kSpotMaskOwnerKey);
        if (box && box->layer.mask == cur) return box->layer;
    }
    return nil;
}

static void recordMaskOwner(CALayer *maskLayer, CALayer *owner) {
    if (!maskLayer || !owner || maskLayer.modelLayer != maskLayer) return;
    NISpotWeakLayerBox *box = objc_getAssociatedObject(maskLayer, kSpotMaskOwnerKey);
    if (!box || box->layer != owner) {
        box = [NISpotWeakLayerBox new];
        box->layer = owner;
        objc_setAssociatedObject(maskLayer, kSpotMaskOwnerKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void bindSpotlightModifier(CALayer *layer, id modifier) {
    NISpotPMBinding *binding = objc_getAssociatedObject(modifier, kSpotPMBindKey);
    if (binding && binding->layer == layer) return;
    binding = [NISpotPMBinding new];
    binding->layer = layer;
    objc_setAssociatedObject(modifier, kSpotPMBindKey, binding, OBJC_ASSOCIATION_RETAIN);
}

static NSArray *presentationModifiersForLayer(CALayer *layer) {
    if (!layer || !selPresentationModifiers || ![layer respondsToSelector:selPresentationModifiers])
        return nil;
    NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:selPresentationModifiers];
    return getMods ? getMods(layer, selPresentationModifiers) : nil;
}

static BOOL isSpotGeomPMKeyPath(NSString *kp) {
    if (!kp) return NO;
    return [kp isEqualToString:@"bounds"] ||
           [kp isEqualToString:@"bounds.origin"] ||
           [kp isEqualToString:@"bounds.origin.x"] ||
           [kp isEqualToString:@"bounds.origin.y"] ||
           [kp isEqualToString:@"bounds.size"] ||
           [kp isEqualToString:@"bounds.size.width"] ||
           [kp isEqualToString:@"bounds.size.height"] ||
           [kp isEqualToString:@"position"] ||
           [kp isEqualToString:@"position.x"] ||
           [kp isEqualToString:@"position.y"] ||
           [kp isEqualToString:@"transform"] ||
           [kp isEqualToString:@"transform.scale"] ||
           [kp isEqualToString:@"transform.scale.x"] ||
           [kp isEqualToString:@"transform.scale.y"] ||
           [kp isEqualToString:@"transform.translation"] ||
           [kp isEqualToString:@"transform.translation.x"] ||
           [kp isEqualToString:@"transform.translation.y"];
}

static BOOL applySpotPMValueToGeom(NSString *kp, id val, BOOL additive,
                                   NISpotLayerGeom *g) {
    if (!kp || !val || !g) return NO;
    if ([kp isEqualToString:@"bounds"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGRect)) == 0 || strcmp(t, @encode(NSRect)) == 0)) {
            CGRect r = CGRectZero;
            [(NSValue *)val getValue:&r size:sizeof(r)];
            if (additive) {
                g->bounds.origin.x += r.origin.x;
                g->bounds.origin.y += r.origin.y;
                g->bounds.size.width += r.size.width;
                g->bounds.size.height += r.size.height;
            } else {
                g->bounds = r;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.origin"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGPoint pt = CGPointZero;
            [(NSValue *)val getValue:&pt size:sizeof(pt)];
            if (additive) {
                g->bounds.origin.x += pt.x;
                g->bounds.origin.y += pt.y;
            } else {
                g->bounds.origin = pt;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.origin.x"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->bounds.origin.x = additive ? (g->bounds.origin.x + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"bounds.origin.y"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->bounds.origin.y = additive ? (g->bounds.origin.y + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"bounds.size"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGSize)) == 0 || strcmp(t, @encode(NSSize)) == 0)) {
            CGSize s = CGSizeZero;
            [(NSValue *)val getValue:&s size:sizeof(s)];
            if (additive) {
                g->bounds.size.width += s.width;
                g->bounds.size.height += s.height;
            } else {
                g->bounds.size = s;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.size.width"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->bounds.size.width = additive ? (g->bounds.size.width + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"bounds.size.height"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->bounds.size.height = additive ? (g->bounds.size.height + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"position"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGPoint pt = CGPointZero;
            [(NSValue *)val getValue:&pt size:sizeof(pt)];
            if (additive) {
                g->position.x += pt.x;
                g->position.y += pt.y;
            } else {
                g->position = pt;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"position.x"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->position.x = additive ? (g->position.x + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"position.y"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->position.y = additive ? (g->position.y + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"transform"] && [val isKindOfClass:[NSValue class]]) {
        NSUInteger sz = 0;
        NSGetSizeAndAlignment([(NSValue *)val objCType], &sz, NULL);
        if (sz == sizeof(CATransform3D)) {
            CATransform3D tr = CATransform3DIdentity;
            [(NSValue *)val getValue:&tr size:sizeof(tr)];
            g->transform = additive ? CATransform3DConcat(tr, g->transform) : tr;
            return YES;
        }
    } else if ([kp isEqualToString:@"transform.scale"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        if (additive) {
            g->transform.m11 += d;
            g->transform.m22 += d;
        } else {
            g->transform.m11 = d;
            g->transform.m22 = d;
        }
        return YES;
    } else if ([kp isEqualToString:@"transform.scale.x"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->transform.m11 = additive ? (g->transform.m11 + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"transform.scale.y"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->transform.m22 = additive ? (g->transform.m22 + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"transform.translation"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGSize)) == 0 || strcmp(t, @encode(NSSize)) == 0 ||
                  strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGSize s = CGSizeZero;
            [(NSValue *)val getValue:&s size:sizeof(s)];
            if (additive) {
                g->transform.m41 += s.width;
                g->transform.m42 += s.height;
            } else {
                g->transform.m41 = s.width;
                g->transform.m42 = s.height;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"transform.translation.x"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->transform.m41 = additive ? (g->transform.m41 + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"transform.translation.y"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->transform.m42 = additive ? (g->transform.m42 + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"cornerRadius"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat d = [(NSNumber *)val doubleValue];
        g->cornerRadius = additive ? (g->cornerRadius + d) : d;
        return YES;
    } else if ([kp isEqualToString:@"cornerRadii"]) {
        NICACornerRadii r;
        if (extractCornerRadii(val, &r)) {
            CGFloat br = bottomRadiusFromRadii(r);
            g->cornerRadius = additive ? (g->cornerRadius + br) : br;
            return YES;
        }
    } else if ([kp isEqualToString:@"opacity"] && [val isKindOfClass:[NSNumber class]]) {
        float d = [(NSNumber *)val floatValue];
        g->opacity = additive ? (g->opacity + d) : d;
        return YES;
    }
    return NO;
}

static NISpotLayerGeom effectiveSingleLayerGeom(CALayer *layer, NISpotLayerState *st,
                                                id updatedPM, id updatedVal) {
    NISpotLayerGeom g = {
        .bounds = layer ? layer.bounds : CGRectZero,
        .position = layer ? layer.position : CGPointZero,
        .transform = layer ? layer.transform : CATransform3DIdentity,
        .cornerRadius = 0.0,
        .opacity = layer ? layer.opacity : 0.0f,
    };

    if (st && st->hadCustomRadii && !isZeroRadii(st->origRadii))
        g.cornerRadius = bottomRadiusFromRadii(st->origRadii);
    else if (layer)
        g.cornerRadius = layer.cornerRadius;

    NSArray *mods = presentationModifiersForLayer(layer);
    for (id modifier in mods) {
        id<NISpotPM> pm = (id<NISpotPM>)modifier;
        if ([pm additive]) continue;
        if (st && modifier == st->companionRadiiPM) continue;
        id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
        applySpotPMValueToGeom([pm keyPath], val, NO, &g);
    }
    for (id modifier in mods) {
        id<NISpotPM> pm = (id<NISpotPM>)modifier;
        if (![pm additive]) continue;
        if (st && modifier == st->companionRadiiPM) continue;
        id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
        applySpotPMValueToGeom([pm keyPath], val, YES, &g);
    }

    if (g.bounds.size.width < 0.0) g.bounds.size.width = 0.0;
    if (g.bounds.size.height < 0.0) g.bounds.size.height = 0.0;
    if (g.cornerRadius < 0.0) g.cornerRadius = 0.0;
    if (g.opacity < 0.0f) g.opacity = 0.0f;
    if (g.opacity > 1.0f) g.opacity = 1.0f;
    return g;
}

static float effectiveSingleLayerOpacity(CALayer *layer, id updatedPM, id updatedVal) {
    if (!layer || layer.hidden) return 0.0f;
    float op = layer.opacity;
    NSArray *mods = presentationModifiersForLayer(layer);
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

static CGRect mapRectToSuperlayer(CGRect r, CALayer *cur, const NISpotLayerGeom *g) {
    if (!cur || !g || CGRectIsNull(r)) return CGRectNull;
    CGRect b = g->bounds;
    CGPoint ap = cur.anchorPoint;
    CGPoint pos = g->position;
    CATransform3D t = g->transform;
    CGFloat ax = b.origin.x + b.size.width * ap.x;
    CGFloat ay = b.origin.y + b.size.height * ap.y;
    BOOL flipLocalY = cur.isGeometryFlipped;

    CGPoint pts[4] = {
        CGPointMake(CGRectGetMinX(r), CGRectGetMinY(r)),
        CGPointMake(CGRectGetMaxX(r), CGRectGetMinY(r)),
        CGPointMake(CGRectGetMaxX(r), CGRectGetMaxY(r)),
        CGPointMake(CGRectGetMinX(r), CGRectGetMaxY(r)),
    };
    CGFloat minX = CGFLOAT_MAX, minY = CGFLOAT_MAX;
    CGFloat maxX = -CGFLOAT_MAX, maxY = -CGFLOAT_MAX;
    for (int i = 0; i < 4; i++) {
        CGFloat px = pts[i].x;
        CGFloat py = flipLocalY ? (2.0 * b.origin.y + b.size.height - pts[i].y) : pts[i].y;
        CGFloat dx = px - ax;
        CGFloat dy = py - ay;
        CGFloat sx = t.m11 * dx + t.m21 * dy + t.m41 + pos.x;
        CGFloat sy = t.m12 * dx + t.m22 * dy + t.m42 + pos.y;
        if (sx < minX) minX = sx;
        if (sy < minY) minY = sy;
        if (sx > maxX) maxX = sx;
        if (sy > maxY) maxY = sy;
    }
    if (!isfinite(minX) || !isfinite(minY) || !isfinite(maxX) || !isfinite(maxY))
        return CGRectNull;
    return CGRectMake(minX, minY, fmax(0.0, maxX - minX), fmax(0.0, maxY - minY));
}

static BOOL layerChainHasGeomPM(CALayer *fromLayer, CALayer *toLayer) {
    int steps = 0;
    for (CALayer *cur = fromLayer; cur && cur != toLayer && steps < 48; cur = cur.superlayer, steps++) {
        NSArray *mods = presentationModifiersForLayer(cur);
        for (id modifier in mods) {
            if (isSpotGeomPMKeyPath([(id<NISpotPM>)modifier keyPath]))
                return YES;
        }
    }
    return NO;
}

static CGRect convertRectThroughAncestors(CGRect localRect, CALayer *fromLayer, CALayer *toLayer,
                                          const NISpotLayerGeom *overrideFromGeom,
                                          id updatedPM, id updatedVal) {
    if (!fromLayer || !toLayer) return CGRectNull;
    if (fromLayer == toLayer) return localRect;

    BOOL hasOverride = (overrideFromGeom != NULL) || layerChainHasGeomPM(fromLayer, toLayer);
    if (!hasOverride)
        return [fromLayer convertRect:localRect toLayer:toLayer];

    CGRect curRect = localRect;
    CALayer *cur = fromLayer;
    int steps = 0;
    while (cur && cur != toLayer && steps < 48) {
        NISpotLayerGeom g = (cur == fromLayer && overrideFromGeom)
            ? *overrideFromGeom
            : effectiveSingleLayerGeom(cur, nil, updatedPM, updatedVal);
        curRect = mapRectToSuperlayer(curRect, cur, &g);
        if (CGRectIsNull(curRect)) return CGRectNull;
        cur = cur.superlayer;
        steps++;
    }
    if (cur == toLayer) return curRect;
    // Fallback if `toLayer` was not an ancestor of `fromLayer`.
    return [fromLayer convertRect:localRect toLayer:toLayer];
}

// Intersects `rectInTarget` with any `masksToBounds` bounds and `.mask` frames on
// ancestors strictly between `source` and `targetLayer` so oversized black fills that
// rely on a parent mask never project ears outside their visible clipped silhouette.
static CGRect clipRectByAncestors(CGRect rectInTarget, CALayer *source, CALayer *targetLayer,
                                  BOOL usePresentation, id updatedPM, id updatedVal,
                                  BOOL *outWasClipped) {
    if (outWasClipped) *outWasClipped = NO;
    if (!source || !targetLayer || CGRectIsNull(rectInTarget) || CGRectIsEmpty(rectInTarget))
        return rectInTarget;

    CGRect result = rectInTarget;
    BOOL clippedAny = NO;
    CALayer *evalTarget = usePresentation ? (targetLayer.presentationLayer ?: targetLayer) : targetLayer;
    int steps = 0;

    for (CALayer *cur = source.superlayer; cur && cur != targetLayer && steps < 48; cur = cur.superlayer, steps++) {
        CALayer *evalCur = usePresentation ? (cur.presentationLayer ?: cur) : cur;
        if (!evalCur) continue;

        if (evalCur.masksToBounds) {
            CGRect cb = usePresentation ? evalCur.bounds
                                        : effectiveSingleLayerGeom(cur, nil, updatedPM, updatedVal).bounds;
            if (isfinite(cb.origin.x) && isfinite(cb.origin.y) && cb.size.width > 0.0 && cb.size.height > 0.0) {
                CGRect clipInTarget = usePresentation
                    ? [evalCur convertRect:cb toLayer:evalTarget]
                    : convertRectThroughAncestors(cb, cur, targetLayer, NULL, updatedPM, updatedVal);
                if (!CGRectIsNull(clipInTarget) && isfinite(clipInTarget.origin.x) && isfinite(clipInTarget.origin.y)) {
                    CGRect inter = CGRectIntersection(result, clipInTarget);
                    if (CGRectIsNull(inter) || CGRectIsEmpty(inter)) {
                        if (outWasClipped) *outWasClipped = YES;
                        return CGRectZero;
                    }
                    if (fabs(inter.origin.x - result.origin.x) > 0.25 ||
                        fabs(inter.origin.y - result.origin.y) > 0.25 ||
                        fabs(inter.size.width - result.size.width) > 0.25 ||
                        fabs(inter.size.height - result.size.height) > 0.25) {
                        clippedAny = YES;
                    }
                    result = inter;
                }
            }
        }

        CALayer *maskLayer = evalCur.mask;
        if (maskLayer) {
            if (!usePresentation && cur.mask)
                recordMaskOwner(cur.mask, cur);
            CGRect mf = CGRectZero;
            if (usePresentation) {
                mf = maskLayer.frame;
            } else {
                NISpotLayerGeom mg = effectiveSingleLayerGeom(cur.mask, nil, updatedPM, updatedVal);
                mf = mapRectToSuperlayer(mg.bounds, cur.mask, &mg);
            }
            if (CGRectIsNull(mf) || !isfinite(mf.origin.x) || !isfinite(mf.origin.y) ||
                mf.size.width <= 0.0 || mf.size.height <= 0.0) {
                mf = usePresentation ? evalCur.bounds
                                     : effectiveSingleLayerGeom(cur, nil, updatedPM, updatedVal).bounds;
            }
            if (!CGRectIsNull(mf) && isfinite(mf.origin.x) && isfinite(mf.origin.y) &&
                mf.size.width > 0.0 && mf.size.height > 0.0) {
                CGRect clipInTarget = usePresentation
                    ? [evalCur convertRect:mf toLayer:evalTarget]
                    : convertRectThroughAncestors(mf, cur, targetLayer, NULL, updatedPM, updatedVal);
                if (!CGRectIsNull(clipInTarget) && isfinite(clipInTarget.origin.x) && isfinite(clipInTarget.origin.y)) {
                    CGRect inter = CGRectIntersection(result, clipInTarget);
                    if (CGRectIsNull(inter) || CGRectIsEmpty(inter)) {
                        if (outWasClipped) *outWasClipped = YES;
                        return CGRectZero;
                    }
                    if (fabs(inter.origin.x - result.origin.x) > 0.25 ||
                        fabs(inter.origin.y - result.origin.y) > 0.25 ||
                        fabs(inter.size.width - result.size.width) > 0.25 ||
                        fabs(inter.size.height - result.size.height) > 0.25) {
                        clippedAny = YES;
                    }
                    result = inter;
                }
            }
        }
    }

    if (outWasClipped) *outWasClipped = clippedAny;
    return result;
}

static void projectSpotlightGeometryToHost(CALayer *sdfLayer, CALayer *host,
                                           const NISpotLayerGeom *overrideGeom,
                                           id updatedPM, id updatedVal,
                                           CGPoint *outOriginInHost,
                                           CGFloat *outHostW, CGFloat *outHostH,
                                           CGFloat *outHostCR, BOOL *outWasClipped) {
    if (outWasClipped) *outWasClipped = NO;
    NISpotLayerGeom g = overrideGeom
        ? *overrideGeom
        : effectiveSingleLayerGeom(sdfLayer, stateForLayer(sdfLayer, NO), updatedPM, updatedVal);
    CGRect effBounds = g.bounds;
    CGFloat effCR = g.cornerRadius;

    CGRect rectInHost = convertRectThroughAncestors(effBounds, sdfLayer, host, &g, updatedPM, updatedVal);
    BOOL valid = !CGRectIsNull(rectInHost) &&
                 isfinite(rectInHost.origin.x) && isfinite(rectInHost.origin.y) &&
                 isfinite(rectInHost.size.width) && isfinite(rectInHost.size.height) &&
                 rectInHost.size.width > 0.0 && rectInHost.size.height > 0.0;
    if (!valid) {
        CGPoint pt = [sdfLayer convertPoint:CGPointZero toLayer:host];
        if (!isfinite(pt.x) || !isfinite(pt.y)) pt = CGPointZero;
        if (outOriginInHost) *outOriginInHost = pt;
        if (outHostW) *outHostW = effBounds.size.width;
        if (outHostH) *outHostH = effBounds.size.height;
        if (outHostCR) *outHostCR = effCR;
        return;
    }

    CGFloat sx = (effBounds.size.width > 0.001) ? (rectInHost.size.width / effBounds.size.width) : 1.0;
    CGFloat sy = (effBounds.size.height > 0.001) ? (rectInHost.size.height / effBounds.size.height) : 1.0;
    BOOL wasClipped = NO;
    CGRect clipped = clipRectByAncestors(rectInHost, sdfLayer, host, NO, updatedPM, updatedVal, &wasClipped);
    if (outWasClipped) *outWasClipped = wasClipped;

    if (outOriginInHost) *outOriginInHost = clipped.origin;
    if (outHostW) *outHostW = fmax(0.0, clipped.size.width);
    if (outHostH) *outHostH = fmax(0.0, clipped.size.height);
    if (outHostCR) *outHostCR = fmax(0.0, effCR * fmin(sx, sy));
}

static BOOL computeAttachmentFromRootRect(NSWindow *win, NSView *rootView, CALayer *rootLayer,
                                          CGRect rectInRoot, NISpotAttachmentMetrics *outMetrics) {
    if (!win || !rootView || !rootLayer) return NO;
    if (CGRectIsNull(rectInRoot) || !isfinite(rectInRoot.origin.x) || !isfinite(rectInRoot.origin.y) ||
        !isfinite(rectInRoot.size.width) || !isfinite(rectInRoot.size.height) ||
        rectInRoot.size.width < 150.0 || rectInRoot.size.height < 24.0)
        return NO;

    NSScreen *screen = screenForWindow(win);
    if (!screen) return NO;
    CGFloat screenTop = NSMaxY(screen.frame);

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

static BOOL measureLayerTopBezelAttachmentWithPM(CALayer *layer, id updatedPM, id updatedVal,
                                                 NISpotAttachmentMetrics *outMetrics) {
    if (!layer) return NO;
    NISpotLayerGeom g = effectiveSingleLayerGeom(layer, nil, updatedPM, updatedVal);
    if (g.bounds.size.width < 150.0 || g.bounds.size.height < 24.0) return NO;

    NSView *rootView = nil;
    CALayer *rootLayer = nil;
    NSWindow *win = hostingWindowForLayer(layer, &rootView, &rootLayer);
    if (!isFluidWindow(win) || !rootView || !rootLayer) return NO;

    CGRect rectInRoot = convertRectThroughAncestors(g.bounds, layer, rootLayer, &g, updatedPM, updatedVal);
    rectInRoot = clipRectByAncestors(rectInRoot, layer, rootLayer, NO, updatedPM, updatedVal, NULL);
    return computeAttachmentFromRootRect(win, rootView, rootLayer, rectInRoot, outMetrics);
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

    // Draw in local coordinates with the origin at the bezel and +x pointing
    // into the pill. Siri's pulsing glass can extend past its black backing.
    // Bridge that inset only at the top, leaving the waveform and text clear.
    CGMutablePathRef p = CGPathCreateMutable();
    const CGFloat k = 0.5522847498307936;
    CGFloat top = flipped ? -distFromScreenTop : h + distFromScreenTop;
    for (int side = 0; side < 2; ++side) {
        CGFloat r = fmax(0.0, side ? rightR : leftR);
        CGFloat inset = fmin(kSpotJoinInset, r * 0.5);
        CGAffineTransform t = CGAffineTransformMake(side ? -1 : 1, 0, 0, flipped ? 1 : -1,
                                                     side ? w : 0, top);
        // Keep the same path topology even at radius zero for CA interpolation.
        CGPathMoveToPoint(p, &t, -r, -kSpotTopBleed);
        CGPathAddLineToPoint(p, &t, inset, -kSpotTopBleed);
        CGPathAddLineToPoint(p, &t, inset, 0);
        CGPathAddCurveToPoint(p, &t, inset, r * 0.2, 0, r * 0.35, 0, r * 0.6);
        CGPathAddLineToPoint(p, &t, 0, r);
        CGPathAddCurveToPoint(p, &t, 0, r - k * r, -r + k * r, 0, -r, 0);
        CGPathCloseSubpath(p);
    }
    return p;
}

static void removeSpotlightEarSyncAnimations(CALayer *earLayer) {
    if (!earLayer) return;
    NSArray<NSString *> *keys = [earLayer.animationKeys copy];
    for (NSString *k in keys) {
        if ([k hasPrefix:@"LarpNotchEarSync"])
            [earLayer removeAnimationForKey:k];
    }
}

static BOOL isSpotSyncGeometryKeyPath(NSString *kp) {
    if (!kp) return NO;
    return [kp isEqualToString:@"bounds"] ||
           [kp hasPrefix:@"bounds."] ||
           [kp isEqualToString:@"position"] ||
           [kp hasPrefix:@"position."] ||
           [kp isEqualToString:@"transform"] ||
           [kp hasPrefix:@"transform."] ||
           [kp isEqualToString:@"sublayerTransform"] ||
           [kp hasPrefix:@"sublayerTransform."] ||
           [kp isEqualToString:@"cornerRadius"] ||
           [kp isEqualToString:@"cornerRadii"];
}

static BOOL isSpotSyncAnyKeyPath(NSString *kp) {
    return isSpotSyncGeometryKeyPath(kp) || (kp && [kp isEqualToString:@"opacity"]);
}

static BOOL animationHasSyncKeyPath(CAAnimation *anim, BOOL includeOpacity) {
    if ([anim isKindOfClass:CAAnimationGroup.class]) {
        for (CAAnimation *child in ((CAAnimationGroup *)anim).animations)
            if (animationHasSyncKeyPath(child, includeOpacity)) return YES;
    }
    if (![anim isKindOfClass:CAPropertyAnimation.class]) return NO;
    NSString *kp = ((CAPropertyAnimation *)anim).keyPath;
    return includeOpacity ? isSpotSyncAnyKeyPath(kp) : isSpotSyncGeometryKeyPath(kp);
}

static BOOL layerHasActiveSyncAnimation(CALayer *layer, BOOL includeOpacity) {
    if (!layer) return NO;
    NSArray<NSString *> *keys = [layer.animationKeys copy];
    for (NSString *k in keys) {
        if ([k isEqualToString:@"LarpNotchCornerRadiiSync"] || [k hasPrefix:@"LarpNotchEarSync"])
            continue;
        CAAnimation *a = [layer animationForKey:k];
        if (animationHasSyncKeyPath(a, includeOpacity))
            return YES;
    }
    return NO;
}

static BOOL layerChainHasActiveSyncAnimation(CALayer *source, CALayer *stopInclusive) {
    if (!source) return NO;
    int steps = 0;
    for (CALayer *cur = source; cur && steps < 48; cur = cur.superlayer, steps++) {
        if (layerHasActiveSyncAnimation(cur, YES))
            return YES;
        if (cur.mask && layerHasActiveSyncAnimation(cur.mask, NO))
            return YES;
        if (cur == stopInclusive)
            break;
    }
    return NO;
}

static void stopSpotlightDisplayLink(NISpotWindowEarState *ws) {
    if (!ws || !ws->displayLink) return;
    [ws->displayLink invalidate];
    ws->displayLink = nil;
}

static void startSpotlightDisplayLink(NISpotWindowEarState *ws, NSWindow *win) {
    if (!ws || !win) return;
    ws->window = win;
    if (ws->earLayer) {
        BOOL prev = inSpotUpdate;
        inSpotUpdate = YES;
        removeSpotlightEarSyncAnimations(ws->earLayer);
        inSpotUpdate = prev;
    }
    if (ws->displayLink) return;
    if (@available(macOS 14.0, *)) {
        NISpotDisplayLinkProxy *proxy = [NISpotDisplayLinkProxy new];
        proxy->state = ws;
        CADisplayLink *link = [win displayLinkWithTarget:proxy selector:@selector(tick:)];
        if (!link) {
            NSScreen *scr = screenForWindow(win);
            if (scr) link = [scr displayLinkWithTarget:proxy selector:@selector(tick:)];
        }
        if (link) {
            ws->displayLink = link;
            [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        }
    }
}

static void hideWindowSpotlightEars(NISpotWindowEarState *ws, BOOL resetGlass) {
    if (!ws) return;
    stopSpotlightDisplayLink(ws);
    ws->earSource = nil;
    if (resetGlass) {
        ws->earWidth = 0.0;
    }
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

// Both model updates and display-link samples use the same geometry cache.
// Call with inSpotUpdate set so the overlay cannot trigger another traversal.
static void drawSpotlightEars(NISpotWindowEarState *ws, NISpotEarCandidate best, float relOpacity) {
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

}

static void syncSpotlightEarsFromPresentation(NISpotWindowEarState *ws) {
    if (!ws || inSpotUpdate) return;
    NSWindow *win = ws->window;
    CALayer *source = ws->earSource;
    CALayer *host = ws->earHost;
    if (!spotlightSquareEnabled || !win || !ws->earLayer || !source || !host) {
        hideWindowSpotlightEars(ws, YES);
        return;
    }

    NSView *rootView = nil;
    CALayer *rootLayer = nil;
    if (hostingWindowForLayer(source, &rootView, &rootLayer) != win || !rootView || !rootLayer) {
        hideWindowSpotlightEars(ws, YES);
        return;
    }

    if (!layerChainHasActiveSyncAnimation(source, rootLayer)) {
        stopSpotlightDisplayLink(ws);
        syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
        return;
    }

    CALayer *presSource = source.presentationLayer;
    CALayer *presHost = host.presentationLayer;
    CALayer *presRoot = rootLayer.presentationLayer;
    if (!presSource || !presHost || !presRoot)
        return;

    CGRect presBounds = presSource.bounds;
    if (!isfinite(presBounds.size.width) || !isfinite(presBounds.size.height) ||
        presBounds.size.width <= 0.0 || presBounds.size.height <= 0.0)
        return;

    CGRect rectInHost = [presSource convertRect:presBounds toLayer:presHost];
    CGRect rectInRoot = [presSource convertRect:presBounds toLayer:presRoot];
    if (CGRectIsNull(rectInHost) || CGRectIsNull(rectInRoot) ||
        !isfinite(rectInHost.origin.x) || !isfinite(rectInHost.origin.y) ||
        !isfinite(rectInHost.size.width) || !isfinite(rectInHost.size.height))
        return;

    CGFloat sx = (presBounds.size.width > 0.001) ? (rectInHost.size.width / presBounds.size.width) : 1.0;
    CGFloat sy = (presBounds.size.height > 0.001) ? (rectInHost.size.height / presBounds.size.height) : 1.0;

    BOOL wasClipped = NO;
    CGRect clippedHost = clipRectByAncestors(rectInHost, source, host, YES, nil, nil, &wasClipped);
    CGRect clippedRoot = clipRectByAncestors(rectInRoot, source, rootLayer, YES, nil, nil, NULL);

    NISpotAttachmentMetrics m = {0};
    BOOL attached = computeAttachmentFromRootRect(win, rootView, rootLayer, clippedRoot, &m);

    CGFloat presCR = presSource.cornerRadius;
    if (origGetCornerRadii) {
        NICACornerRadii rr = origGetCornerRadii(presSource, selCornerRadii);
        if (!isZeroRadii(rr))
            presCR = bottomRadiusFromRadii(rr);
    }
    CGFloat hostCR = fmax(0.0, presCR * fmin(sx, sy));
    if (((wasClipped && !isSDFElementLayer(source)) || hostCR <= 0.0) && ws->earCR > 0.0)
        hostCR = ws->earCR;

    float relOpacity = 1.0f;
    int steps = 0;
    for (CALayer *cur = source; cur && cur != host && steps < 48; cur = cur.superlayer, steps++) {
        CALayer *pc = cur.presentationLayer ?: cur;
        if (pc.hidden) { relOpacity = 0.0f; break; }
        relOpacity *= pc.opacity;
        if (relOpacity <= 0.001f) { relOpacity = 0.0f; break; }
    }

    BOOL flipped = isSpotlightLayerFlipped(host);
    CGFloat hostW = fmax(0.0, clippedHost.size.width);
    CGFloat hostH = fmax(0.0, clippedHost.size.height);
    CGFloat leftR = 0.0, rightR = 0.0;
    if (attached && hostW >= 150.0 && hostH >= 24.0 && relOpacity > 0.001f) {
        computeSpotlightEarRadii(win, hostW, hostH, hostCR,
                                 m.distFromScreenTop, m.leftMargin, m.rightMargin,
                                 flipped, &leftR, &rightR);
    }

    BOOL prev = inSpotUpdate;
    inSpotUpdate = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (!attached || hostW < 150.0 || hostH < 24.0 || (leftR <= 0.01 && rightR <= 0.01) || relOpacity <= 0.001f) {
        if (origSetHidden)
            origSetHidden(ws->earLayer, @selector(setHidden:), YES);
        else
            ws->earLayer.hidden = YES;
    } else {
        if (isSDFElementLayer(source)) {
            ws->glassLeftMargin = m.leftMargin;
            ws->glassRightMargin = m.rightMargin;
        }
        NISpotEarCandidate sample = {
            .metrics = m, .flipped = flipped, .originInHost = clippedHost.origin,
            .hostW = hostW, .hostH = hostH, .hostCR = hostCR,
            .leftR = leftR, .rightR = rightR,
        };
        drawSpotlightEars(ws, sample, relOpacity);
    }

    [CATransaction commit];
    inSpotUpdate = prev;
}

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

static void syncPrimarySpotlightEarsForWindow(NSWindow *win, CALayer *updatedSource,
                                              id updatedPM, id updatedVal) {
    if (!isFluidWindow(win)) return;
    NISpotWindowEarState *existingWS = windowEarStateForWindow(win, NO);
    if (!spotlightSquareEnabled) {
        hideWindowSpotlightEars(existingWS, YES);
        return;
    }

    NSMutableArray<CALayer *> *candidates = [NSMutableArray array];
    if (trackedLayers) {
        for (CALayer *layer in [trackedLayers allObjects]) {
            if (isEarSourceLayer(layer))
                [candidates addObject:layer];
        }
    }
    if (updatedSource && isEarSourceLayer(updatedSource) && ![candidates containsObject:updatedSource])
        [candidates addObject:updatedSource];

    CALayer *currentPrimary = existingWS ? existingWS->earSource : nil;

    NISpotEarCandidate best = {0}, backing = {0};
    BOOL hasOpaquePrimaryGlass = NO;
    for (CALayer *source in candidates) {
        BOOL isBacking = !isSDFElementLayer(source);
        // Do not originate a new overlay from an unrelated black rectangle.
        if (isBacking && (!existingWS || existingWS->earWidth <= 0)) continue;
        NISpotSDFRole role = isBacking ? NISpotSDFRolePrimary : sdfRoleForElementLayer(source);
        if (role == NISpotSDFRoleShadow) continue;

        NISpotAttachmentMetrics m = {0};
        if (!measureLayerTopBezelAttachmentWithPM(source, updatedPM, updatedVal, &m) || m.window != win)
            continue;

        // Compare both edges with the last glass frame. The recording dot
        // can make the window asymmetric, and unrelated dark chips can be centered.
        if (isBacking && (fabs(m.leftMargin - existingWS->glassLeftMargin) > kSpotJoinInset ||
                          fabs(m.rightMargin - existingWS->glassRightMargin) > kSpotJoinInset))
            continue;
        float fullOpacity = effectiveLayerChainOpacity(source, nil, updatedPM, updatedVal);
        if (fullOpacity <= 0.001f) continue;

        NISpotLayerState *st = stateForLayer(source, NO);
        NISpotLayerGeom effGeom = effectiveSingleLayerGeom(source, st, updatedPM, updatedVal);

        CALayer *host = earHostForSource(source);
        if (!host) continue;

        CGPoint originInHost = CGPointZero;
        CGFloat hostW = 0.0, hostH = 0.0, hostCR = 0.0;
        BOOL wasClipped = NO;
        projectSpotlightGeometryToHost(source, host, &effGeom, updatedPM, updatedVal,
                                       &originInHost, &hostW, &hostH, &hostCR, &wasClipped);
        if (hostW < 150.0 || hostH < 24.0) continue;

        BOOL isFlush = (m.distFromScreenTop >= -3.0 && m.distFromScreenTop <= 6.0);
        BOOL isOpaque = (fullOpacity >= 0.95f);
        // Record an opaque flush primary glass even when it sits collapsed inside the
        // hardware notch (ear scale == 0), so oversized backing fills cannot steal ears.
        if (!isBacking && role == NISpotSDFRolePrimary && isFlush && isOpaque)
            hasOpaquePrimaryGlass = YES;

        // SwiftUI can briefly reset the radius while replacing the bar, and a parent-masked
        // backing fill has an inflated unclipped radius (e.g. cr + 8 pt). Reuse the glass curve.
        if (existingWS && existingWS->earCR > 0.0 &&
            ((isBacking && wasClipped) || (hostCR <= 0.0 && (isBacking || source == currentPrimary)))) {
            hostCR = existingWS->earCR;
        }
        BOOL flipped = isSpotlightLayerFlipped(host);
        CGFloat leftR = 0.0, rightR = 0.0;
        computeSpotlightEarRadii(win, hostW, hostH, hostCR,
                                 m.distFromScreenTop, m.leftMargin, m.rightMargin,
                                 flipped, &leftR, &rightR);
        if (leftR <= 0.01 && rightR <= 0.01) continue;

        NISpotEarCandidate cand = {
            .layer = source,
            .host = host,
            .metrics = m,
            .role = role,
            .isFlush = isFlush,
            .isOpaque = isOpaque,
            .flipped = flipped,
            .originInHost = originInHost,
            .hostW = hostW,
            .hostH = hostH,
            .hostCR = hostCR,
            .leftR = leftR,
            .rightR = rightR,
            .fullOpacity = fullOpacity,
        };
        NISpotEarCandidate *winner = isBacking ? &backing : &best;
        if (candidateBeatsBest(&cand, winner, currentPrimary))
            *winner = cand;
    }

    // Rank the two groups separately so enumeration order cannot change
    // which layer wins while a glow, glass and solid fill coexist.
    BOOL useBacking = !hasOpaquePrimaryGlass && !best.isOpaque && backing.fullOpacity > best.fullOpacity;
    if (useBacking) best = backing;

    if (!best.layer || !best.host) {
        hideWindowSpotlightEars(existingWS, hasOpaquePrimaryGlass);
        return;
    }

    NISpotWindowEarState *ws = existingWS ?: windowEarStateForWindow(win, YES);
    ws->window = win;
    if (!useBacking) {
        ws->glassLeftMargin = best.metrics.leftMargin;
        ws->glassRightMargin = best.metrics.rightMargin;
    }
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

    BOOL sourceChanged = (ws->earSource != best.layer);
    if (sourceChanged) {
        [ws->earLayer removeAllAnimations];
        ws->earSource = best.layer;
        // SwiftUI can install modifiers before the bar is attached to a window.
        for (CALayer *cur = best.layer; cur; cur = cur.superlayer) {
            for (id<NISpotPM> pm in presentationModifiersForLayer(cur)) {
                NSString *kp = pm.keyPath;
                if (isSpotGeomPMKeyPath(kp) || [kp isEqual:@"opacity"])
                    bindSpotlightModifier(cur, pm);
            }
        }
    }
    BOOL hostChanged = (ws->earHost != best.host);
    if (hostChanged) {
        if (ws->earHost)
            objc_setAssociatedObject(ws->earHost, kSpotEarHostWindowKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        ws->earHost = best.host;
        NISpotWeakWindowBox *box = [NISpotWeakWindowBox new];
        box->window = win;
        objc_setAssociatedObject(best.host, kSpotEarHostWindowKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (ws->earLayer.superlayer != best.host) {
        if (origAddSublayer)
            origAddSublayer(best.host, @selector(addSublayer:), ws->earLayer);
        else
            [best.host addSublayer:ws->earLayer];
    }

    CALayer *rootLayer = nil;
    hostingWindowForLayer(best.layer, NULL, &rootLayer);
    BOOL chainAnimating = layerChainHasActiveSyncAnimation(best.layer, rootLayer);

    // If the display link is actively tracking live presentationLayer frames for this
    // same source/host, avoid snapping the ear path to the final model target mid-flight.
    if (ws->displayLink && !updatedPM && !sourceChanged && !hostChanged && chainAnimating) {
        if (best.hostCR > 0.0) ws->earCR = best.hostCR;
        inSpotUpdate = prev;
        return;
    }

    if (!chainAnimating) stopSpotlightDisplayLink(ws);
    else if (sourceChanged || hostChanged || updatedPM) startSpotlightDisplayLink(ws, win);
    if (updatedPM || !chainAnimating)
        removeSpotlightEarSyncAnimations(ws->earLayer);

    // Apply only the opacity of layers strictly below `host` so we don't double-multiply
    // opacity that CoreAnimation already inherits from `host` and its ancestors.
    float relOpacity = effectiveLayerChainOpacity(best.layer, best.host, updatedPM, updatedVal);
    drawSpotlightEars(ws, best, relOpacity);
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

    if (!deferEarSync && (wasSquared || isEarSourceLayer(layer))) {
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
        else if (!deferEarSync && isEarSourceLayer(layer) && metrics.window)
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

    if (!deferEarSync && metrics.window)
        syncPrimarySpotlightEarsForWindow(metrics.window, layer, nil, nil);
    if (isSDFElementLayer(layer)) {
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
                if (metrics.window)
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

static void syncIfSpotlightAncestor(CALayer *self) {
    if (inSpotUpdate || !spotlightSquareEnabled || ![NSThread isMainThread] ||
        !trackedLayers.count || self.modelLayer != self) return;
    CALayer *target = maskOwnerForLayer(self) ?: self;
    NSWindow *win = hostingWindowForLayer(target, NULL, NULL);
    if (!isFluidWindow(win)) return;
    // Losing attachment clears the primary. The wrapper can settle back
    // against the bezel without any further change to the glass itself.
    if (isAncestorOfTrackedEarSource(target, win))
        syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
}

static void niSpotSetMask(CALayer *self, SEL cmd, CALayer *mask) {
    origSpotSetMask(self, cmd, mask);
    syncIfSpotlightAncestor(self);
}

static void niSpotSetMasksToBounds(CALayer *self, SEL cmd, BOOL clips) {
    origSpotSetMasksToBounds(self, cmd, clips);
    syncIfSpotlightAncestor(self);
}

static void niSpotSetBounds(CALayer *self, SEL cmd, CGRect bounds) {
    origSetBounds(self, cmd, bounds);
    if (!inSpotUpdate) {
        if (!objc_getAssociatedObject(self, kSpotMaskOwnerKey) &&
            (isCandidateSpotlightTopLayer(self) || stateForLayer(self, NO) != nil))
            applySquaredTopCornersIfAttached(self);
        else
            syncIfSpotlightAncestor(self);
    }
}

static void niSpotSetPosition(CALayer *self, SEL cmd, CGPoint pos) {
    origSetPosition(self, cmd, pos);
    if (!inSpotUpdate) {
        if (!objc_getAssociatedObject(self, kSpotMaskOwnerKey) &&
            (isCandidateSpotlightTopLayer(self) || stateForLayer(self, NO) != nil))
            applySquaredTopCornersIfAttached(self);
        else
            syncIfSpotlightAncestor(self);
    }
}

static void syncSpotlightVisibility(CALayer *layer) {
    if (inSpotUpdate || inSpotVisibility || ![NSThread isMainThread] ||
        !spotlightSquareEnabled || !trackedLayers.count) return;

    inSpotVisibility = YES;
    @try {
        if (layer.modelLayer != layer) return;
        if (stateForLayer(layer, NO) && isEarSourceLayer(layer)) {
            applySquaredTopCornersIfAttached(layer);
            return;
        }

        // An untracked layer matters only if it contains a tracked bar.
        // Walk from known model layers, never from a blinking text cursor.
        for (CALayer *source in trackedLayers.allObjects) {
            if (!isEarSourceLayer(source) || !isAncestorOfLayer(layer, source)) continue;
            NSWindow *win = hostingWindowForLayer(source, NULL, NULL);
            if (isFluidWindow(win)) {
                syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
                break;
            }
        }
    } @finally {
        inSpotVisibility = NO;
    }
}

static void niSpotSetHidden(CALayer *self, SEL cmd, BOOL hidden) {
    origSetHidden(self, cmd, hidden);
    syncSpotlightVisibility(self);
}

static void niSpotSetOpacity(CALayer *self, SEL cmd, float opacity) {
    origSetOpacity(self, cmd, opacity);
    syncSpotlightVisibility(self);
}

static void niSpotSetTransform(CALayer *self, SEL cmd, CATransform3D transform) {
    origSetTransform(self, cmd, transform);
    if (!inSpotUpdate) {
        if (isCandidateSpotlightTopLayer(self) || stateForLayer(self, NO) != nil) {
            applySquaredTopCornersIfAttached(self);
        } else if (maskOwnerForLayer(self) != nil) {
            syncIfSpotlightAncestor(self);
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
            if (ws && (self == ws->earSource ||
                       self == ws->earHost ||
                       self == ws->earLayer ||
                       isSDFElementLayer(self) ||
                       stateForLayer(self, NO) != nil ||
                       (ws->earSource && isAncestorOfLayer(self, ws->earSource)) ||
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
        dst.delegate = nil;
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
        dst.delegate = nil;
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

// A single explicit pulse can run on the compositor with the glass. Express
// both endpoints in the same ear-layer coordinates, including anchor motion.
static CGPathRef createSpotlightEndpoint(NISpotWindowEarState *ws, CALayer *source,
                                           NSString *kp, id value) {
    NISpotLayerGeom g = effectiveSingleLayerGeom(source, stateForLayer(source, NO), nil, nil);
    if (!applySpotPMValueToGeom(kp, value, NO, &g)) return NULL;
    NSView *view = nil;
    CALayer *root = nil;
    NSWindow *win = hostingWindowForLayer(source, &view, &root);
    CALayer *host = ws->earHost;
    if (!win || !root || !host) return NULL;
    CGRect rect = convertRectThroughAncestors(g.bounds, source, root, &g, nil, nil);
    rect = clipRectByAncestors(rect, source, root, NO, nil, nil, NULL);
    NISpotAttachmentMetrics m = {0};
    if (!computeAttachmentFromRootRect(win, view, root, rect, &m)) return NULL;
    CGPoint origin;
    CGFloat w, h, cr, left, right;
    BOOL clipped;
    projectSpotlightGeometryToHost(source, host, &g, nil, nil, &origin, &w, &h, &cr, &clipped);
    if (clipped) return NULL;
    computeSpotlightEarRadii(win, w, h, cr, m.distFromScreenTop, m.leftMargin, m.rightMargin,
                             ws->earFlipped, &left, &right);
    CGPathRef path = createSpotlightEarsPath(w, h, left, right, m.distFromScreenTop, ws->earFlipped);
    if (!path) return NULL;
    CGAffineTransform offset = CGAffineTransformMakeTranslation(origin.x - ws->earOriginInHost.x,
                                                                origin.y - ws->earOriginInHost.y);
    CGPathRef result = CGPathCreateCopyByTransformingPath(path, &offset);
    CGPathRelease(path);
    return result;
}

static BOOL mirrorSpotlightEarAnimation(NISpotWindowEarState *ws, CALayer *source,
                                         CAAnimation *anim, NSString *key) {
    if (![anim isKindOfClass:CABasicAnimation.class] || !key || ws->displayLink) return NO;
    CABasicAnimation *basic = (CABasicAnimation *)anim;
    if (!basic.fromValue || !basic.toValue || basic.isAdditive || basic.isCumulative ||
        !isSpotSyncGeometryKeyPath(basic.keyPath)) return NO;
    CGPathRef from = createSpotlightEndpoint(ws, source, basic.keyPath, basic.fromValue);
    CGPathRef to = createSpotlightEndpoint(ws, source, basic.keyPath, basic.toValue);
    BOOL ok = from && to;
    if (ok) {
        CABasicAnimation *path = [basic copy];
        path.delegate = nil;
        path.keyPath = @"path";
        path.fromValue = (__bridge id)from;
        path.toValue = (__bridge id)to;
        origAddAnimation(ws->earLayer, @selector(addAnimation:forKey:), path,
                         [@"LarpNotchEarSync." stringByAppendingString:key]);
    }
    if (from) CGPathRelease(from);
    if (to) CGPathRelease(to);
    return ok;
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
        }
    }
    origAddAnimation(self, cmd, anim, key);
    if (inSpotUpdate || !spotlightSquareEnabled || ![NSThread isMainThread] ||
        !trackedLayers.count || !animationHasSyncKeyPath(anim, YES) ||
        self.modelLayer != self) return;
    CALayer *target = maskOwnerForLayer(self) ?: self;
    NSWindow *win = hostingWindowForLayer(target, NULL, NULL);
    NISpotWindowEarState *ws = windowEarStateForWindow(win, NO);
    CALayer *source = ws ? ws->earSource : nil;
    if (!source || (target != source && !isAncestorOfLayer(target, source))) return;
    if (self == source && key && !layerChainHasActiveSyncAnimation(source.superlayer, nil)) {
        BOOL concurrent = NO;
        for (NSString *other in source.animationKeys) {
            if ([other isEqual:key] || [other isEqual:@"LarpNotchCornerRadiiSync"]) continue;
            if (animationHasSyncKeyPath([source animationForKey:other], YES)) {
                concurrent = YES;
                break;
            }
        }
        if (!concurrent && mirrorSpotlightEarAnimation(ws, source, anim, key)) return;
    }
    startSpotlightDisplayLink(ws, win);
}

// A repeating pulse can be cancelled before its scheduled end. Remove
// only the copy belonging to the current source, never a successor's pulse.
static void cancelSpotlightMirror(CALayer *layer, NSString *key) {
    if (inSpotUpdate || ![NSThread isMainThread] || !stateForLayer(layer, NO)) return;
    NSWindow *win = hostingWindowForLayer(layer, NULL, NULL);
    NISpotWindowEarState *ws = windowEarStateForWindow(win, NO);
    if (!ws || ws->earSource != layer) return;
    if (key)
        [ws->earLayer removeAnimationForKey:[@"LarpNotchEarSync." stringByAppendingString:key]];
    else
        removeSpotlightEarSyncAnimations(ws->earLayer);
    if (ws->displayLink && !layerChainHasActiveSyncAnimation(layer, nil)) {
        stopSpotlightDisplayLink(ws);
        syncPrimarySpotlightEarsForWindow(win, nil, nil, nil);
    }
}

static void niSpotRemoveAnimation(CALayer *self, SEL cmd, NSString *key) {
    origSpotRemoveAnimation(self, cmd, key);
    cancelSpotlightMirror(self, key);
}

static void niSpotRemoveAllAnimations(CALayer *self, SEL cmd) {
    origSpotRemoveAllAnimations(self, cmd);
    cancelSpotlightMirror(self, nil);
}

static BOOL isSpotEarPMKeyPath(NSString *kp) {
    return isSpotGeomPMKeyPath(kp) || [kp isEqualToString:@"cornerRadius"] ||
           [kp isEqualToString:@"cornerRadii"] || [kp isEqualToString:@"opacity"];
}

static id processSpotlightPMValue(CALayer *layer, id modifier, id val, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!spotlightSquareEnabled || !layer || !modifier || !val) return val;

    id<NISpotPM> pm = (id<NISpotPM>)modifier;
    NSString *kp = [pm keyPath];

    if (!isSpotEarPMKeyPath(kp)) return val;
    CALayer *target = maskOwnerForLayer(layer) ?: layer;
    NSWindow *win = hostingWindowForLayer(target, NULL, NULL);
    if (!isFluidWindow(win)) return val;
    BOOL source = isEarSourceLayer(layer);
    BOOL ancestor = isAncestorOfTrackedEarSource(target, win);
    if (source || ancestor)
        syncPrimarySpotlightEarsForWindow(win, source ? layer : nil, modifier, val);

    if (!isCandidateSpotlightTopLayer(layer) ||
        !measureLayerTopBezelAttachmentWithPM(layer, modifier, val, NULL)) return val;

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

    return result;
}

static void niSpotAddPM(CALayer *self, SEL cmd, id modifier) {
    // Read the initial value only once the modifier belongs to the layer.
    origAddPM(self, cmd, modifier);
    if (inSpotUpdate || !modifier || !isSpotEarPMKeyPath([(id<NISpotPM>)modifier keyPath])) return;
    CALayer *target = maskOwnerForLayer(self) ?: self;
    NSWindow *win = hostingWindowForLayer(target, NULL, NULL);
    if (!isFluidWindow(win) ||
        (!isCandidateSpotlightTopLayer(self) && !isAncestorOfTrackedEarSource(target, win))) return;
    bindSpotlightModifier(self, modifier);
    BOOL changed = NO;
    id adj = processSpotlightPMValue(self, modifier, [(id<NISpotPM>)modifier value], &changed);
    if (changed && origPMSetValue) {
        inSpotUpdate = YES;
        origPMSetValue(modifier, @selector(setValue:), adj);
        inSpotUpdate = NO;
    }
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
            if (isEarSourceLayer(self) && isSpotEarPMKeyPath(kp)) {
                applySquaredTopCornersIfAttached(self);
            } else if (isSpotEarPMKeyPath(kp)) {
                syncIfSpotlightAncestor(self);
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
    if (inSpotUpdate || !isFluidWindow(self)) return;
    if (place == NSWindowOut)
        hideWindowSpotlightEars(windowEarStateForWindow(self, NO), YES);
    else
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
    selPresentationModifiers = NSSelectorFromString(@"presentationModifiers");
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

    Method removeOne = class_getInstanceMethod(layerCls, @selector(removeAnimationForKey:));
    Method removeAll = class_getInstanceMethod(layerCls, @selector(removeAllAnimations));
    Method setMask = class_getInstanceMethod(layerCls, @selector(setMask:));
    Method setClips = class_getInstanceMethod(layerCls, @selector(setMasksToBounds:));
    if (checkSig(removeOne, "v24@0:8@16"))
        origSpotRemoveAnimation = (void *)method_setImplementation(removeOne, (IMP)niSpotRemoveAnimation);
    if (checkSig(removeAll, "v16@0:8"))
        origSpotRemoveAllAnimations = (void *)method_setImplementation(removeAll, (IMP)niSpotRemoveAllAnimations);
    if (checkSig(setMask, "v24@0:8@16"))
        origSpotSetMask = (void *)method_setImplementation(setMask, (IMP)niSpotSetMask);
    if (checkSig(setClips, "v20@0:8B16"))
        origSpotSetMasksToBounds = (void *)method_setImplementation(setClips, (IMP)niSpotSetMasksToBounds);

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
