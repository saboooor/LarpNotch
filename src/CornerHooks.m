#import "LarpNotch.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <string.h>
#import <math.h>

typedef void (*SetCurveIMP)(CALayer *, SEL, CALayerCornerCurve);
typedef void (*SetRadiusIMP)(CALayer *, SEL, CGFloat);
typedef void (*SetMaskedCornersIMP)(CALayer *, SEL, CACornerMask);
typedef void (*SetMasksToBoundsIMP)(CALayer *, SEL, BOOL);
typedef void (*SetHiddenIMP)(CALayer *, SEL, BOOL);
typedef void (*SetOpacityIMP)(CALayer *, SEL, float);
typedef void (*SetBackgroundColorIMP)(CALayer *, SEL, CGColorRef);
typedef void (*AddSublayerIMP)(CALayer *, SEL, CALayer *);
typedef void (*InsertSublayerAtIndexIMP)(CALayer *, SEL, CALayer *, unsigned int);
typedef void (*InsertSublayerRelativeIMP)(CALayer *, SEL, CALayer *, CALayer *);
typedef void (*SetSublayersIMP)(CALayer *, SEL, NSArray<CALayer *> *);
typedef void (*SetFiltersIMP)(CALayer *, SEL, NSArray *);
typedef void (*SetPositionIMP)(CALayer *, SEL, CGPoint);
typedef void (*SetBoundsIMP)(CALayer *, SEL, CGRect);
typedef void (*AddAnimationIMP)(CALayer *, SEL, CAAnimation *, NSString *);
typedef void (*AddPresentationModifierIMP)(CALayer *, SEL, id);
typedef void (*RemovePresentationModifierIMP)(CALayer *, SEL, id);
typedef void (*PMSetValueIMP)(id, SEL, id);
typedef void (*PMSetValueVelocityIMP)(id, SEL, id, id);
typedef void (*ViewSetFrameIMP)(NSView *, SEL, NSRect);
typedef id (*WinInitIMP)(NSWindow *, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
typedef void (*WinSetFrameDisplayIMP)(NSWindow *, SEL, NSRect, BOOL);
typedef void (*WinSetFrameDisplayAnimateIMP)(NSWindow *, SEL, NSRect, BOOL, BOOL);

@protocol NICAPresentationModifier <NSObject>
- (NSString *)keyPath;
- (BOOL)additive;
- (id)value;
- (void)setValue:(id)value;
- (void)setValue:(id)value velocity:(id)velocity;
@end

@protocol NICAFilter <NSObject>
@optional
- (NSString *)type;
- (NSString *)name;
- (BOOL)isEnabled;
- (void)setEnabled:(BOOL)enabled;
@end

@interface NITopOverlayAttachment : NSObject {
@public
    CAShapeLayer *overlay;
    CGFloat width;
    CGFloat height;
    CGFloat cornerRadius;
    CGFloat leftRadius;
    CGFloat rightRadius;
    CGFloat screenTopY;
    BOOL flipped;
    BOOL clearedMasksToBounds;
}
@end

@implementation NITopOverlayAttachment
@end

@interface NIModifierBinding : NSObject {
@public
    __weak CALayer *layer;
    BOOL adjusted;
}
@end

@implementation NIModifierBinding
@end

@interface NILayerPMState : NSObject {
@public
    BOOL hasRawPosY;
    CGFloat rawPosY;
    BOOL hasRawHeight;
    CGFloat rawHeight;
}
@end

@implementation NILayerPMState
@end

@interface NICampoSDFState : NSObject {
@public
    __weak NSView *hostView;
    BOOL modelBled;
    BOOL viewBled;
    CGFloat bleed;
    CGFloat appliedPosDelta;
    CGFloat lastBledPosY;
    CGFloat lastBledHeight;
    BOOL hasRawPMPosY;
    CGFloat rawPMPosY;
    BOOL hasRawPMHeight;
    CGFloat rawPMHeight;
}
@end

@implementation NICampoSDFState
@end

static SetCurveIMP origSetCornerCurve;
static SetRadiusIMP origSetCornerRadius;
static SetMaskedCornersIMP origSetMaskedCorners;
static SetMasksToBoundsIMP origSetMasksToBounds;
static SetHiddenIMP origSetHidden;
static SetOpacityIMP origSetOpacity;
static SetBackgroundColorIMP origSetBackgroundColor;
static AddSublayerIMP origAddSublayer;
static InsertSublayerAtIndexIMP origInsertSublayerAtIndex;
static InsertSublayerRelativeIMP origInsertSublayerBelow;
static InsertSublayerRelativeIMP origInsertSublayerAbove;
static SetSublayersIMP origSetSublayers;
static SetFiltersIMP origSetFilters;
static SetPositionIMP origSetPosition;
static SetBoundsIMP origSetBounds;
static AddAnimationIMP origAddAnimation;
static AddPresentationModifierIMP origAddPresentationModifier;
static RemovePresentationModifierIMP origRemovePresentationModifier;
static PMSetValueIMP origPMSetValue;
static PMSetValueVelocityIMP origPMSetValueVelocity;
static ViewSetFrameIMP origViewSetFrame;
static WinInitIMP origWinInit;
static WinSetFrameDisplayIMP origWinSetFrameDisplay;
static WinSetFrameDisplayAnimateIMP origWinSetFrameDisplayAnimate;

static os_log_t cornerLog;
static BOOL squareTopCornersEnabled;
static BOOL floatingBubblesEnabled;
static BOOL matchCornerRadiusEnabled;
static CGFloat configuredEarRadius;
static Class sdfElementLayerClass;
static NSHashTable<CALayer *> *trackedLayers;
static NSHashTable<NSWindow *> *trackedWindows;
static atomic_bool installed;
static atomic_bool loggedMatch;
static atomic_bool loggedDock;
static atomic_bool loggedMetaball;
static atomic_bool loggedCampoSDF;
static atomic_bool loggedFloatingBlur;
static atomic_bool loggedOverlay;
static atomic_bool loggedWindow;
static atomic_bool loggedPM;
static atomic_bool loggedAnim;
static const void *const kTopShiftKey = &kTopShiftKey;
static const void *const kSavedOrigYKey = &kSavedOrigYKey;
static const void *const kViewDockedKey = &kViewDockedKey;
static const void *const kPMBindingKey = &kPMBindingKey;
static const void *const kPMStateKey = &kPMStateKey;
static const void *const kCampoSDFStateKey = &kCampoSDFStateKey;
static const void *const kMetaballContainerKey = &kMetaballContainerKey;
static const void *const kOriginalMergeBlur = &kOriginalMergeBlur;
static const void *const kTopOverlayKey = &kTopOverlayKey;
static const void *const kBgExplicitlySetKey = &kBgExplicitlySetKey;
static const void *const kLastDockedHeightKey = &kLastDockedHeightKey;
static const void *const kSecondaryBubbleKey = &kSecondaryBubbleKey;
static const void *const kHasAnimatedCornerRadiusKey = &kHasAnimatedCornerRadiusKey;
static _Thread_local BOOL inDockedViewFrameUpdate;
static _Thread_local BOOL inPMSetValue;

// Extend the full-screen Center HUD window 1.0 pt (2 Retina px) above the top of the screen
// (CG Y = -1.0) so WindowServer routes y=0 cursor-slam events to the Center HUD instead of
// falling through to the WindowServer Menubar, and dock top-edge pill/EventRegion views to
// y=-1.0 with height += origY + 1.0 pt so their bottom edges stay pinned to their native positions.
// For pill layers inside MenuBarCore's gaussianBlur+alphaThreshold metaball container, extend
// 32.0 pt above y=0 (clipped at CG Y = -1.0 by NSNextStepFrame after filtering) so the blur
// kernel never rounds top corners or erodes a gap at the top edge during split/morph states.
// For CenterHUDCampoZoneBackgroundViewComponent's CASDFElementLayer orbs (portaled into
// CampoGlassComponent's 4 CASDFLayer glass passes), CASDFElementLayer ignores maskedCorners and
// 90-degree setCornerRadii: distorts top glass highlights/refraction; bleed 80.0 pt above y=0
// (covering continuous id1 squircle shoulders up to cr=50 pt) so the top curve sits off-screen
// flush with the bezel while bottom and side glass refraction stay completely intact.
// In split mode, preserve at least kSplitEarMinGap pt between adjacent pills so facing ears
// never overlap or fuse across the metaball channel.
static const CGFloat kWindowTopExtension = 1.0;
static const CGFloat kMetaballTopBleed = 32.0;
static const CGFloat kCampoSDFTopBleed = 80.0;
static const CGFloat kSplitEarMinGap = 8.0;

static void trackLayer(CALayer *layer) {
    if (layer && trackedLayers) [trackedLayers addObject:layer];
}

static void trackWindow(NSWindow *win) {
    if (win && trackedWindows) [trackedWindows addObject:win];
}

static BOOL isCenterHUDWindowClass(NSWindow *win) {
    if (!win) return NO;
    const char *clsName = class_getName(object_getClass(win));
    return clsName && strstr(clsName, "DisplayItemAppKitWindow") != NULL;
}

static BOOL shouldExtendCenterHUDWindowFrame(NSWindow *win, NSRect frame) {
    if (!isCenterHUDWindowClass(win) || frame.size.height <= 100.0)
        return NO;
    CGFloat top = frame.origin.y + frame.size.height;
    for (NSScreen *screen in [NSScreen screens]) {
        NSRect sf = screen.frame;
        CGFloat screenTop = sf.origin.y + sf.size.height;
        if (fabs(top - screenTop) < 0.5 && fabs(frame.size.width - sf.size.width) < 2.0)
            return YES;
    }
    return NO;
}

static NSRect extendedWindowFrameIfNeeded(NSWindow *win, NSRect frame) {
    if (isCenterHUDWindowClass(win) && frame.size.height > 100.0)
        trackWindow(win);
    if (!squareTopCornersEnabled || !shouldExtendCenterHUDWindowFrame(win, frame))
        return frame;
    NSRect extended = frame;
    extended.size.height += kWindowTopExtension;
    if (!atomic_load(&loggedWindow) && !atomic_exchange(&loggedWindow, true)) {
        os_log(cornerLog,
               "Extended %{public}s top edge by +%.1f pt: (%.1f, %.1f, %.1f, %.1f) -> (%.1f, %.1f, %.1f, %.1f)",
               class_getName(object_getClass(win)),
               kWindowTopExtension,
               frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
               extended.origin.x, extended.origin.y, extended.size.width, extended.size.height);
    }
    return extended;
}

static BOOL isAlphaThreshold(id<NICAFilter> filter) {
    NSString *type = [filter respondsToSelector:@selector(type)] ? filter.type : nil;
    if ([type isKindOfClass:NSString.class] && [type isEqualToString:@"alphaThreshold"])
        return YES;
    NSString *name = [filter respondsToSelector:@selector(name)] ? filter.name : nil;
    return [name isKindOfClass:NSString.class] && [name containsString:@"alphaThreshold"];
}

static BOOL filtersContainAlphaThreshold(NSArray *filters) {
    for (id filter in filters)
        if (isAlphaThreshold(filter)) return YES;
    return NO;
}

static BOOL isMetaballContainerLayer(CALayer *layer) {
    if (!layer) return NO;
    if (objc_getAssociatedObject(layer, kMetaballContainerKey) != nil)
        return YES;
    if (filtersContainAlphaThreshold(layer.filters)) {
        objc_setAssociatedObject(layer, kMetaballContainerKey, @YES, OBJC_ASSOCIATION_COPY_NONATOMIC);
        return YES;
    }
    return NO;
}

static BOOL isCenterHUDPillLayer(CALayer *layer) {
    if (!layer) return NO;
    const char *clsName = class_getName(object_getClass(layer));
    if (!clsName || strncmp(clsName, "MBGated_", 8) != 0)
        return NO;

    NSString *name = layer.name;
    if (name && ([name hasPrefix:@"AppMenuItem"] || [name hasPrefix:@"SceneHost"]))
        return NO;

    // Reject layers hosted in the menu bar window (height ~38 pt) rather than the full-screen Center HUD window.
    if ([layer.delegate isKindOfClass:NSView.class]) {
        NSWindow *win = ((NSView *)layer.delegate).window;
        if (win && win.frame.size.height <= 100.0)
            return NO;
    }

    // Direct pill children of the metaball container are always Center HUD pills, even before
    // cornerCurve="id1" / cornerRadius > 0 is first applied (e.g., detached split bubble on first reveal).
    if (isMetaballContainerLayer(layer.superlayer) && name && [name hasPrefix:@"SimpleViewDisplayItem-"])
        return YES;

    // MenuBarAgent applies the private "id1" corner curve exclusively to Center HUD pill/backdrop/keyline/gainmap layers.
    if ([layer.cornerCurve isEqualToString:@"id1"])
        return YES;

    if ((layer.cornerRadius > 0 || objc_getAssociatedObject(layer, kHasAnimatedCornerRadiusKey) != nil) && name &&
        ([name hasPrefix:@"SimpleViewDisplayItem-"] ||
         [name hasPrefix:@"BackdropViewDisplayItem-"] ||
         [name hasPrefix:@"GainMapViewDisplayItem-"])) {
        if ([layer.delegate isKindOfClass:NSView.class]) {
            NSWindow *win = ((NSView *)layer.delegate).window;
            if (win && win.frame.size.height > 100.0)
                return YES;
        } else if (layer.superlayer) {
            return YES;
        }
    }
    return NO;
}

static CGFloat containerMidXForLayer(CALayer *layer) {
    if (!layer) return 0.0;
    for (CALayer *anc = layer.superlayer; anc; anc = anc.superlayer) {
        CGFloat w = anc.bounds.size.width;
        if (w >= 400.0) return w * 0.5;
    }
    if ([layer.delegate isKindOfClass:NSView.class]) {
        NSView *view = (NSView *)layer.delegate;
        for (NSView *sv = view.superview; sv; sv = sv.superview) {
            CGFloat w = sv.bounds.size.width;
            if (w >= 400.0) return w * 0.5;
        }
        NSWindow *win = view.window;
        if (win && win.frame.size.width >= 400.0)
            return win.frame.size.width * 0.5;
    }
    return 0.0;
}

static void targetLayerGeometry(CALayer *layer, id updatedPM, id updatedVal,
                                CGRect *outBounds, CGPoint *outPos);

// Distinguish detached/secondary bubbles from the primary centered notch pill.
// Primary notch pill always spans generously across display midX; secondary bubbles
// originate strictly to one side of midX and remember that classification while merging.
static BOOL isSecondaryBubbleLayerWithGeomAndMidX(CALayer *layer, CGFloat posX, CGFloat width, CGFloat midX) {
    if (!layer) return NO;
    if (midX <= 0.0)
        return objc_getAssociatedObject(layer, kSecondaryBubbleKey) != nil;

    // Guard uninitialized/zero-width layers so a primary pill starting at bounds=0 (e.g. x=720 or 0)
    // is not misclassified as secondary before its width is set; a zero-width layer clearly past
    // midX + 40 pt is still recognized immediately as a right-side secondary bubble.
    if (width <= 0.5) {
        if (posX > midX + 40.0) {
            if (objc_getAssociatedObject(layer, kSecondaryBubbleKey) == nil)
                objc_setAssociatedObject(layer, kSecondaryBubbleKey, @YES, OBJC_ASSOCIATION_COPY_NONATOMIC);
            return YES;
        }
        return objc_getAssociatedObject(layer, kSecondaryBubbleKey) != nil;
    }

    CGFloat left = posX - layer.anchorPoint.x * width;
    CGFloat right = left + width;
    CGFloat centerX = left + width * 0.5;

    if (width >= 60.0 && left < midX - 20.0 && right > midX + 20.0) {
        if (objc_getAssociatedObject(layer, kSecondaryBubbleKey) != nil)
            objc_setAssociatedObject(layer, kSecondaryBubbleKey, nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
        return NO;
    }

    if (left >= midX - 8.0 || right <= midX + 8.0 ||
        (width < 90.0 && fabs(centerX - midX) > 24.0)) {
        if (objc_getAssociatedObject(layer, kSecondaryBubbleKey) == nil)
            objc_setAssociatedObject(layer, kSecondaryBubbleKey, @YES, OBJC_ASSOCIATION_COPY_NONATOMIC);
        return YES;
    }

    return objc_getAssociatedObject(layer, kSecondaryBubbleKey) != nil;
}

static BOOL isSecondaryBubbleLayerWithGeom(CALayer *layer, CGFloat posX, CGFloat width) {
    return isSecondaryBubbleLayerWithGeomAndMidX(layer, posX, width, containerMidXForLayer(layer));
}

static BOOL isSecondaryBubbleLayerWithUpdatedPM(CALayer *layer, id updatedPM, id updatedVal) {
    if (!layer) return NO;
    CGRect targetBounds = CGRectZero;
    CGPoint targetPos = CGPointZero;
    targetLayerGeometry(layer, updatedPM, updatedVal, &targetBounds, &targetPos);
    return isSecondaryBubbleLayerWithGeom(layer, targetPos.x, targetBounds.size.width);
}

static BOOL isSecondaryBubbleLayer(CALayer *layer) {
    return isSecondaryBubbleLayerWithUpdatedPM(layer, nil, nil);
}

static BOOL shouldFloatSecondaryLayerWithUpdatedPM(CALayer *layer, id updatedPM, id updatedVal) {
    return floatingBubblesEnabled && isSecondaryBubbleLayerWithUpdatedPM(layer, updatedPM, updatedVal);
}

static BOOL shouldFloatSecondaryLayer(CALayer *layer) {
    return floatingBubblesEnabled && isSecondaryBubbleLayer(layer);
}

static CGFloat containerMidXForView(NSView *view) {
    if (!view) return 0.0;
    for (NSView *sv = view.superview; sv; sv = sv.superview) {
        CGFloat w = sv.bounds.size.width;
        if (w >= 400.0) return w * 0.5;
    }
    if (view.window && view.window.frame.size.width >= 400.0)
        return view.window.frame.size.width * 0.5;
    return 0.0;
}

static BOOL shouldFloatSecondaryView(NSView *view, NSRect frame) {
    if (!floatingBubblesEnabled || !view) return NO;
    if (view.layer) {
        CGFloat midX = containerMidXForLayer(view.layer);
        if (midX <= 0.0) midX = containerMidXForView(view);
        CGFloat posX = frame.origin.x + view.layer.anchorPoint.x * frame.size.width;
        return isSecondaryBubbleLayerWithGeomAndMidX(view.layer, posX, frame.size.width, midX);
    }
    CGFloat midX = containerMidXForView(view);
    if (midX <= 0.0) return NO;
    if (frame.size.width <= 0.5)
        return frame.origin.x > midX + 40.0;
    CGFloat left = frame.origin.x;
    CGFloat right = left + frame.size.width;
    CGFloat centerX = left + frame.size.width * 0.5;
    if (frame.size.width >= 60.0 && left < midX - 20.0 && right > midX + 20.0) return NO;
    return (left >= midX - 8.0 || right <= midX + 8.0 ||
            (frame.size.width < 90.0 && fabs(centerX - midX) > 24.0));
}

static BOOL isPillBackgroundVisible(CALayer *layer, id updatedPM, id updatedVal) {
    if (!layer) return NO;
    CGColorRef effBg = layer.backgroundColor;
    BOOL bgExplicit = (effBg != NULL) || (objc_getAssociatedObject(layer, kBgExplicitlySetKey) != nil);

    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if ([layer respondsToSelector:modsSel]) {
        NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
        NSArray *mods = getMods ? getMods(layer, modsSel) : nil;
        for (id modifier in mods) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
            if ([pm additive]) continue;
            if (![[pm keyPath] isEqualToString:@"backgroundColor"]) continue;
            id val = (modifier == updatedPM && updatedVal) ? updatedVal : [pm value];
            if (val && CFGetTypeID((__bridge CFTypeRef)val) == CGColorGetTypeID()) {
                effBg = (__bridge CGColorRef)val;
                bgExplicit = YES;
            }
        }
    }

    if (effBg != NULL)
        return CGColorGetAlpha(effBg) > 0.001;
    return !bgExplicit;
}

static BOOL isEarHostPillLayer(CALayer *layer) {
    return layer && isCenterHUDPillLayer(layer) && isMetaballContainerLayer(layer.superlayer);
}

static CGFloat topExtensionForLayer(CALayer *layer) {
    if (isEarHostPillLayer(layer))
        return kMetaballTopBleed;
    return kWindowTopExtension;
}

static BOOL isCenterHUDEventRegionView(NSView *view) {
    if (!view || !view.isFlipped) return NO;
    const char *clsName = class_getName(object_getClass(view));
    if (!clsName || !strstr(clsName, "EventRegionView"))
        return NO;
    NSWindow *win = view.window;
    if (win && win.frame.size.height <= 100.0)
        return NO;
    return YES;
}

static BOOL isDockableCenterHUDView(NSView *view) {
    if (!view || !view.isFlipped) return NO;
    if (isCenterHUDEventRegionView(view)) return YES;
    return view.layer && isCenterHUDPillLayer(view.layer);
}

static BOOL isViewAlreadyDocked(NSView *view) {
    return view && objc_getAssociatedObject(view, kViewDockedKey) != nil;
}

static void setViewDocked(NSView *view, BOOL docked) {
    if (!view) return;
    objc_setAssociatedObject(view, kViewDockedKey,
                             docked ? @YES : nil,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static CGFloat savedTopShift(CALayer *layer) {
    NSNumber *num = objc_getAssociatedObject(layer, kTopShiftKey);
    return num ? (CGFloat)[num doubleValue] : 0.0;
}

static CGFloat savedLastDockedHeight(CALayer *layer) {
    NSNumber *num = objc_getAssociatedObject(layer, kLastDockedHeightKey);
    return num ? (CGFloat)[num doubleValue] : 0.0;
}

static void setSavedLastDockedHeight(CALayer *layer, CGFloat height) {
    objc_setAssociatedObject(layer, kLastDockedHeightKey,
                             height > 0.0 ? @(height) : nil,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static void setSavedTopShift(CALayer *layer, CGFloat shift) {
    objc_setAssociatedObject(layer, kTopShiftKey,
                             shift > 0.0 ? @(shift) : nil,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (shift <= 0.0)
        setSavedLastDockedHeight(layer, 0.0);
}

static CGFloat savedOrigY(CALayer *layer) {
    NSNumber *num = objc_getAssociatedObject(layer, kSavedOrigYKey);
    return num ? (CGFloat)[num doubleValue] : 0.0;
}

static void setSavedOrigY(CALayer *layer, CGFloat y, BOOL hasValue) {
    objc_setAssociatedObject(layer, kSavedOrigYKey,
                             hasValue ? @(y) : nil,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static NILayerPMState *pmStateForLayer(CALayer *layer, BOOL createIfMissing) {
    if (!layer) return nil;
    NILayerPMState *state = objc_getAssociatedObject(layer, kPMStateKey);
    if (!state && createIfMissing) {
        state = [NILayerPMState new];
        objc_setAssociatedObject(layer, kPMStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return state;
}

static BOOL isDockableTopYForExt(CGFloat y, CGFloat ext) {
    if (ext >= kMetaballTopBleed - 0.5) {
        // Metaball pills sit at the top edge at rest (y ~ 0.0..0.5), expand upward on hover
        // (y ~ -1.0..-2.0), and may briefly spring-overshoot vertically; never undock them
        // into the unbled range, and never confuse our own -32.0 docked origin with a raw Y.
        return y >= -12.0 && y <= 8.0;
    }
    // For +1.0 pt window-top layers, only dock origins strictly below -ext (so shift = y + ext > 0)
    // and near the top edge (leaving outer halos at y=-2.0 untouched).
    return y > (-ext + 0.01) && y <= 4.0;
}

static BOOL isDockedYForExt(CGFloat y, CGFloat ext) {
    return fabs(y - (-ext)) < 0.01;
}

static void adjustBoundsHeightByDelta(CALayer *layer, CGFloat delta) {
    if (delta == 0.0) return;
    CGRect bounds = layer.bounds;
    if (bounds.size.height <= 0.0) return;
    bounds.size.height += delta;
    if (bounds.size.height < 0.0) bounds.size.height = 0.0;
    origSetBounds(layer, @selector(setBounds:), bounds);
    if (savedTopShift(layer) > 0.0)
        setSavedLastDockedHeight(layer, bounds.size.height);
}

static void logDockOnce(const char *clsName, NSString *name, CGFloat origY, CGFloat newY, CGFloat newHeight, CGFloat ext) {
    if (ext >= kMetaballTopBleed - 0.5) {
        if (!atomic_load(&loggedMetaball) && !atomic_exchange(&loggedMetaball, true)) {
            os_log(cornerLog,
                   "Applied metaball top bleed (+%.1f pt) on %{public}s (name=%{public}@): y=%.2f -> %.2f, height=%.2f pt",
                   ext, clsName, name ?: @"(null)", origY, newY, newHeight);
        }
    } else if (!atomic_load(&loggedDock) && !atomic_exchange(&loggedDock, true)) {
        os_log(cornerLog,
               "Docked top edge on %{public}s (name=%{public}@): y=%.2f -> %.2f, height=%.2f pt",
               clsName, name ?: @"(null)", origY, newY, newHeight);
    }
}

static void syncBoundsModifiersForLayer(CALayer *layer, NILayerPMState *state, CGFloat effShift, BOOL shouldAdjust);
static void syncAttachedPresentationModifiersForDocking(CALayer *layer, CGFloat newShift, CGFloat prevShift, CGFloat newExt);
static void syncTopOverlayForLayerWithSiblings(CALayer *pill, id updatedPM, id updatedVal, BOOL syncSiblings);
static void syncSiblingTopOverlays(CALayer *pill);

static void syncBackedLayerFrameIfGated(CALayer *layer, NSRect frame) {
    if (!layer || layer.anchorPoint.x != 0.0 || layer.anchorPoint.y != 0.0) return;
    if (fabs(layer.position.x - frame.origin.x) > 0.01 || fabs(layer.position.y - frame.origin.y) > 0.01)
        origSetPosition(layer, @selector(setPosition:), frame.origin);
    CGRect b = layer.bounds;
    if (fabs(b.size.width - frame.size.width) > 0.01 || fabs(b.size.height - frame.size.height) > 0.01) {
        b.size = frame.size;
        origSetBounds(layer, @selector(setBounds:), b);
    }
}

static void applyDockedViewFrame(NSView *view, CALayer *layer, NSRect frame, CGFloat ext) {
    CGFloat origY = frame.origin.y;
    CGFloat shift = origY + ext;
    CGFloat prevShift = layer ? savedTopShift(layer) : 0.0;
    frame.origin.y = -ext;
    frame.size.height += shift;
    setViewDocked(view, YES);
    if (layer) {
        trackLayer(layer);
        setSavedOrigY(layer, origY, YES);
        setSavedTopShift(layer, shift);
        setSavedLastDockedHeight(layer, frame.size.height);
    }

    BOOL prev = inDockedViewFrameUpdate;
    inDockedViewFrameUpdate = YES;
    origViewSetFrame(view, @selector(setFrame:), frame);
    syncBackedLayerFrameIfGated(layer, frame);
    inDockedViewFrameUpdate = prev;

    if (layer)
        syncAttachedPresentationModifiersForDocking(layer, shift, prevShift, ext);

    logDockOnce(class_getName(object_getClass(layer ?: (id)view)),
                layer ? layer.name : nil, origY, frame.origin.y, frame.size.height, ext);
}

static BOOL dockViewToTopIfNeeded(NSView *view, CALayer *layer) {
    if (!squareTopCornersEnabled || !view || !view.isFlipped) return NO;
    NSRect vf = view.frame;
    if (vf.size.width <= 0.0 || vf.size.height <= 0.0)
        return NO;
    if (shouldFloatSecondaryView(view, vf))
        return NO;
    CGFloat ext = topExtensionForLayer(layer);
    if (isViewAlreadyDocked(view) && layer) {
        CGFloat prevShift = savedTopShift(layer);
        if (prevShift > 0.0 && vf.origin.y < 0.0 && !isDockedYForExt(vf.origin.y, ext)) {
            CGFloat delta = ext - (-vf.origin.y);
            CGFloat newShift = prevShift + delta;
            if (newShift > 0.0) {
                CGFloat origY = vf.origin.y;
                vf.origin.y = -ext;
                vf.size.height += delta;
                setSavedTopShift(layer, newShift);
                setSavedLastDockedHeight(layer, vf.size.height);
                BOOL prev = inDockedViewFrameUpdate;
                inDockedViewFrameUpdate = YES;
                origViewSetFrame(view, @selector(setFrame:), vf);
                syncBackedLayerFrameIfGated(layer, vf);
                inDockedViewFrameUpdate = prev;
                syncAttachedPresentationModifiersForDocking(layer, newShift, prevShift, ext);
                logDockOnce(class_getName(object_getClass(layer)),
                            layer.name, origY, vf.origin.y, vf.size.height, ext);
                return YES;
            }
        }
    }
    if (isDockableTopYForExt(vf.origin.y, ext)) {
        applyDockedViewFrame(view, layer, vf, ext);
        return YES;
    }
    return NO;
}

static void dockLayerModelDirectIfNeeded(CALayer *layer, BOOL syncPMs) {
    if (!squareTopCornersEnabled || !layer) return;
    if (layer.anchorPoint.y != 0.0) return;
    if (layer.bounds.size.width <= 0.0 || layer.bounds.size.height <= 0.0) return;
    trackLayer(layer);

    if ([layer.delegate isKindOfClass:NSView.class]) {
        NSView *view = (NSView *)layer.delegate;
        if (view.isFlipped) {
            NSRect vf = view.frame;
            CGFloat ext = topExtensionForLayer(layer);
            if (vf.size.width > 0.0 && vf.size.height > 0.0) {
                if (isViewAlreadyDocked(view)) {
                    CGFloat prevShift = savedTopShift(layer);
                    if (prevShift > 0.0 && vf.origin.y < 0.0 && !isDockedYForExt(vf.origin.y, ext)) {
                        CGFloat delta = ext - (-vf.origin.y);
                        CGFloat newShift = prevShift + delta;
                        if (newShift > 0.0) {
                            CGFloat origY = vf.origin.y;
                            vf.origin.y = -ext;
                            vf.size.height += delta;
                            setSavedTopShift(layer, newShift);
                            setSavedLastDockedHeight(layer, vf.size.height);
                            BOOL prev = inDockedViewFrameUpdate;
                            inDockedViewFrameUpdate = YES;
                            origViewSetFrame(view, @selector(setFrame:), vf);
                            syncBackedLayerFrameIfGated(layer, vf);
                            inDockedViewFrameUpdate = prev;
                            if (syncPMs)
                                syncAttachedPresentationModifiersForDocking(layer, newShift, prevShift, ext);
                            logDockOnce(class_getName(object_getClass(layer)),
                                        layer.name, origY, vf.origin.y, vf.size.height, ext);
                            return;
                        }
                    }
                }
                if (isDockableTopYForExt(vf.origin.y, ext)) {
                    CGFloat origY = vf.origin.y;
                    CGFloat shift = origY + ext;
                    CGFloat prevShift = savedTopShift(layer);
                    vf.origin.y = -ext;
                    vf.size.height += shift;
                    setViewDocked(view, YES);
                    setSavedOrigY(layer, origY, YES);
                    setSavedTopShift(layer, shift);
                    setSavedLastDockedHeight(layer, vf.size.height);
                    BOOL prev = inDockedViewFrameUpdate;
                    inDockedViewFrameUpdate = YES;
                    origViewSetFrame(view, @selector(setFrame:), vf);
                    syncBackedLayerFrameIfGated(layer, vf);
                    inDockedViewFrameUpdate = prev;
                    if (syncPMs)
                        syncAttachedPresentationModifiersForDocking(layer, shift, prevShift, ext);
                    logDockOnce(class_getName(object_getClass(layer)),
                                layer.name, origY, vf.origin.y, vf.size.height, ext);
                    return;
                }
            }
        }
    }

    CGFloat ext = topExtensionForLayer(layer);
    CGFloat currentY = layer.position.y;
    CGFloat prevShift = savedTopShift(layer);
    if (prevShift > 0.0 && currentY < 0.0 && !isDockedYForExt(currentY, ext)) {
        CGFloat delta = ext - (-currentY);
        CGFloat newShift = prevShift + delta;
        if (newShift > 0.0) {
            setSavedTopShift(layer, newShift);
            CGPoint pos = layer.position;
            pos.y = -ext;
            origSetPosition(layer, @selector(setPosition:), pos);
            adjustBoundsHeightByDelta(layer, delta);
            if (syncPMs)
                syncAttachedPresentationModifiersForDocking(layer, newShift, prevShift, ext);
            logDockOnce(class_getName(object_getClass(layer)), layer.name, currentY, pos.y, layer.bounds.size.height, ext);
        }
    } else if (isDockableTopYForExt(currentY, ext)) {
        CGFloat shift = currentY + ext;
        setSavedOrigY(layer, currentY, YES);
        setSavedTopShift(layer, shift);
        CGPoint pos = layer.position;
        pos.y = -ext;
        origSetPosition(layer, @selector(setPosition:), pos);
        adjustBoundsHeightByDelta(layer, shift - prevShift);
        if (syncPMs)
            syncAttachedPresentationModifiersForDocking(layer, shift, prevShift, ext);
        logDockOnce(class_getName(object_getClass(layer)), layer.name, currentY, pos.y, layer.bounds.size.height, ext);
    }
}

static void dockLayerToTopIfNeeded(CALayer *layer) {
    if (!squareTopCornersEnabled) return;
    if (shouldFloatSecondaryLayer(layer)) return;
    dockLayerModelDirectIfNeeded(layer, YES);
}

static void restorePresentationModifiersForUndockSkipping(CALayer *layer, id skipModifier);
static void restorePresentationModifiersForUndock(CALayer *layer);

static void undockLayerModelOnlyIfNeeded(CALayer *layer) {
    if (!layer) return;
    CGFloat shift = savedTopShift(layer);
    if (shift <= 0.0) return;
    CGFloat origY = savedOrigY(layer);
    setSavedTopShift(layer, 0.0);
    setSavedOrigY(layer, 0.0, NO);

    if ([layer.delegate isKindOfClass:NSView.class]) {
        NSView *view = (NSView *)layer.delegate;
        if (isViewAlreadyDocked(view)) {
            setViewDocked(view, NO);
            NSRect vf = view.frame;
            vf.origin.y = origY;
            vf.size.height = fmax(0.0, vf.size.height - shift);
            BOOL prev = inDockedViewFrameUpdate;
            inDockedViewFrameUpdate = YES;
            origViewSetFrame(view, @selector(setFrame:), vf);
            syncBackedLayerFrameIfGated(layer, vf);
            inDockedViewFrameUpdate = prev;
            return;
        }
    }
    CGPoint pos = layer.position;
    pos.y = origY;
    origSetPosition(layer, @selector(setPosition:), pos);
    adjustBoundsHeightByDelta(layer, -shift);
}

static void undockLayerIfNeeded(CALayer *layer) {
    if (!layer) return;
    restorePresentationModifiersForUndock(layer);
    undockLayerModelOnlyIfNeeded(layer);
}

static void restoreSecondaryCornerAndOverlayState(CALayer *layer) {
    if (!layer) return;
    if (isCenterHUDPillLayer(layer)) {
        CACornerMask allCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                  kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        if (layer.maskedCorners != allCorners)
            origSetMaskedCorners(layer, @selector(setMaskedCorners:), allCorners);
    }
    NITopOverlayAttachment *ov = objc_getAssociatedObject(layer, kTopOverlayKey);
    if (ov) {
        origSetHidden(ov->overlay, @selector(setHidden:), YES);
        if (ov->clearedMasksToBounds) {
            ov->clearedMasksToBounds = NO;
            origSetMasksToBounds(layer, @selector(setMasksToBounds:), YES);
        }
    }
}

static void floatSecondaryLayerIfNeeded(CALayer *layer, id skipModifier) {
    if (!layer) return;
    trackLayer(layer);
    restorePresentationModifiersForUndockSkipping(layer, skipModifier);
    undockLayerModelOnlyIfNeeded(layer);
    restoreSecondaryCornerAndOverlayState(layer);
}

static BOOL isDockableCenterHUDLayer(CALayer *layer) {
    if (isCenterHUDPillLayer(layer)) return YES;
    if ([layer.delegate isKindOfClass:NSView.class] &&
        isCenterHUDEventRegionView((NSView *)layer.delegate))
        return YES;
    return NO;
}

static BOOL isPotentialCenterHUDModifierLayer(CALayer *layer) {
    if (!layer || layer.anchorPoint.y != 0.0) return NO;
    if (isDockableCenterHUDLayer(layer)) return YES;
    const char *clsName = class_getName(object_getClass(layer));
    if (!clsName || strncmp(clsName, "MBGated_", 8) != 0)
        return NO;
    NSString *name = layer.name;
    if (!name || [name hasPrefix:@"AppMenuItem"] || [name hasPrefix:@"SceneHost"])
        return NO;
    if ([layer.delegate isKindOfClass:NSView.class]) {
        NSWindow *win = ((NSView *)layer.delegate).window;
        if (win && win.frame.size.height <= 100.0)
            return NO;
    }
    return ([name hasPrefix:@"SimpleViewDisplayItem-"] ||
            [name hasPrefix:@"BackdropViewDisplayItem-"] ||
            [name hasPrefix:@"GainMapViewDisplayItem-"] ||
            [name hasPrefix:@"EventRegionViewDisplayItem-"]);
}

static BOOL isLayerFlipped(CALayer *layer) {
    if (!layer) return NO;
    if (layer.contentsAreFlipped) return YES;
    // Before the superlayer chain is attached to DisplayItemAppKitWindow's flipped root,
    // check any ancestor's geometryFlipped or flipped NSView delegate so orientation is
    // accurate on initial attachment (not upside-down until a later layout pass).
    for (CALayer *cur = layer; cur; cur = cur.superlayer) {
        if (cur.isGeometryFlipped) return YES;
        if ([cur.delegate isKindOfClass:NSView.class] && ((NSView *)cur.delegate).isFlipped)
            return YES;
    }
    return NO;
}

static CACornerMask bottomCornersForLayer(CALayer *layer, BOOL *outContentsFlipped) {
    // DisplayItemAppKitWindow's root layer has isGeometryFlipped=YES while child pill layers have
    // isGeometryFlipped=NO and inherit contentsAreFlipped=YES (MinY=top, MaxY=bottom).
    BOOL contentsFlipped = isLayerFlipped(layer);
    if (outContentsFlipped)
        *outContentsFlipped = contentsFlipped;
    return contentsFlipped
        ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
        : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
}

static CGPathRef createConcaveEarsPath(CGFloat w, CGFloat h, CGFloat cr,
                                       CGFloat leftEarRadius, CGFloat rightEarRadius,
                                       CGFloat screenTopY, BOOL flipped) {
    if (w <= 0.0 || h <= 0.0) return NULL;

    // Visible height below the screen top edge (excluding any above-screen metaball bleed).
    CGFloat visibleH = flipped ? fmax(0.0, h - screenTopY) : h;
    // Clamp ear depth so concave ears never encroach on the pill's bottom rounded corners.
    CGFloat halfH = visibleH * 0.5;
    CGFloat maxSafeDepth = (cr > 0.0 && visibleH > cr) ? (visibleH - cr) : halfH;
    if (maxSafeDepth < 0.0) maxSafeDepth = 0.0;
    CGFloat maxEar = fmin(maxSafeDepth, w * 0.5);

    CGFloat rL = (leftEarRadius > 0.0) ? fmin(leftEarRadius, maxEar) : 0.0;
    CGFloat rR = (rightEarRadius > 0.0) ? fmin(rightEarRadius, maxEar) : 0.0;

    // Tiny edge overlap into the pill's left/right vertical sides avoids subpixel anti-aliasing
    // hairline seams between the natively square-topped pill (maskedCorners) and the ear fillets,
    // without covering the pill's top interior. Zero-radius ears collapse to a degenerate edge
    // segment so path element topology stays identical for CABasicAnimation interpolation.
    CGFloat maxOverlap = fmin(1.0, w * 0.5);
    CGFloat overlapL = (rL > 0.0) ? maxOverlap : 0.0;
    CGFloat overlapR = (rR > 0.0) ? maxOverlap : 0.0;

    // Standard cubic Bezier quarter-circle handle constant: (4/3) * (sqrt(2) - 1).
    static const CGFloat k = 0.5522847498307936;
    CGFloat krL = k * rL;
    CGFloat krR = k * rR;

    CGMutablePathRef p = CGPathCreateMutable();
    if (flipped) {
        // Flipped Y-down coordinates: y = screenTopY sits flush at screen top (CG Y = 0),
        // and yTop extends above screen top (local y = 0 inside the metaball bleed) so the
        // blur/threshold container never erodes the top bezel seam.
        CGFloat yTop = (screenTopY > 0.0) ? 0.0 : -kWindowTopExtension;
        CGFloat yScreenTop = screenTopY;
        CGFloat yEarBottomL = yScreenTop + rL;
        CGFloat yEarBottomR = yScreenTop + rR;

        // Left outward-curving concave quarter-circle ear: (0, yEarBottomL) -> (-rL, yScreenTop)
        CGPathMoveToPoint(p, NULL, -rL, yTop);
        CGPathAddLineToPoint(p, NULL, overlapL, yTop);
        CGPathAddLineToPoint(p, NULL, overlapL, yEarBottomL);
        CGPathAddLineToPoint(p, NULL, 0.0, yEarBottomL);
        CGPathAddCurveToPoint(p, NULL,
                              0.0, yEarBottomL - krL,
                              -rL + krL, yScreenTop,
                              -rL, yScreenTop);
        CGPathCloseSubpath(p);

        // Right outward-curving concave quarter-circle ear: (w+rR, yScreenTop) -> (w, yEarBottomR)
        CGPathMoveToPoint(p, NULL, w - overlapR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yScreenTop);
        CGPathAddCurveToPoint(p, NULL,
                              w + rR - krR, yScreenTop,
                              w, yEarBottomR - krR,
                              w, yEarBottomR);
        CGPathAddLineToPoint(p, NULL, w - overlapR, yEarBottomR);
        CGPathCloseSubpath(p);
    } else {
        // Non-flipped Y-up coordinates: y = h is top edge, yTop bleeds above top edge.
        CGFloat yScreenTop = h;
        CGFloat yTop = yScreenTop + kWindowTopExtension;
        CGFloat yEarBottomL = yScreenTop - rL;
        CGFloat yEarBottomR = yScreenTop - rR;

        // Left outward-curving concave quarter-circle ear: (0, yEarBottomL) -> (-rL, yScreenTop)
        CGPathMoveToPoint(p, NULL, -rL, yTop);
        CGPathAddLineToPoint(p, NULL, overlapL, yTop);
        CGPathAddLineToPoint(p, NULL, overlapL, yEarBottomL);
        CGPathAddLineToPoint(p, NULL, 0.0, yEarBottomL);
        CGPathAddCurveToPoint(p, NULL,
                              0.0, yEarBottomL + krL,
                              -rL + krL, yScreenTop,
                              -rL, yScreenTop);
        CGPathCloseSubpath(p);

        // Right outward-curving concave quarter-circle ear: (w+rR, yScreenTop) -> (w, yEarBottomR)
        CGPathMoveToPoint(p, NULL, w - overlapR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yTop);
        CGPathAddLineToPoint(p, NULL, w + rR, yScreenTop);
        CGPathAddCurveToPoint(p, NULL,
                              w + rR - krR, yScreenTop,
                              w, yEarBottomR + krR,
                              w, yEarBottomR);
        CGPathAddLineToPoint(p, NULL, w - overlapR, yEarBottomR);
        CGPathCloseSubpath(p);
    }
    return p;
}

static NSDictionary *overlayNoActionsDict(void) {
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

static BOOL applyModifierValueToGeometry(NSString *kp, id val, BOOL additive,
                                         CGRect *bounds, CGPoint *pos,
                                         float *opacity, CGFloat *cornerRadius) {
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
    } else if ([kp isEqualToString:@"position"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGPoint pt = CGPointZero;
            [(NSValue *)val getValue:&pt size:sizeof(pt)];
            if (additive) {
                pos->x += pt.x;
                pos->y += pt.y;
            } else {
                *pos = pt;
            }
            return YES;
        }
    } else if ([kp isEqualToString:@"position.x"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat x = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) pos->x += x;
        else pos->x = x;
        return YES;
    } else if ([kp isEqualToString:@"position.y"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat y = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) pos->y += y;
        else pos->y = y;
        return YES;
    } else if ([kp isEqualToString:@"opacity"] && [val isKindOfClass:[NSNumber class]]) {
        float op = [(NSNumber *)val floatValue];
        if (additive) *opacity += op;
        else *opacity = op;
        return YES;
    } else if (cornerRadius && [kp isEqualToString:@"cornerRadius"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat cr = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) *cornerRadius += cr;
        else *cornerRadius = cr;
        return YES;
    }
    return NO;
}

static void effectiveLayerGeometry(CALayer *layer, id updatedPM, id updatedVal,
                                   CGRect *outBounds, CGPoint *outPos,
                                   float *outOpacity, CGFloat *outCornerRadius) {
    CGRect effBounds = layer ? layer.bounds : CGRectZero;
    CGPoint effPos = layer ? layer.position : CGPointZero;
    float effOpacity = layer ? layer.opacity : 0.0f;
    CGFloat effCR = layer ? layer.cornerRadius : 0.0;

    if (layer) {
        SEL modsSel = NSSelectorFromString(@"presentationModifiers");
        NSArray *mods = nil;
        if ([layer respondsToSelector:modsSel]) {
            NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
            mods = getMods ? getMods(layer, modsSel) : nil;
        }

        BOOL appliedUpdatedPM = NO;
        // Pass 1: non-additive overrides.
        for (id modifier in mods) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
            if ([pm additive]) continue;
            BOOL isUpdated = (modifier == updatedPM && updatedVal != nil);
            if (isUpdated) appliedUpdatedPM = YES;
            id val = isUpdated ? updatedVal : [pm value];
            applyModifierValueToGeometry([pm keyPath], val, NO, &effBounds, &effPos, &effOpacity, &effCR);
        }
        if (updatedPM && updatedVal && !appliedUpdatedPM) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)updatedPM;
            if (![pm additive]) {
                applyModifierValueToGeometry([pm keyPath], updatedVal, NO, &effBounds, &effPos, &effOpacity, &effCR);
                appliedUpdatedPM = YES;
            }
        }
        // Pass 2: additive deltas.
        for (id modifier in mods) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
            if (![pm additive]) continue;
            BOOL isUpdated = (modifier == updatedPM && updatedVal != nil);
            if (isUpdated) appliedUpdatedPM = YES;
            id val = isUpdated ? updatedVal : [pm value];
            applyModifierValueToGeometry([pm keyPath], val, YES, &effBounds, &effPos, &effOpacity, &effCR);
        }
        if (updatedPM && updatedVal && !appliedUpdatedPM) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)updatedPM;
            if ([pm additive]) {
                applyModifierValueToGeometry([pm keyPath], updatedVal, YES, &effBounds, &effPos, &effOpacity, &effCR);
            }
        }
    }

    if (effBounds.size.width < 0.0) effBounds.size.width = 0.0;
    if (effBounds.size.height < 0.0) effBounds.size.height = 0.0;
    if (effCR < 0.0) effCR = 0.0;

    if (outBounds) *outBounds = effBounds;
    if (outPos) *outPos = effPos;
    if (outOpacity) *outOpacity = effOpacity;
    if (outCornerRadius) *outCornerRadius = effCR;
}

// Compute non-additive target geometry (model + non-additive PMs, ignoring decaying additive
// spring deltas) for primary-vs-secondary bubble classification so swapping bubbles classify as
// floating on frame 0 instead of waiting for additive spring offsets to decay.
static void targetLayerGeometry(CALayer *layer, id updatedPM, id updatedVal,
                                CGRect *outBounds, CGPoint *outPos) {
    CGRect targetBounds = layer ? layer.bounds : CGRectZero;
    CGPoint targetPos = layer ? layer.position : CGPointZero;
    float dummyOpacity = 0.0f;

    if (layer) {
        SEL modsSel = NSSelectorFromString(@"presentationModifiers");
        NSArray *mods = nil;
        if ([layer respondsToSelector:modsSel]) {
            NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
            mods = getMods ? getMods(layer, modsSel) : nil;
        }
        BOOL appliedUpdatedPM = NO;
        for (id modifier in mods) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
            if ([pm additive]) continue;
            BOOL isUpdated = (modifier == updatedPM && updatedVal != nil);
            if (isUpdated) appliedUpdatedPM = YES;
            id val = isUpdated ? updatedVal : [pm value];
            applyModifierValueToGeometry([pm keyPath], val, NO, &targetBounds, &targetPos, &dummyOpacity, NULL);
        }
        if (updatedPM && updatedVal && !appliedUpdatedPM) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)updatedPM;
            if (![pm additive])
                applyModifierValueToGeometry([pm keyPath], updatedVal, NO, &targetBounds, &targetPos, &dummyOpacity, NULL);
        }
        if (targetBounds.size.width <= 0.5) {
            CGRect effBounds = CGRectZero;
            CGPoint effPos = CGPointZero;
            effectiveLayerGeometry(layer, updatedPM, updatedVal, &effBounds, &effPos, NULL, NULL);
            if (effBounds.size.width > 0.5) {
                targetBounds = effBounds;
                targetPos = effPos;
            }
        }
    }

    if (targetBounds.size.width < 0.0) targetBounds.size.width = 0.0;
    if (targetBounds.size.height < 0.0) targetBounds.size.height = 0.0;
    if (outBounds) *outBounds = targetBounds;
    if (outPos) *outPos = targetPos;
}

static BOOL earsEnabledForCurrentConfig(void) {
    return matchCornerRadiusEnabled || configuredEarRadius > 0.0;
}

static CGFloat desiredEarRadiusForCornerRadius(CGFloat cr) {
    if (matchCornerRadiusEnabled)
        return (cr > 0.0) ? cr : 0.0;
    return configuredEarRadius;
}

static NSScreen *hostingScreenForLayer(CALayer *layer) {
    for (CALayer *cur = layer; cur; cur = cur.superlayer) {
        if ([cur.delegate isKindOfClass:[NSView class]]) {
            NSWindow *w = ((NSView *)cur.delegate).window;
            if (w && w.screen) return w.screen;
            if (w) {
                CGFloat midX = NSMidX(w.frame);
                for (NSScreen *s in [NSScreen screens]) {
                    if (midX >= NSMinX(s.frame) && midX <= NSMaxX(s.frame))
                        return s;
                }
            }
        }
    }
    return [NSScreen mainScreen] ?: [[NSScreen screens] firstObject];
}

static CGFloat hardwareNotchEarScaleForLayer(CALayer *pill, CGRect effBounds, CGPoint effPos) {
    if (!pill || effBounds.size.width < 1.0 || effBounds.size.height < 1.0) return 1.0;
    NSScreen *screen = hostingScreenForLayer(pill);
    if (!screen) return 1.0;

    // Real hardware notch dimensions (safeAreaInsets / auxiliaryTop*Area are untouched by ScreenHooks).
    CGFloat notchH = screen.safeAreaInsets.top;
    if (notchH <= 0.5) return 1.0;
    NSRect auxL = screen.auxiliaryTopLeftArea;
    NSRect auxR = screen.auxiliaryTopRightArea;
    if (auxL.size.width <= 0.0 || auxR.size.width <= 0.0) return 1.0;

    CGFloat notchLeft = NSMaxX(auxL) - screen.frame.origin.x;
    CGFloat notchRight = NSMinX(auxR) - screen.frame.origin.x;
    CGFloat notchW = notchRight - notchLeft;
    if (notchW <= 1.0) return 1.0;

    CGFloat pillLeft = effPos.x - pill.anchorPoint.x * effBounds.size.width;
    CGFloat pillCenterX = pillLeft + effBounds.size.width * 0.5;
    CGFloat notchCenterX = (notchLeft + notchRight) * 0.5;
    if (fabs(pillCenterX - notchCenterX) > 24.0)
        return 1.0;

    BOOL flipped = isLayerFlipped(pill);
    CGFloat screenTopY = flipped ? fmax(0.0, -effPos.y) : effBounds.size.height;
    CGFloat visibleH = flipped ? fmax(0.0, effBounds.size.height - screenTopY) : effBounds.size.height;

    // No software ears while idle inside the physical hardware notch; smoothly ramp in as an
    // activity/island expands past the hardware notch silhouette.
    CGFloat excessW = fmax(0.0, effBounds.size.width - (notchW + 2.5));
    CGFloat excessH = fmax(0.0, visibleH - (notchH + 2.5));
    if (excessW <= 0.0 && excessH <= 0.0)
        return 0.0;
    return fmin(1.0, fmax(excessW / 16.0, excessH / 10.0));
}

static void computeEarRadiiForLayer(CALayer *pill, CGRect effBounds, CGPoint effPos, CGFloat effCR,
                                    CGFloat *outLeftR, CGFloat *outRightR) {
    CGFloat baseR = desiredEarRadiusForCornerRadius(effCR) * hardwareNotchEarScaleForLayer(pill, effBounds, effPos);
    CGFloat leftR = baseR;
    CGFloat rightR = baseR;
    if (leftR > 0.0 && pill && effBounds.size.width >= 1.0 && isMetaballContainerLayer(pill.superlayer)) {
        CGFloat pillLeft = effPos.x - pill.anchorPoint.x * effBounds.size.width;
        CGFloat pillRight = pillLeft + effBounds.size.width;
        NSArray<CALayer *> *siblings = pill.superlayer.sublayers;
        for (CALayer *sib in siblings) {
            if (sib == pill || sib.hidden || !isEarHostPillLayer(sib))
                continue;
            CGRect sibBounds = CGRectZero;
            CGPoint sibPos = CGPointZero;
            float sibOpacity = 0.0f;
            effectiveLayerGeometry(sib, nil, nil, &sibBounds, &sibPos, &sibOpacity, NULL);
            if (sibOpacity <= 0.01f || sibBounds.size.width < 1.0 || sibBounds.size.height < 1.0 ||
                !isPillBackgroundVisible(sib, nil, nil))
                continue;

            CGFloat sibLeft = sibPos.x - sib.anchorPoint.x * sibBounds.size.width;
            CGFloat sibRight = sibLeft + sibBounds.size.width;

            // Clamp facing ears whenever a visible sibling pill sits adjacent to (or overlaps) this side
            // so the two pills keep at least kSplitEarMinGap pt of clean channel inside the metaball filter.
            if (sibRight > pillRight + 0.5) {
                CGFloat gap = sibLeft - pillRight;
                CGFloat allowed = fmax(0.0, (gap - kSplitEarMinGap) * 0.5);
                if (allowed < rightR) rightR = allowed;
            }
            if (sibLeft < pillLeft - 0.5) {
                CGFloat gap = pillLeft - sibRight;
                CGFloat allowed = fmax(0.0, (gap - kSplitEarMinGap) * 0.5);
                if (allowed < leftR) leftR = allowed;
            }
        }
    }
    if (outLeftR) *outLeftR = leftR;
    if (outRightR) *outRightR = rightR;
}

static void syncTopOverlayGeometry(CALayer *pill, CGRect bounds, CGPoint pos,
                                   float opacity, BOOL hidden, BOOL bgVisible, CGFloat cr,
                                   CGFloat leftR, CGFloat rightR, BOOL floatSecondary) {
    if (!pill) return;
    NITopOverlayAttachment *ov = objc_getAssociatedObject(pill, kTopOverlayKey);
    if (!ov) return;

    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;
    BOOL active = squareTopCornersEnabled && earsEnabledForCurrentConfig() &&
                  isEarHostPillLayer(pill) && !floatSecondary;
    if (!active) {
        origSetHidden(ov->overlay, @selector(setHidden:), YES);
        if (ov->clearedMasksToBounds) {
            ov->clearedMasksToBounds = NO;
            origSetMasksToBounds(pill, @selector(setMasksToBounds:), YES);
        }
        return;
    }

    // The metaball pill layer is a pure solid-black fill (contents == nil) whose top corners are
    // squared natively via maskedCorners + top bleed. Disabling masksToBounds preserves its rounded
    // bottom corners while letting the concave ear subpaths extend to [-leftR .. width+rightR] and
    // inherit all native position/transform/opacity animations without clipping.
    if (pill.masksToBounds) {
        ov->clearedMasksToBounds = YES;
        origSetMasksToBounds(pill, @selector(setMasksToBounds:), NO);
    }

    if (ov->overlay.superlayer != pill)
        origAddSublayer(pill, @selector(addSublayer:), ov->overlay);

    BOOL flipped = isLayerFlipped(pill);
    CGFloat screenTopY = flipped ? fmax(0.0, -pos.y) : height;
    BOOL docked = (savedTopShift(pill) > 0.0) || (flipped && pos.y <= -0.5);
    BOOL hasEars = (leftR > 0.001 || rightR > 0.001);
    BOOL shouldHide = (!hasEars || width < 1.0 || height < 1.0 || !docked || hidden || opacity <= 0.001f || !bgVisible);

    if (!shouldHide &&
        (ov->flipped != flipped ||
         fabs(ov->width - width) > 0.001 ||
         fabs(ov->height - height) > 0.001 ||
         fabs(ov->cornerRadius - cr) > 0.001 ||
         fabs(ov->leftRadius - leftR) > 0.001 ||
         fabs(ov->rightRadius - rightR) > 0.001 ||
         fabs(ov->screenTopY - screenTopY) > 0.001 ||
         !ov->overlay.path)) {
        ov->flipped = flipped;
        ov->width = width;
        ov->height = height;
        ov->cornerRadius = cr;
        ov->leftRadius = leftR;
        ov->rightRadius = rightR;
        ov->screenTopY = screenTopY;

        origSetBounds(ov->overlay, @selector(setBounds:), CGRectMake(0.0, 0.0, width, height));
        origSetPosition(ov->overlay, @selector(setPosition:), CGPointZero);
        CGPathRef path = createConcaveEarsPath(width, height, cr, leftR, rightR, screenTopY, flipped);
        ov->overlay.path = path;
        if (path) CGPathRelease(path);
    }

    origSetHidden(ov->overlay, @selector(setHidden:), shouldHide);
}

// The blend is applied to the group after both pill shapes have been drawn.
// Keep the filter slot (including its name and animated inputs), but disable
// the blur on a private copy. Never change a filter shared with other views.
static void updateFloatingMergeBlur(CALayer *group, NSArray<CALayer *> *siblings, BOOL wasMergeGroup) {
    if (!group) return;
    BOOL merging = objc_getAssociatedObject(group, kMetaballContainerKey) != nil;
    if (!merging && !wasMergeGroup) return;
    NSArray *filters = group.filters;
    NSUInteger pills = 0;
    if (merging && squareTopCornersEnabled && floatingBubblesEnabled) {
        for (CALayer *child in siblings) {
            // Both shapes are present before the second one's bounds settle.
            if (!isCenterHUDPillLayer(child)) continue;
            if (++pills == 2) break;
        }
    }

    NSMutableArray *updated = nil;
    BOOL lookingForBlur = NO;
    // Only the nearest blur feeding the threshold contributes to the merge.
    for (NSUInteger index = filters.count; index > 0; --index) {
        NSUInteger i = index - 1;
        id<NICAFilter> current = filters[i];
        if (isAlphaThreshold(current)) {
            lookingForBlur = pills >= 2;
            continue;
        }
        if (![current respondsToSelector:@selector(type)] ||
            ![[current type] isEqualToString:@"gaussianBlur"]) continue;
        BOOL mergeBlur = lookingForBlur;
        lookingForBlur = NO;
        id original = objc_getAssociatedObject(current, kOriginalMergeBlur);
        id replacement = nil;
        if (!mergeBlur) {
            replacement = original;
        } else if (!original && [current respondsToSelector:@selector(isEnabled)] && [current isEnabled] &&
                   [current respondsToSelector:@selector(mutableCopyWithZone:)]) {
            id<NICAFilter> copy = [(id)current mutableCopy];
            if (copy == current || ![copy respondsToSelector:@selector(setEnabled:)]) continue;
            [copy setEnabled:NO];
            objc_setAssociatedObject(copy, kOriginalMergeBlur, current, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            replacement = copy;
        }
        if (replacement) {
            if (!updated) updated = [filters mutableCopy];
            updated[i] = replacement;
        }
    }
    if (!updated) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    origSetFilters(group, @selector(setFilters:), updated);
    [CATransaction commit];
    if (pills >= 2 && !atomic_exchange(&loggedFloatingBlur, true))
        os_log(cornerLog, "Floating bubbles: disabled shared merge blur on two HUD pills");
}

static void syncSiblingTopOverlays(CALayer *pill) {
    if (!pill || !isMetaballContainerLayer(pill.superlayer)) return;
    NSArray<CALayer *> *siblings = [pill.superlayer.sublayers copy];
    // A child can disappear via removeFromSuperlayer without a setSublayers: call.
    updateFloatingMergeBlur(pill.superlayer, siblings, NO);
    for (CALayer *sib in siblings) {
        if (sib == pill) continue;
        if (objc_getAssociatedObject(sib, kTopOverlayKey) != nil)
            syncTopOverlayForLayerWithSiblings(sib, nil, nil, NO);
    }
}

static BOOL ensureTopOverlayAttachmentForLayer(CALayer *pill) {
    if (!pill || !squareTopCornersEnabled || !earsEnabledForCurrentConfig() || !isEarHostPillLayer(pill))
        return NO;

    NITopOverlayAttachment *ov = objc_getAssociatedObject(pill, kTopOverlayKey);
    if (!ov) {
        ov = [NITopOverlayAttachment new];
        ov->width = -1.0;
        ov->height = -1.0;
        ov->cornerRadius = -1.0;
        ov->leftRadius = -1.0;
        ov->rightRadius = -1.0;
        ov->screenTopY = -1.0;

        CGColorRef black = CGColorCreateGenericRGB(0.0, 0.0, 0.0, 1.0);
        ov->overlay = [CAShapeLayer layer];
        ov->overlay.name = @"LarpNotchTopOverlay";
        ov->overlay.anchorPoint = CGPointZero;
        ov->overlay.position = CGPointZero;
        ov->overlay.masksToBounds = NO;
        ov->overlay.fillColor = black;
        ov->overlay.actions = overlayNoActionsDict();
        CGColorRelease(black);

        objc_setAssociatedObject(pill, kTopOverlayKey, ov, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return (ov->overlay.superlayer != pill);
}

static void syncTopOverlayForLayerWithSiblings(CALayer *pill, id updatedPM, id updatedVal, BOOL syncSiblings) {
    if (!pill) return;
    if (objc_getAssociatedObject(pill, kTopOverlayKey) != nil) {
        CGRect effBounds = CGRectZero;
        CGPoint effPos = CGPointZero;
        float effOpacity = 0.0f;
        CGFloat effCR = 0.0;
        effectiveLayerGeometry(pill, updatedPM, updatedVal, &effBounds, &effPos, &effOpacity, &effCR);
        BOOL floatSec = shouldFloatSecondaryLayerWithUpdatedPM(pill, updatedPM, updatedVal);
        BOOL bgVisible = isPillBackgroundVisible(pill, updatedPM, updatedVal);
        CGFloat leftR = 0.0, rightR = 0.0;
        computeEarRadiiForLayer(pill, effBounds, effPos, effCR, &leftR, &rightR);
        syncTopOverlayGeometry(pill, effBounds, effPos, effOpacity, pill.hidden, bgVisible, effCR, leftR, rightR, floatSec);
    }
    if (syncSiblings)
        syncSiblingTopOverlays(pill);
}

static void ensureAndSyncTopOverlayForLayer(CALayer *pill) {
    if (!pill || !squareTopCornersEnabled || !earsEnabledForCurrentConfig() || shouldFloatSecondaryLayer(pill)) {
        syncTopOverlayForLayerWithSiblings(pill, nil, nil, YES);
        return;
    }
    if (!isEarHostPillLayer(pill))
        return;

    BOOL newlyAttached = ensureTopOverlayAttachmentForLayer(pill);
    syncTopOverlayForLayerWithSiblings(pill, nil, nil, YES);
    if (newlyAttached && !atomic_load(&loggedOverlay) && !atomic_exchange(&loggedOverlay, true)) {
        os_log(cornerLog,
               "Attached concave ears overlay on %{public}s (name=%{public}@, super=%{public}s, superMasksToBounds=%d, masksToBounds=%d, isGeometryFlipped=%d, contentsAreFlipped=%d, earRadius=%.1f pt)",
               class_getName(object_getClass(pill)),
               pill.name ?: @"(null)",
               pill.superlayer ? class_getName(object_getClass(pill.superlayer)) : "(null)",
               pill.superlayer ? pill.superlayer.masksToBounds : 0,
               pill.masksToBounds,
               pill.isGeometryFlipped,
               isLayerFlipped(pill),
               configuredEarRadius);
    }
}

static BOOL isCampoSDFElementLayer(CALayer *layer);
static NICampoSDFState *campoSDFStateForLayer(CALayer *layer, BOOL createIfMissing);
static CGFloat campoBleedPosYDelta(CALayer *layer, CGFloat bleed);
static void logCampoSDFBleedOnce(CALayer *layer, CGFloat origY, CGFloat bledY, CGFloat bledH);
static void syncCampoSDFPresentationModifiers(CALayer *layer, NICampoSDFState *st, BOOL applyBleed);
static void applyCampoSDFTopBleedIfNeeded(CALayer *layer);
static void removeCampoSDFTopBleedIfNeeded(CALayer *layer);

static void applySquareTopCorners(CALayer *layer) {
    if (!squareTopCornersEnabled) return;
    if (isCampoSDFElementLayer(layer)) {
        applyCampoSDFTopBleedIfNeeded(layer);
        return;
    }
    if (shouldFloatSecondaryLayer(layer)) {
        trackLayer(layer);
        if (isCenterHUDPillLayer(layer)) {
            CACornerMask allCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                      kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
            if (layer.maskedCorners != allCorners)
                origSetMaskedCorners(layer, @selector(setMaskedCorners:), allCorners);
        }
        syncTopOverlayForLayerWithSiblings(layer, nil, nil, YES);
        undockLayerIfNeeded(layer);
        return;
    }
    if (!isCenterHUDPillLayer(layer)) {
        if ([layer.delegate isKindOfClass:NSView.class] &&
            isCenterHUDEventRegionView((NSView *)layer.delegate)) {
            trackLayer(layer);
            dockViewToTopIfNeeded((NSView *)layer.delegate, layer);
        }
        return;
    }
    trackLayer(layer);
    BOOL contentsFlipped = NO;
    CACornerMask mask = bottomCornersForLayer(layer, &contentsFlipped);
    if (layer.maskedCorners != mask)
        origSetMaskedCorners(layer, @selector(setMaskedCorners:), mask);
    dockLayerToTopIfNeeded(layer);
    ensureAndSyncTopOverlayForLayer(layer);
    if (!atomic_load(&loggedMatch) && !atomic_exchange(&loggedMatch, true)) {
        os_log(cornerLog,
               "Squared top corners on %{public}s (name=%{public}@): isGeometryFlipped=%d contentsAreFlipped=%d maskedCorners=0x%lx",
               class_getName(object_getClass(layer)),
               layer.name ?: @"(null)",
               layer.isGeometryFlipped,
               contentsFlipped,
               (unsigned long)mask);
    }
}

static void niSetCornerCurve(CALayer *self, SEL cmd, CALayerCornerCurve curve) {
    origSetCornerCurve(self, cmd, curve);
    applySquareTopCorners(self);
}

static void niSetCornerRadius(CALayer *self, SEL cmd, CGFloat radius) {
    origSetCornerRadius(self, cmd, radius);
    applySquareTopCorners(self);
}

static void niSetMaskedCorners(CALayer *self, SEL cmd, CACornerMask corners) {
    if (squareTopCornersEnabled && isCenterHUDPillLayer(self) && !shouldFloatSecondaryLayer(self)) {
        trackLayer(self);
        BOOL contentsFlipped = NO;
        CACornerMask mask = bottomCornersForLayer(self, &contentsFlipped);
        origSetMaskedCorners(self, cmd, mask);
        if (!atomic_load(&loggedMatch) && !atomic_exchange(&loggedMatch, true)) {
            os_log(cornerLog,
                   "Squared top corners on %{public}s (name=%{public}@): isGeometryFlipped=%d contentsAreFlipped=%d maskedCorners=0x%lx",
                   class_getName(object_getClass(self)),
                   self.name ?: @"(null)",
                   self.isGeometryFlipped,
                   contentsFlipped,
                   (unsigned long)mask);
        }
        return;
    }
    origSetMaskedCorners(self, cmd, corners);
}

static void niSetMasksToBounds(CALayer *self, SEL cmd, BOOL flag) {
    if (flag && squareTopCornersEnabled && earsEnabledForCurrentConfig() &&
        objc_getAssociatedObject(self, kTopOverlayKey) != nil && isEarHostPillLayer(self) &&
        !shouldFloatSecondaryLayer(self)) {
        NITopOverlayAttachment *ov = objc_getAssociatedObject(self, kTopOverlayKey);
        ov->clearedMasksToBounds = YES;
        origSetMasksToBounds(self, cmd, NO);
        return;
    }
    origSetMasksToBounds(self, cmd, flag);
}

static void niSetHidden(CALayer *self, SEL cmd, BOOL hidden) {
    origSetHidden(self, cmd, hidden);
    if (objc_getAssociatedObject(self, kTopOverlayKey) != nil || isEarHostPillLayer(self))
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
}

static void niSetOpacity(CALayer *self, SEL cmd, float opacity) {
    origSetOpacity(self, cmd, opacity);
    if (objc_getAssociatedObject(self, kTopOverlayKey) != nil || isEarHostPillLayer(self))
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
}

static void niSetBackgroundColor(CALayer *self, SEL cmd, CGColorRef color) {
    objc_setAssociatedObject(self, kBgExplicitlySetKey, @YES, OBJC_ASSOCIATION_COPY_NONATOMIC);
    origSetBackgroundColor(self, cmd, color);
    if (objc_getAssociatedObject(self, kTopOverlayKey) != nil || isEarHostPillLayer(self))
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
}

static void handleInsertedSublayer(CALayer *sublayer) {
    if (!sublayer) return;
    applySquareTopCorners(sublayer);
    if (isMetaballContainerLayer(sublayer)) {
        NSArray<CALayer *> *subs = [sublayer.sublayers copy];
        for (CALayer *child in subs) {
            if (isCenterHUDPillLayer(child))
                applySquareTopCorners(child);
        }
    }
}

static void niAddSublayer(CALayer *self, SEL cmd, CALayer *sublayer) {
    origAddSublayer(self, cmd, sublayer);
    handleInsertedSublayer(sublayer);
}

static void niInsertSublayerAtIndex(CALayer *self, SEL cmd, CALayer *sublayer, unsigned int idx) {
    origInsertSublayerAtIndex(self, cmd, sublayer, idx);
    handleInsertedSublayer(sublayer);
}

static void niInsertSublayerBelow(CALayer *self, SEL cmd, CALayer *sublayer, CALayer *sibling) {
    origInsertSublayerBelow(self, cmd, sublayer, sibling);
    handleInsertedSublayer(sublayer);
}

static void niInsertSublayerAbove(CALayer *self, SEL cmd, CALayer *sublayer, CALayer *sibling) {
    origInsertSublayerAbove(self, cmd, sublayer, sibling);
    handleInsertedSublayer(sublayer);
}

static void niSetSublayers(CALayer *self, SEL cmd, NSArray<CALayer *> *sublayers) {
    origSetSublayers(self, cmd, sublayers);
    updateFloatingMergeBlur(self, sublayers, NO);
    if (objc_getAssociatedObject(self, kTopOverlayKey) != nil)
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
    if (!sublayers || sublayers.count == 0) return;
    NSArray<CALayer *> *snapshot = [sublayers copy];
    for (CALayer *sub in snapshot)
        handleInsertedSublayer(sub);
}

static void niSetFilters(CALayer *self, SEL cmd, NSArray *filters) {
    origSetFilters(self, cmd, filters);
    BOOL isMetaball = filtersContainAlphaThreshold(filters);
    BOOL wasMetaball = objc_getAssociatedObject(self, kMetaballContainerKey) != nil;
    objc_setAssociatedObject(self, kMetaballContainerKey,
                             isMetaball ? @YES : nil,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    if (isMetaball || wasMetaball) updateFloatingMergeBlur(self, self.sublayers, wasMetaball);
    if (isMetaball && !wasMetaball) {
        NSArray<CALayer *> *subs = [self.sublayers copy];
        for (CALayer *sub in subs) {
            if (isCenterHUDPillLayer(sub))
                applySquareTopCorners(sub);
        }
    }
}

static void niViewSetFrame(NSView *self, SEL cmd, NSRect frame) {
    CALayer *campoLayer = self.layer;
    NSWindow *selfWin = self.window;
    if (!inDockedViewFrameUpdate &&
        (!selfWin || selfWin.frame.size.height > 100.0) &&
        isCampoSDFElementLayer(campoLayer)) {
        trackLayer(campoLayer);
        NICampoSDFState *st = campoSDFStateForLayer(campoLayer, YES);
        st->hostView = self;
        if (squareTopCornersEnabled) {
            if (frame.size.width > 0.5 && frame.size.height > 0.5) {
                CGFloat origY = frame.origin.y;
                CGFloat bleed = kCampoSDFTopBleed;
                if (self.isFlipped)
                    frame.origin.y -= bleed;
                frame.size.height += bleed;
                st->modelBled = YES;
                st->viewBled = YES;
                st->bleed = bleed;
                st->appliedPosDelta = campoBleedPosYDelta(campoLayer, bleed);
                BOOL prev = inDockedViewFrameUpdate;
                inDockedViewFrameUpdate = YES;
                origViewSetFrame(self, cmd, frame);
                inDockedViewFrameUpdate = prev;
                st->lastBledPosY = campoLayer.position.y;
                st->lastBledHeight = campoLayer.bounds.size.height;
                syncCampoSDFPresentationModifiers(campoLayer, st, YES);
                logCampoSDFBleedOnce(campoLayer, origY, frame.origin.y, frame.size.height);
                return;
            }
            st->modelBled = NO;
            st->viewBled = NO;
            st->bleed = 0.0;
            st->appliedPosDelta = 0.0;
            st->lastBledPosY = 0.0;
            st->lastBledHeight = 0.0;
            BOOL prev = inDockedViewFrameUpdate;
            inDockedViewFrameUpdate = YES;
            origViewSetFrame(self, cmd, frame);
            inDockedViewFrameUpdate = prev;
            syncCampoSDFPresentationModifiers(campoLayer, st, NO);
            return;
        }
    }
    if (squareTopCornersEnabled && !inDockedViewFrameUpdate) {
        CALayer *layer = self.layer;
        CGFloat ext = topExtensionForLayer(layer);
        BOOL floatSec = shouldFloatSecondaryView(self, frame);
        if (frame.size.width > 0.0 && frame.size.height > 0.0 &&
            isDockableTopYForExt(frame.origin.y, ext) && isDockableCenterHUDView(self) &&
            !floatSec) {
            if (layer && isCenterHUDPillLayer(layer)) {
                CACornerMask mask = bottomCornersForLayer(layer, NULL);
                if (layer.maskedCorners != mask)
                    origSetMaskedCorners(layer, @selector(setMaskedCorners:), mask);
            }
            applyDockedViewFrame(self, layer, frame, ext);
            ensureAndSyncTopOverlayForLayer(layer);
            syncSiblingTopOverlays(layer);
            return;
        }
        if (floatSec && isDockableCenterHUDView(self)) {
            if (isViewAlreadyDocked(self)) {
                CGFloat prevShift = layer ? savedTopShift(layer) : 0.0;
                if (prevShift > 0.0 && isDockedYForExt(frame.origin.y, ext)) {
                    frame.origin.y = savedOrigY(layer);
                    frame.size.height = fmax(0.0, frame.size.height - prevShift);
                }
                setViewDocked(self, NO);
            }
            if (layer) {
                setSavedTopShift(layer, 0.0);
                setSavedOrigY(layer, 0.0, NO);
                restorePresentationModifiersForUndockSkipping(layer, nil);
                restoreSecondaryCornerAndOverlayState(layer);
            }
        } else if (isViewAlreadyDocked(self) &&
            (frame.size.width <= 0.0 || frame.size.height <= 0.0 || !isDockedYForExt(frame.origin.y, ext))) {
            setViewDocked(self, NO);
            if (layer) {
                setSavedTopShift(layer, 0.0);
                setSavedOrigY(layer, 0.0, NO);
                NILayerPMState *state = pmStateForLayer(layer, NO);
                if (state && !state->hasRawPosY && state->hasRawHeight)
                    syncBoundsModifiersForLayer(layer, state, 0.0, NO);
            }
        }
    }
    origViewSetFrame(self, cmd, frame);
    if (self.layer) syncTopOverlayForLayerWithSiblings(self.layer, nil, nil, YES);
}

static void niSetPosition(CALayer *self, SEL cmd, CGPoint pos) {
    if (!inDockedViewFrameUpdate && isCampoSDFElementLayer(self)) {
        trackLayer(self);
        if (squareTopCornersEnabled) {
            NICampoSDFState *st = campoSDFStateForLayer(self, YES);
            if (st->modelBled) {
                BOOL alreadyBledPos = NO;
                if (st->viewBled) {
                    NSView *view = st->hostView;
                    if (!view && [self.delegate isKindOfClass:NSView.class])
                        view = (NSView *)self.delegate;
                    if (view && view.layer == self) {
                        NSRect vf = view.frame;
                        CGFloat expectedPosY = vf.origin.y + self.anchorPoint.y * vf.size.height;
                        if (fabs(pos.y - expectedPosY) < 0.05)
                            alreadyBledPos = YES;
                    }
                }
                if (!alreadyBledPos && st->hasRawPMPosY &&
                    fabs(pos.y - (st->rawPMPosY + st->appliedPosDelta)) < 0.05) {
                    alreadyBledPos = YES;
                }
                if (!alreadyBledPos) {
                    CGFloat posDelta = campoBleedPosYDelta(self, st->bleed);
                    pos.y += posDelta;
                    st->appliedPosDelta = posDelta;
                }
                st->lastBledPosY = pos.y;
                origSetPosition(self, cmd, pos);
                return;
            }
            if (self.bounds.size.width > 0.5 && self.bounds.size.height > 0.5) {
                CGFloat bleed = kCampoSDFTopBleed;
                CGFloat posDelta = campoBleedPosYDelta(self, bleed);
                CGFloat origY = pos.y;
                pos.y += posDelta;
                CGRect b = self.bounds;
                b.size.height += bleed;
                st->modelBled = YES;
                st->viewBled = NO;
                st->bleed = bleed;
                st->appliedPosDelta = posDelta;
                st->lastBledPosY = pos.y;
                st->lastBledHeight = b.size.height;
                origSetBounds(self, @selector(setBounds:), b);
                origSetPosition(self, cmd, pos);
                syncCampoSDFPresentationModifiers(self, st, YES);
                logCampoSDFBleedOnce(self, origY, pos.y, b.size.height);
                return;
            }
        }
    }
    if (squareTopCornersEnabled && !inDockedViewFrameUpdate && isDockableCenterHUDLayer(self) && self.anchorPoint.y == 0.0) {
        CGRect targetBounds = CGRectZero;
        targetLayerGeometry(self, nil, nil, &targetBounds, NULL);
        BOOL floatSec = floatingBubblesEnabled && isSecondaryBubbleLayerWithGeom(self, pos.x, targetBounds.size.width);
        CGFloat ext = topExtensionForLayer(self);
        CGFloat prevShift = savedTopShift(self);
        if (!floatSec && isDockableTopYForExt(pos.y, ext)) {
            if (self.bounds.size.width > 0.0 && self.bounds.size.height > 0.0) {
                CGFloat origY = pos.y;
                CGFloat shift = origY + ext;
                pos.y = -ext;
                trackLayer(self);
                if (isCenterHUDPillLayer(self)) {
                    CACornerMask mask = bottomCornersForLayer(self, NULL);
                    if (self.maskedCorners != mask)
                        origSetMaskedCorners(self, @selector(setMaskedCorners:), mask);
                }
                setSavedOrigY(self, origY, YES);
                if (shift != prevShift) {
                    setSavedTopShift(self, shift);
                    adjustBoundsHeightByDelta(self, shift - prevShift);
                }
                origSetPosition(self, cmd, pos);
                syncAttachedPresentationModifiersForDocking(self, shift, prevShift, ext);
                ensureAndSyncTopOverlayForLayer(self);
                syncSiblingTopOverlays(self);
                logDockOnce(class_getName(object_getClass(self)), self.name, origY, pos.y, self.bounds.size.height, ext);
                return;
            }
        } else if (floatSec) {
            if (prevShift > 0.0) {
                CGFloat origY = savedOrigY(self);
                if (isDockedYForExt(pos.y, ext))
                    pos.y = origY;
                if ([self.delegate isKindOfClass:NSView.class])
                    setViewDocked((NSView *)self.delegate, NO);
                setSavedTopShift(self, 0.0);
                setSavedOrigY(self, 0.0, NO);
                adjustBoundsHeightByDelta(self, -prevShift);
            }
            restorePresentationModifiersForUndockSkipping(self, nil);
            restoreSecondaryCornerAndOverlayState(self);
        } else if (prevShift > 0.0 && !isDockedYForExt(pos.y, ext)) {
            setSavedTopShift(self, 0.0);
            setSavedOrigY(self, 0.0, NO);
            adjustBoundsHeightByDelta(self, -prevShift);
            NILayerPMState *state = pmStateForLayer(self, NO);
            if (state && !state->hasRawPosY && state->hasRawHeight)
                syncBoundsModifiersForLayer(self, state, 0.0, NO);
        }
    }
    origSetPosition(self, cmd, pos);
    syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
}

static void niSetBounds(CALayer *self, SEL cmd, CGRect bounds) {
    if (!inDockedViewFrameUpdate && isCampoSDFElementLayer(self)) {
        trackLayer(self);
        if (squareTopCornersEnabled) {
            NICampoSDFState *st = campoSDFStateForLayer(self, YES);
            if (bounds.size.width > 0.5 && bounds.size.height > 0.5) {
                if (st->modelBled) {
                    BOOL alreadyBledH = NO;
                    if (st->viewBled) {
                        NSView *view = st->hostView;
                        if (!view && [self.delegate isKindOfClass:NSView.class])
                            view = (NSView *)self.delegate;
                        if (view && view.layer == self && fabs(bounds.size.height - view.frame.size.height) < 0.05)
                            alreadyBledH = YES;
                    }
                    if (!alreadyBledH && st->hasRawPMHeight &&
                        fabs(bounds.size.height - (st->rawPMHeight + st->bleed)) < 0.05) {
                        alreadyBledH = YES;
                    }
                    if (!alreadyBledH)
                        bounds.size.height += st->bleed;
                    st->lastBledHeight = bounds.size.height;
                    origSetBounds(self, cmd, bounds);
                    return;
                }
                CGFloat bleed = kCampoSDFTopBleed;
                CGFloat posDelta = campoBleedPosYDelta(self, bleed);
                CGPoint pos = self.position;
                CGFloat origY = pos.y;
                pos.y += posDelta;
                bounds.size.height += bleed;
                st->modelBled = YES;
                st->viewBled = NO;
                st->bleed = bleed;
                st->appliedPosDelta = posDelta;
                st->lastBledPosY = pos.y;
                st->lastBledHeight = bounds.size.height;
                origSetPosition(self, @selector(setPosition:), pos);
                origSetBounds(self, cmd, bounds);
                syncCampoSDFPresentationModifiers(self, st, YES);
                logCampoSDFBleedOnce(self, origY, pos.y, bounds.size.height);
                return;
            }
            if (st->modelBled) {
                CGFloat appliedPosDelta = st->appliedPosDelta;
                st->modelBled = NO;
                st->viewBled = NO;
                st->bleed = 0.0;
                st->appliedPosDelta = 0.0;
                st->lastBledPosY = 0.0;
                st->lastBledHeight = 0.0;
                CGPoint pos = self.position;
                pos.y -= appliedPosDelta;
                origSetPosition(self, @selector(setPosition:), pos);
                origSetBounds(self, cmd, bounds);
                syncCampoSDFPresentationModifiers(self, st, NO);
                return;
            }
        }
    }
    BOOL shouldDockAfter = NO;
    if (squareTopCornersEnabled && !inDockedViewFrameUpdate && isDockableCenterHUDLayer(self)) {
        CGPoint targetPos = CGPointZero;
        targetLayerGeometry(self, nil, nil, NULL, &targetPos);
        BOOL floatSec = floatingBubblesEnabled && isSecondaryBubbleLayerWithGeom(self, targetPos.x, bounds.size.width);
        CGFloat shift = savedTopShift(self);
        if (floatSec) {
            if (shift > 0.0) {
                CGFloat origY = savedOrigY(self);
                CGFloat lastH = savedLastDockedHeight(self);
                if (lastH > shift && fabs(bounds.size.height - lastH) < 0.05)
                    bounds.size.height = fmax(0.0, bounds.size.height - shift);
                setSavedTopShift(self, 0.0);
                setSavedOrigY(self, 0.0, NO);
                if ([self.delegate isKindOfClass:NSView.class])
                    setViewDocked((NSView *)self.delegate, NO);
                CGPoint p = self.position;
                if (isDockedYForExt(p.y, topExtensionForLayer(self))) {
                    p.y = origY;
                    origSetPosition(self, @selector(setPosition:), p);
                }
            }
            restorePresentationModifiersForUndockSkipping(self, nil);
            restoreSecondaryCornerAndOverlayState(self);
        } else if (shift > 0.0 && bounds.size.width > 0.0 && bounds.size.height > 0.0) {
            // Avoid double-adding if AppKit is syncing from an already-docked NSView, if caller
            // mutated width on an already-docked layer.bounds, or if MenuBarCore committed an
            // already-shifted CAPresentationModifier bounds height back to the model layer.
            BOOL alreadyDockedHeight = NO;
            if ([self.delegate isKindOfClass:NSView.class] && isViewAlreadyDocked((NSView *)self.delegate)) {
                NSRect vf = ((NSView *)self.delegate).frame;
                if (fabs(bounds.size.height - vf.size.height) < 0.05)
                    alreadyDockedHeight = YES;
            }
            if (!alreadyDockedHeight) {
                CGFloat lastH = savedLastDockedHeight(self);
                if (lastH > shift && fabs(bounds.size.height - lastH) < 0.05 &&
                    fabs(bounds.size.height - self.bounds.size.height) < 0.05) {
                    alreadyDockedHeight = YES;
                } else {
                    NILayerPMState *st = pmStateForLayer(self, NO);
                    if (st && st->hasRawHeight && fabs(bounds.size.height - (st->rawHeight + shift)) < 0.05)
                        alreadyDockedHeight = YES;
                }
            }
            if (!alreadyDockedHeight)
                bounds.size.height += shift;
            setSavedLastDockedHeight(self, bounds.size.height);
        } else if (shift > 0.0 && (bounds.size.width <= 0.0 || bounds.size.height <= 0.0)) {
            CGFloat origY = savedOrigY(self);
            setSavedTopShift(self, 0.0);
            setSavedOrigY(self, 0.0, NO);
            if ([self.delegate isKindOfClass:NSView.class])
                setViewDocked((NSView *)self.delegate, NO);
            CGPoint p = self.position;
            if (isDockedYForExt(p.y, topExtensionForLayer(self))) {
                p.y = origY;
                origSetPosition(self, @selector(setPosition:), p);
            }
            NILayerPMState *state = pmStateForLayer(self, NO);
            if (state && !state->hasRawPosY && state->hasRawHeight)
                syncBoundsModifiersForLayer(self, state, 0.0, NO);
        } else if (shift <= 0.0 && bounds.size.width > 0.0 && bounds.size.height > 0.0 &&
                   self.anchorPoint.y == 0.0 &&
                   isDockableTopYForExt(self.position.y, topExtensionForLayer(self))) {
            shouldDockAfter = YES;
        }
    }
    origSetBounds(self, cmd, bounds);
    if (shouldDockAfter) {
        if (isCenterHUDPillLayer(self)) {
            CACornerMask mask = bottomCornersForLayer(self, NULL);
            if (self.maskedCorners != mask)
                origSetMaskedCorners(self, @selector(setMaskedCorners:), mask);
        }
        dockLayerModelDirectIfNeeded(self, YES);
        ensureAndSyncTopOverlayForLayer(self);
        syncSiblingTopOverlays(self);
    } else {
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
    }
}

static BOOL extractPosY(id val, NSString *kp, CGFloat *outY) {
    if (!val || !kp) return NO;
    if ([kp isEqualToString:@"position"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGPoint pt = CGPointZero;
            [(NSValue *)val getValue:&pt size:sizeof(pt)];
            if (outY) *outY = pt.y;
            return YES;
        }
    } else if ([kp isEqualToString:@"position.y"] && [val isKindOfClass:[NSNumber class]]) {
        if (outY) *outY = (CGFloat)[(NSNumber *)val doubleValue];
        return YES;
    }
    return NO;
}

static id replacePosY(id val, NSString *kp, CGFloat newY) {
    if (!val || !kp) return nil;
    if ([kp isEqualToString:@"position"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGPoint pt = CGPointZero;
            [(NSValue *)val getValue:&pt size:sizeof(pt)];
            pt.y = newY;
            return [NSValue valueWithBytes:&pt objCType:t];
        }
    } else if ([kp isEqualToString:@"position.y"] && [val isKindOfClass:[NSNumber class]]) {
        return @(newY);
    }
    return nil;
}

static BOOL extractBoundsHeight(id val, NSString *kp, CGFloat *outH) {
    if (!val || !kp) return NO;
    if ([kp isEqualToString:@"bounds"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGRect)) == 0 || strcmp(t, @encode(NSRect)) == 0)) {
            CGRect r = CGRectZero;
            [(NSValue *)val getValue:&r size:sizeof(r)];
            if (r.size.width <= 0.0 || r.size.height <= 0.0) return NO;
            if (outH) *outH = r.size.height;
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.size"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGSize)) == 0 || strcmp(t, @encode(NSSize)) == 0)) {
            CGSize s = CGSizeZero;
            [(NSValue *)val getValue:&s size:sizeof(s)];
            if (s.width <= 0.0 || s.height <= 0.0) return NO;
            if (outH) *outH = s.height;
            return YES;
        }
    } else if ([kp isEqualToString:@"bounds.size.height"] && [val isKindOfClass:[NSNumber class]]) {
        CGFloat h = (CGFloat)[(NSNumber *)val doubleValue];
        if (h <= 0.0) return NO;
        if (outH) *outH = h;
        return YES;
    }
    return NO;
}

static id replaceBoundsHeight(id val, NSString *kp, CGFloat newH) {
    if (!val || !kp) return nil;
    if ([kp isEqualToString:@"bounds"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGRect)) == 0 || strcmp(t, @encode(NSRect)) == 0)) {
            CGRect r = CGRectZero;
            [(NSValue *)val getValue:&r size:sizeof(r)];
            r.size.height = newH;
            return [NSValue valueWithBytes:&r objCType:t];
        }
    } else if ([kp isEqualToString:@"bounds.size"] && [val isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)val objCType];
        if (t && (strcmp(t, @encode(CGSize)) == 0 || strcmp(t, @encode(NSSize)) == 0)) {
            CGSize s = CGSizeZero;
            [(NSValue *)val getValue:&s size:sizeof(s)];
            s.height = newH;
            return [NSValue valueWithBytes:&s objCType:t];
        }
    } else if ([kp isEqualToString:@"bounds.size.height"] && [val isKindOfClass:[NSNumber class]]) {
        return @(newH);
    }
    return nil;
}

static BOOL isCampoSDFElementLayer(CALayer *layer) {
    if (!layer || !sdfElementLayerClass) return NO;
    if (![layer isKindOfClass:sdfElementLayerClass]) return NO;
    NSString *name = layer.name;
    if (!name || ![name hasPrefix:@"SDFElementViewDisplayItem-"])
        return NO;
    NICampoSDFState *st = objc_getAssociatedObject(layer, kCampoSDFStateKey);
    if (st && st->hostView && st->hostView.window && st->hostView.window.frame.size.height <= 100.0)
        return NO;
    for (CALayer *cur = layer; cur; cur = cur.superlayer) {
        if ([cur.delegate isKindOfClass:NSView.class]) {
            NSWindow *win = ((NSView *)cur.delegate).window;
            if (win)
                return win.frame.size.height > 100.0;
        }
    }
    return YES;
}

static NICampoSDFState *campoSDFStateForLayer(CALayer *layer, BOOL createIfMissing) {
    if (!layer) return nil;
    NICampoSDFState *st = objc_getAssociatedObject(layer, kCampoSDFStateKey);
    if (!st && createIfMissing) {
        st = [NICampoSDFState new];
        objc_setAssociatedObject(layer, kCampoSDFStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return st;
}

static CGFloat campoBleedPosYDelta(CALayer *layer, CGFloat bleed) {
    CGFloat apY = layer ? layer.anchorPoint.y : 0.5;
    return isLayerFlipped(layer) ? -(1.0 - apY) * bleed : apY * bleed;
}

static void logCampoSDFBleedOnce(CALayer *layer, CGFloat origY, CGFloat bledY, CGFloat bledH) {
    if (!atomic_load(&loggedCampoSDF) && !atomic_exchange(&loggedCampoSDF, true)) {
        os_log(cornerLog,
               "Applied Campo SDF top bleed (+%.1f pt) on %{public}s (name=%{public}@, apY=%.2f, flipped=%d): y=%.2f -> %.2f, height=%.2f pt",
               kCampoSDFTopBleed,
               class_getName(object_getClass(layer)),
               layer.name ?: @"(null)",
               layer.anchorPoint.y,
               isLayerFlipped(layer),
               origY,
               bledY,
               bledH);
    }
}

static NSArray *campoPresentationModifiersForLayer(CALayer *layer) {
    if (!layer) return nil;
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if (![layer respondsToSelector:modsSel]) return nil;
    NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
    return getMods ? [getMods(layer, modsSel) copy] : nil;
}

static BOOL campoSDFHasActiveBounds(CALayer *layer, NICampoSDFState *st, id skipModifier) {
    if (!layer) return NO;
    if (st && st->modelBled) return YES;
    if (layer.bounds.size.width > 0.5 && layer.bounds.size.height > 0.5) return YES;
    if (st && st->hasRawPMHeight && st->rawPMHeight > 0.5) return YES;
    NSArray *mods = campoPresentationModifiersForLayer(layer);
    for (id m in mods) {
        if (m == skipModifier) continue;
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)m;
        if ([pm additive]) continue;
        CGFloat h = 0.0;
        if (extractBoundsHeight([pm value], [pm keyPath], &h) && h > 0.5)
            return YES;
    }
    return NO;
}

static void syncCampoSDFPositionModifiersSkipping(CALayer *layer, NICampoSDFState *st, BOOL applyBleed, id skipModifier) {
    if (!layer || !st || !origPMSetValue) return;
    NSArray *mods = campoPresentationModifiersForLayer(layer);
    if (!mods || mods.count == 0) return;

    CGFloat posDelta = campoBleedPosYDelta(layer, kCampoSDFTopBleed);
    for (id modifier in mods) {
        if (modifier == skipModifier) continue;
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) continue;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"position"] && ![kp isEqualToString:@"position.y"])
            continue;
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding) {
            if (!applyBleed) continue;
            binding = [NIModifierBinding new];
            binding->layer = layer;
            binding->adjusted = NO;
            objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);
        }
        id curVal = [pm value];
        CGFloat curY = 0.0;
        if (!extractPosY(curVal, kp, &curY)) continue;

        if (applyBleed) {
            CGFloat rawY = curY;
            if (binding->adjusted && st->hasRawPMPosY) {
                rawY = st->rawPMPosY;
            } else if (!binding->adjusted && st->modelBled &&
                       fabs(curY - st->lastBledPosY) < 0.05 &&
                       fabs(curY - layer.position.y) < 0.05) {
                rawY = curY - st->appliedPosDelta;
            }
            st->hasRawPMPosY = YES;
            st->rawPMPosY = rawY;
            CGFloat targetY = rawY + posDelta;
            binding->adjusted = YES;
            if (fabs(targetY - curY) > 0.0001) {
                id adj = replacePosY(curVal, kp, targetY);
                if (adj) {
                    BOOL prev = inPMSetValue;
                    inPMSetValue = YES;
                    origPMSetValue(modifier, @selector(setValue:), adj);
                    inPMSetValue = prev;
                }
            }
        } else if (binding->adjusted) {
            binding->adjusted = NO;
            if (st->hasRawPMPosY && fabs(st->rawPMPosY - curY) > 0.0001) {
                id restored = replacePosY(curVal, kp, st->rawPMPosY);
                if (restored) {
                    BOOL prev = inPMSetValue;
                    inPMSetValue = YES;
                    origPMSetValue(modifier, @selector(setValue:), restored);
                    inPMSetValue = prev;
                }
            }
        }
    }
}

static void syncCampoSDFPresentationModifiers(CALayer *layer, NICampoSDFState *st, BOOL applyBleed) {
    if (!layer || !st || !origPMSetValue) return;
    NSArray *mods = campoPresentationModifiersForLayer(layer);
    if (!mods || mods.count == 0) {
        if (!applyBleed) {
            st->hasRawPMPosY = NO;
            st->hasRawPMHeight = NO;
        }
        return;
    }

    if (!applyBleed) {
        syncCampoSDFPositionModifiersSkipping(layer, st, NO, nil);
        for (id modifier in mods) {
            NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
            if (!binding || !binding->adjusted) continue;
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
            if ([pm additive]) {
                binding->adjusted = NO;
                continue;
            }
            NSString *kp = [pm keyPath];
            if (![kp isEqualToString:@"bounds"] &&
                ![kp isEqualToString:@"bounds.size"] &&
                ![kp isEqualToString:@"bounds.size.height"])
                continue;
            id curVal = [pm value];
            binding->adjusted = NO;
            if (st->hasRawPMHeight) {
                id restored = replaceBoundsHeight(curVal, kp, st->rawPMHeight);
                if (restored) {
                    BOOL prev = inPMSetValue;
                    inPMSetValue = YES;
                    origPMSetValue(modifier, @selector(setValue:), restored);
                    inPMSetValue = prev;
                }
            }
        }
        st->hasRawPMPosY = NO;
        st->hasRawPMHeight = NO;
        return;
    }

    // Pass 1: Bounds modifiers so active-bounds state is known before shifting position modifiers.
    for (id modifier in mods) {
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) continue;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"bounds"] &&
            ![kp isEqualToString:@"bounds.size"] &&
            ![kp isEqualToString:@"bounds.size.height"])
            continue;
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding) {
            binding = [NIModifierBinding new];
            binding->layer = layer;
            binding->adjusted = NO;
            objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);
        }
        id curVal = [pm value];
        CGFloat curH = 0.0;
        if (!extractBoundsHeight(curVal, kp, &curH) || curH <= 0.5) {
            binding->adjusted = NO;
            continue;
        }
        CGFloat rawH = curH;
        if (binding->adjusted && st->hasRawPMHeight) {
            rawH = st->rawPMHeight;
        } else if (!binding->adjusted && st->modelBled && st->lastBledHeight > st->bleed &&
                   fabs(curH - st->lastBledHeight) < 0.05 &&
                   fabs(curH - layer.bounds.size.height) < 0.05) {
            rawH = fmax(0.0, curH - st->bleed);
        }
        st->hasRawPMHeight = YES;
        st->rawPMHeight = rawH;
        CGFloat targetH = rawH + kCampoSDFTopBleed;
        binding->adjusted = YES;
        if (fabs(targetH - curH) > 0.0001) {
            id adj = replaceBoundsHeight(curVal, kp, targetH);
            if (adj) {
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
            }
        }
    }

    // Pass 2: Position modifiers (only when active bounds exist).
    BOOL active = campoSDFHasActiveBounds(layer, st, nil);
    syncCampoSDFPositionModifiersSkipping(layer, st, active, nil);
}

static void applyCampoSDFTopBleedIfNeeded(CALayer *layer) {
    if (!squareTopCornersEnabled || !isCampoSDFElementLayer(layer)) return;
    trackLayer(layer);
    NICampoSDFState *st = campoSDFStateForLayer(layer, YES);
    if (st->modelBled) {
        if (!st->viewBled) {
            CGFloat expectedDelta = campoBleedPosYDelta(layer, st->bleed);
            if (fabs(expectedDelta - st->appliedPosDelta) > 0.001) {
                CGPoint pos = layer.position;
                pos.y += (expectedDelta - st->appliedPosDelta);
                st->appliedPosDelta = expectedDelta;
                st->lastBledPosY = pos.y;
                origSetPosition(layer, @selector(setPosition:), pos);
            }
        }
        syncCampoSDFPresentationModifiers(layer, st, YES);
        return;
    }

    NSView *hostView = st->hostView;
    if (!hostView && [layer.delegate isKindOfClass:NSView.class])
        hostView = (NSView *)layer.delegate;
    if (hostView && hostView.layer == layer) {
        NSRect vf = hostView.frame;
        if (vf.size.width > 0.5 && vf.size.height > 0.5) {
            CGFloat bleed = kCampoSDFTopBleed;
            CGFloat origY = vf.origin.y;
            if (hostView.isFlipped)
                vf.origin.y -= bleed;
            vf.size.height += bleed;
            st->hostView = hostView;
            st->modelBled = YES;
            st->viewBled = YES;
            st->bleed = bleed;
            st->appliedPosDelta = campoBleedPosYDelta(layer, bleed);
            BOOL prev = inDockedViewFrameUpdate;
            inDockedViewFrameUpdate = YES;
            origViewSetFrame(hostView, @selector(setFrame:), vf);
            inDockedViewFrameUpdate = prev;
            st->lastBledPosY = layer.position.y;
            st->lastBledHeight = layer.bounds.size.height;
            syncCampoSDFPresentationModifiers(layer, st, YES);
            logCampoSDFBleedOnce(layer, origY, vf.origin.y, vf.size.height);
            return;
        }
    }

    CGRect b = layer.bounds;
    if (b.size.width > 0.5 && b.size.height > 0.5) {
        CGFloat bleed = kCampoSDFTopBleed;
        CGFloat posDelta = campoBleedPosYDelta(layer, bleed);
        CGPoint pos = layer.position;
        CGFloat origY = pos.y;
        pos.y += posDelta;
        b.size.height += bleed;
        st->modelBled = YES;
        st->viewBled = NO;
        st->bleed = bleed;
        st->appliedPosDelta = posDelta;
        st->lastBledPosY = pos.y;
        st->lastBledHeight = b.size.height;
        origSetPosition(layer, @selector(setPosition:), pos);
        origSetBounds(layer, @selector(setBounds:), b);
        syncCampoSDFPresentationModifiers(layer, st, YES);
        logCampoSDFBleedOnce(layer, origY, pos.y, b.size.height);
        return;
    }

    syncCampoSDFPresentationModifiers(layer, st, YES);
}

static void removeCampoSDFTopBleedIfNeeded(CALayer *layer) {
    if (!layer) return;
    NICampoSDFState *st = campoSDFStateForLayer(layer, NO);
    if (!st) return;
    syncCampoSDFPresentationModifiers(layer, st, NO);
    if (!st->modelBled) return;

    CGFloat bleed = st->bleed;
    CGFloat appliedPosDelta = st->appliedPosDelta;
    BOOL wasViewBled = st->viewBled;
    NSView *hostView = st->hostView;
    if (!hostView && [layer.delegate isKindOfClass:NSView.class])
        hostView = (NSView *)layer.delegate;
    st->modelBled = NO;
    st->viewBled = NO;
    st->bleed = 0.0;
    st->appliedPosDelta = 0.0;
    st->lastBledPosY = 0.0;
    st->lastBledHeight = 0.0;

    if (wasViewBled && hostView && hostView.layer == layer) {
        NSRect vf = hostView.frame;
        if (hostView.isFlipped)
            vf.origin.y += bleed;
        vf.size.height = fmax(0.0, vf.size.height - bleed);
        BOOL prev = inDockedViewFrameUpdate;
        inDockedViewFrameUpdate = YES;
        origViewSetFrame(hostView, @selector(setFrame:), vf);
        inDockedViewFrameUpdate = prev;
        return;
    }

    CGPoint pos = layer.position;
    pos.y -= appliedPosDelta;
    origSetPosition(layer, @selector(setPosition:), pos);
    CGRect b = layer.bounds;
    b.size.height = fmax(0.0, b.size.height - bleed);
    origSetBounds(layer, @selector(setBounds:), b);
}

static id processCampoSDFPresentationModifierValue(CALayer *layer, id modifier, NIModifierBinding *binding,
                                                   id val, BOOL isInitialAttach, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!layer || !modifier || !binding || !val) return val;

    id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
    // Leave additive spring deltas completely untouched so bottom/side breathing springs work natively.
    if ([pm additive]) return val;

    NSString *kp = [pm keyPath];
    NICampoSDFState *st = campoSDFStateForLayer(layer, YES);

    if ([kp isEqualToString:@"position"] || [kp isEqualToString:@"position.y"]) {
        CGFloat rawY = 0.0;
        if (!extractPosY(val, kp, &rawY)) return val;
        if (isInitialAttach && st->modelBled &&
            fabs(rawY - st->lastBledPosY) < 0.05 &&
            fabs(rawY - layer.position.y) < 0.05) {
            st->hasRawPMPosY = YES;
            st->rawPMPosY = rawY - st->appliedPosDelta;
            binding->adjusted = YES;
            return val;
        }
        st->hasRawPMPosY = YES;
        st->rawPMPosY = rawY;
        if (campoSDFHasActiveBounds(layer, st, modifier)) {
            CGFloat posDelta = campoBleedPosYDelta(layer, kCampoSDFTopBleed);
            id adj = replacePosY(val, kp, rawY + posDelta);
            if (adj) {
                binding->adjusted = YES;
                if (outChanged) *outChanged = YES;
                return adj;
            }
        }
        binding->adjusted = NO;
        return val;
    }

    if ([kp isEqualToString:@"bounds"] ||
        [kp isEqualToString:@"bounds.size"] ||
        [kp isEqualToString:@"bounds.size.height"]) {
        CGFloat rawH = 0.0;
        if (!extractBoundsHeight(val, kp, &rawH) || rawH <= 0.5) {
            st->hasRawPMHeight = NO;
            binding->adjusted = NO;
            if (!st->modelBled && (layer.bounds.size.width <= 0.5 || layer.bounds.size.height <= 0.5))
                syncCampoSDFPositionModifiersSkipping(layer, st, NO, modifier);
            return val;
        }
        if (isInitialAttach && st->modelBled && st->lastBledHeight > st->bleed &&
            fabs(rawH - st->lastBledHeight) < 0.05 &&
            fabs(rawH - layer.bounds.size.height) < 0.05) {
            st->hasRawPMHeight = YES;
            st->rawPMHeight = fmax(0.0, rawH - st->bleed);
            binding->adjusted = YES;
            syncCampoSDFPositionModifiersSkipping(layer, st, YES, modifier);
            return val;
        }
        st->hasRawPMHeight = YES;
        st->rawPMHeight = rawH;
        binding->adjusted = YES;
        syncCampoSDFPositionModifiersSkipping(layer, st, YES, modifier);
        id adj = replaceBoundsHeight(val, kp, rawH + kCampoSDFTopBleed);
        if (adj) {
            if (outChanged) *outChanged = YES;
            return adj;
        }
        return val;
    }

    return val;
}

static id adjustCampoSDFAnimatedValue(CALayer *layer, id val, NSString *kp, BOOL additive, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!val || !kp || additive) return val;

    if ([kp isEqualToString:@"position"] || [kp isEqualToString:@"position.y"]) {
        CGFloat rawY = 0.0;
        if (extractPosY(val, kp, &rawY)) {
            id adj = replacePosY(val, kp, rawY + campoBleedPosYDelta(layer, kCampoSDFTopBleed));
            if (adj) {
                if (outChanged) *outChanged = YES;
                return adj;
            }
        }
        return val;
    }

    CGFloat rawH = 0.0;
    if (extractBoundsHeight(val, kp, &rawH) && rawH > 0.5) {
        id adj = replaceBoundsHeight(val, kp, rawH + kCampoSDFTopBleed);
        if (adj) {
            if (outChanged) *outChanged = YES;
            return adj;
        }
    }
    return val;
}

static CAAnimation *adjustedCampoSDFAnimationIfNeeded(CALayer *layer, CAAnimation *anim, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!anim) return anim;

    if ([anim isKindOfClass:[CABasicAnimation class]]) {
        CABasicAnimation *basic = (CABasicAnimation *)anim;
        NSString *kp = basic.keyPath;
        BOOL additive = basic.isAdditive;
        BOOL fromChanged = NO, toChanged = NO;
        id adjFrom = adjustCampoSDFAnimatedValue(layer, basic.fromValue, kp, additive, &fromChanged);
        id adjTo = adjustCampoSDFAnimatedValue(layer, basic.toValue, kp, additive, &toChanged);
        if (fromChanged || toChanged) {
            CABasicAnimation *copy = [basic copy];
            if (fromChanged) copy.fromValue = adjFrom;
            if (toChanged) copy.toValue = adjTo;
            if (outChanged) *outChanged = YES;
            return copy;
        }
    } else if ([anim isKindOfClass:[CAAnimationGroup class]]) {
        CAAnimationGroup *group = (CAAnimationGroup *)anim;
        NSArray<CAAnimation *> *children = group.animations;
        NSMutableArray<CAAnimation *> *newChildren = nil;
        for (NSUInteger i = 0; i < children.count; i++) {
            BOOL childChanged = NO;
            CAAnimation *adjChild = adjustedCampoSDFAnimationIfNeeded(layer, children[i], &childChanged);
            if (childChanged) {
                if (!newChildren) newChildren = [children mutableCopy];
                newChildren[i] = adjChild;
            }
        }
        if (newChildren) {
            CAAnimationGroup *copy = [group copy];
            copy.animations = newChildren;
            if (outChanged) *outChanged = YES;
            return copy;
        }
    }
    return anim;
}

static id adjustAnimatedValue(id val, NSString *keyPath, BOOL additive, CGFloat shift, CGFloat ext, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!val || !keyPath || shift <= 0.0) return val;
    CGFloat targetTopY = -ext;

    if ([keyPath isEqualToString:@"position"]) {
        if (![val isKindOfClass:[NSValue class]]) return val;
        const char *t = [(NSValue *)val objCType];
        if (!t || (strcmp(t, @encode(CGPoint)) != 0 && strcmp(t, @encode(NSPoint)) != 0))
            return val;
        CGPoint pt = CGPointZero;
        [(NSValue *)val getValue:&pt size:sizeof(pt)];
        if (additive) {
            if (fabs(pt.y) > 0.0001) {
                pt.y = 0.0;
                if (outChanged) *outChanged = YES;
                return [NSValue valueWithBytes:&pt objCType:t];
            }
        } else if (isDockableTopYForExt(pt.y, ext) && fabs(pt.y - targetTopY) > 0.0001) {
            pt.y = targetTopY;
            if (outChanged) *outChanged = YES;
            return [NSValue valueWithBytes:&pt objCType:t];
        }
        return val;
    }

    if ([keyPath isEqualToString:@"position.y"]) {
        if (![val isKindOfClass:[NSNumber class]]) return val;
        CGFloat y = (CGFloat)[(NSNumber *)val doubleValue];
        if (additive) {
            if (fabs(y) > 0.0001) {
                if (outChanged) *outChanged = YES;
                return @(0.0);
            }
        } else if (isDockableTopYForExt(y, ext) && fabs(y - targetTopY) > 0.0001) {
            if (outChanged) *outChanged = YES;
            return @(targetTopY);
        }
        return val;
    }

    if (!additive) {
        CGFloat rawH = 0.0;
        if (extractBoundsHeight(val, keyPath, &rawH)) {
            id adj = replaceBoundsHeight(val, keyPath, rawH + shift);
            if (adj) {
                if (outChanged) *outChanged = YES;
                return adj;
            }
        }
    }
    return val;
}

static void syncBoundsModifiersForLayer(CALayer *layer, NILayerPMState *state, CGFloat effShift, BOOL shouldAdjust) {
    if (!layer || !state || !state->hasRawHeight || !origPMSetValue) return;
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if (![layer respondsToSelector:modsSel]) return;
    NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
    NSArray *mods = getMods ? getMods(layer, modsSel) : nil;
    if (!mods || mods.count == 0) return;

    for (id modifier in mods) {
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding || binding->layer != layer) continue;
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) continue;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"bounds"] &&
            ![kp isEqualToString:@"bounds.size"] &&
            ![kp isEqualToString:@"bounds.size.height"])
            continue;
        id curVal = [pm value];
        CGFloat curH = 0.0;
        if (!extractBoundsHeight(curVal, kp, &curH) || curH <= 0.0) continue;

        CGFloat targetH = (shouldAdjust && effShift > 0.0) ? (state->rawHeight + effShift) : state->rawHeight;
        binding->adjusted = (shouldAdjust && effShift > 0.0);
        if (targetH > 0.0 && fabs(targetH - curH) > 0.0001) {
            id adj = replaceBoundsHeight(curVal, kp, targetH);
            if (adj) {
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
            }
        }
    }
}

static void restorePresentationModifiersForUndockSkipping(CALayer *layer, id skipModifier) {
    if (!layer || !origPMSetValue) return;
    NILayerPMState *state = pmStateForLayer(layer, NO);
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    NSArray *mods = nil;
    if ([layer respondsToSelector:modsSel]) {
        NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
        mods = getMods ? [getMods(layer, modsSel) copy] : nil;
    }

    if (skipModifier) {
        NIModifierBinding *skipBinding = objc_getAssociatedObject(skipModifier, kPMBindingKey);
        if (skipBinding) skipBinding->adjusted = NO;
    }

    for (id modifier in mods) {
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding || !binding->adjusted) continue;
        if (modifier == skipModifier) {
            binding->adjusted = NO;
            continue;
        }
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) {
            binding->adjusted = NO;
            continue;
        }
        NSString *kp = [pm keyPath];
        id curVal = [pm value];
        id restored = nil;
        if (state && ([kp isEqualToString:@"position"] || [kp isEqualToString:@"position.y"]) && state->hasRawPosY) {
            restored = replacePosY(curVal, kp, state->rawPosY);
        } else if (state && ([kp isEqualToString:@"bounds"] || [kp isEqualToString:@"bounds.size"] ||
                    [kp isEqualToString:@"bounds.size.height"]) && state->hasRawHeight) {
            restored = replaceBoundsHeight(curVal, kp, state->rawHeight);
        }
        binding->adjusted = NO;
        if (restored) {
            BOOL prev = inPMSetValue;
            inPMSetValue = YES;
            origPMSetValue(modifier, @selector(setValue:), restored);
            inPMSetValue = prev;
        }
    }
    if (state) {
        state->hasRawPosY = NO;
        state->hasRawHeight = NO;
    }
}

static void restorePresentationModifiersForUndock(CALayer *layer) {
    restorePresentationModifiersForUndockSkipping(layer, nil);
}

static void dockUnadjustedBoundsModifiersSkipping(CALayer *layer, id skipModifier, NILayerPMState *state, CGFloat effShift) {
    if (!layer || !state || effShift <= 0.0 || !origPMSetValue) return;
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if (![layer respondsToSelector:modsSel]) return;
    NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
    NSArray *mods = getMods ? [getMods(layer, modsSel) copy] : nil;
    for (id modifier in mods) {
        if (modifier == skipModifier) continue;
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) continue;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"bounds"] &&
            ![kp isEqualToString:@"bounds.size"] &&
            ![kp isEqualToString:@"bounds.size.height"])
            continue;
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding) {
            binding = [NIModifierBinding new];
            binding->layer = layer;
            binding->adjusted = NO;
            objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);
        }
        id curVal = [pm value];
        CGFloat curH = 0.0;
        if (!extractBoundsHeight(curVal, kp, &curH) || curH <= 0.0) continue;
        CGFloat rawH = (binding->adjusted && state->hasRawHeight) ? state->rawHeight : curH;
        state->hasRawHeight = YES;
        state->rawHeight = rawH;
        CGFloat targetH = rawH + effShift;
        binding->adjusted = YES;
        if (fabs(targetH - curH) > 0.0001) {
            id adj = replaceBoundsHeight(curVal, kp, targetH);
            if (adj) {
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
            }
        }
    }
}

static void promoteLayerToPrimaryDockingSkipping(CALayer *layer, id skipModifier, CGFloat ext) {
    if (!layer || !squareTopCornersEnabled) return;
    if (isCenterHUDPillLayer(layer)) {
        CACornerMask mask = bottomCornersForLayer(layer, NULL);
        if (layer.maskedCorners != mask)
            origSetMaskedCorners(layer, @selector(setMaskedCorners:), mask);
    }
    if (savedTopShift(layer) <= 0.0)
        dockLayerModelDirectIfNeeded(layer, NO);

    if (!origPMSetValue) return;
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if (![layer respondsToSelector:modsSel]) return;
    NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
    NSArray *mods = getMods ? [getMods(layer, modsSel) copy] : nil;
    if (!mods || mods.count == 0) return;

    NILayerPMState *state = pmStateForLayer(layer, YES);
    for (id modifier in mods) {
        if (modifier == skipModifier) continue;
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) continue;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"position"] && ![kp isEqualToString:@"position.y"]) continue;
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding) {
            binding = [NIModifierBinding new];
            binding->layer = layer;
            binding->adjusted = NO;
            objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);
        }
        if (binding->adjusted && state->hasRawPosY) continue;
        id curVal = [pm value];
        CGFloat curY = 0.0;
        if (!extractPosY(curVal, kp, &curY) || !isDockableTopYForExt(curY, ext)) continue;
        state->hasRawPosY = YES;
        state->rawPosY = curY;
        binding->adjusted = YES;
        if (fabs(curY - (-ext)) > 0.0001) {
            id adj = replacePosY(curVal, kp, -ext);
            if (adj) {
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
            }
        }
    }

    CGFloat effShift = state->hasRawPosY ? (state->rawPosY + ext) : savedTopShift(layer);
    if (effShift > 0.0)
        dockUnadjustedBoundsModifiersSkipping(layer, skipModifier, state, effShift);
}

static void syncAttachedPresentationModifiersForDocking(CALayer *layer, CGFloat newShift, CGFloat prevShift, CGFloat newExt) {
    if (!layer || newShift <= 0.0 || !origPMSetValue) return;
    SEL modsSel = NSSelectorFromString(@"presentationModifiers");
    if (![layer respondsToSelector:modsSel]) return;
    NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[layer methodForSelector:modsSel];
    NSArray *mods = getMods ? getMods(layer, modsSel) : nil;
    if (!mods || mods.count == 0) return;

    NILayerPMState *state = pmStateForLayer(layer, YES);
    CGFloat delta = newShift - prevShift;
    BOOL anyChanged = NO;

    // Pass 1: Bind any unbound modifiers and update position modifiers first so state->rawPosY is current.
    for (id modifier in mods) {
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding) {
            binding = [NIModifierBinding new];
            binding->layer = layer;
            binding->adjusted = NO;
            objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);
        }
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"position"] && ![kp isEqualToString:@"position.y"]) continue;

        BOOL additive = [pm additive];
        id curVal = [pm value];
        if (additive) {
            BOOL changed = NO;
            id adj = adjustAnimatedValue(curVal, kp, YES, newShift, newExt, &changed);
            if (changed) {
                binding->adjusted = YES;
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
                anyChanged = YES;
            }
            continue;
        }

        CGFloat curY = 0.0;
        if (extractPosY(curVal, kp, &curY)) {
            if (!binding->adjusted) {
                if (isDockableTopYForExt(curY, newExt)) {
                    state->hasRawPosY = YES;
                    state->rawPosY = curY;
                } else {
                    continue;
                }
            } else if (!state->hasRawPosY && isDockableTopYForExt(curY, newExt)) {
                state->hasRawPosY = YES;
                state->rawPosY = curY;
            }
            if (fabs(curY - (-newExt)) > 0.0001) {
                id adj = replacePosY(curVal, kp, -newExt);
                if (adj) {
                    binding->adjusted = YES;
                    BOOL prev = inPMSetValue;
                    inPMSetValue = YES;
                    origPMSetValue(modifier, @selector(setValue:), adj);
                    inPMSetValue = prev;
                    anyChanged = YES;
                }
            } else {
                binding->adjusted = YES;
            }
        }
    }

    CGFloat effShift = state->hasRawPosY ? (state->rawPosY + newExt) : newShift;

    // Pass 2: Update non-additive bounds modifiers from tracked rawHeight (or delta fallback).
    for (id modifier in mods) {
        NIModifierBinding *binding = objc_getAssociatedObject(modifier, kPMBindingKey);
        if (!binding) continue;
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        if ([pm additive]) continue;
        NSString *kp = [pm keyPath];
        if (![kp isEqualToString:@"bounds"] &&
            ![kp isEqualToString:@"bounds.size"] &&
            ![kp isEqualToString:@"bounds.size.height"])
            continue;

        id curVal = [pm value];
        CGFloat curH = 0.0;
        if (!extractBoundsHeight(curVal, kp, &curH) || curH <= 0.0) continue;

        CGFloat targetH = curH;
        if (!binding->adjusted) {
            CGFloat lastH = savedLastDockedHeight(layer);
            if (prevShift > 0.0 && lastH > prevShift && fabs(curH - lastH) < 0.05) {
                // Modifier was initialized from already-docked layer bounds.
                state->hasRawHeight = YES;
                state->rawHeight = fmax(0.0, curH - prevShift);
                targetH = state->rawHeight + effShift;
            } else {
                state->hasRawHeight = YES;
                state->rawHeight = curH;
                targetH = curH + effShift;
            }
        } else if (state->hasRawHeight) {
            targetH = state->rawHeight + effShift;
        } else if (delta != 0.0) {
            targetH = curH + delta;
        }
        if (targetH > 0.0 && fabs(targetH - curH) > 0.0001) {
            id adj = replaceBoundsHeight(curVal, kp, targetH);
            if (adj) {
                binding->adjusted = YES;
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
                anyChanged = YES;
            }
        } else if (!binding->adjusted && effShift > 0.0) {
            binding->adjusted = YES;
        }
    }

    if (anyChanged || objc_getAssociatedObject(layer, kTopOverlayKey) != nil)
        syncTopOverlayForLayerWithSiblings(layer, nil, nil, YES);
}

static id processPresentationModifierValue(CALayer *layer, id modifier, NIModifierBinding *binding,
                                           id val, BOOL isInitialAttach, BOOL *outChanged, BOOL *outZeroVel) {
    if (outChanged) *outChanged = NO;
    if (outZeroVel) *outZeroVel = NO;
    if (!layer || !modifier || !binding || !val) return val;

    id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
    NSString *kp = [pm keyPath];
    BOOL additive = [pm additive];

    // If MenuBarCore animates cornerRadius on a foreground HUD layer whose model cornerRadius is 0,
    // recognize it as a Center HUD pill so its top corners square cleanly when docked.
    if (!additive && [kp isEqualToString:@"cornerRadius"] && [val isKindOfClass:[NSNumber class]] &&
        [(NSNumber *)val doubleValue] > 0.0 && isPotentialCenterHUDModifierLayer(layer)) {
        if (objc_getAssociatedObject(layer, kHasAnimatedCornerRadiusKey) == nil) {
            objc_setAssociatedObject(layer, kHasAnimatedCornerRadiusKey, @YES, OBJC_ASSOCIATION_COPY_NONATOMIC);
            applySquareTopCorners(layer);
        }
    }

    if (!isDockableCenterHUDLayer(layer) || layer.anchorPoint.y != 0.0) return val;

    // Classify secondary bubble using live target geometry across all attached PMs + incoming value.
    BOOL wasSecondary = (objc_getAssociatedObject(layer, kSecondaryBubbleKey) != nil);
    if (shouldFloatSecondaryLayerWithUpdatedPM(layer, modifier, val)) {
        floatSecondaryLayerIfNeeded(layer, modifier);
        return val;
    }

    CGFloat ext = topExtensionForLayer(layer);
    NILayerPMState *state = pmStateForLayer(layer, YES);
    BOOL needsPrimaryPromotion = wasSecondary ||
        (savedTopShift(layer) <= 0.0 && !state->hasRawPosY) ||
        (isCenterHUDPillLayer(layer) && layer.maskedCorners != bottomCornersForLayer(layer, NULL));
    if (needsPrimaryPromotion)
        promoteLayerToPrimaryDockingSkipping(layer, modifier, ext);

    CGFloat modelShift = savedTopShift(layer);
    BOOL isMetaballChild = (ext >= kMetaballTopBleed - 0.5);

    if (additive) {
        CGFloat effShift = (modelShift > 0.0) ? modelShift : (state->hasRawPosY ? (state->rawPosY + ext) : 0.0);
        if (effShift > 0.0) {
            BOOL changed = NO;
            id adj = adjustAnimatedValue(val, kp, YES, effShift, ext, &changed);
            if (changed) {
                binding->adjusted = YES;
                if (outChanged) *outChanged = YES;
                if (outZeroVel) *outZeroVel = YES;
                return adj;
            }
        }
        return val;
    }

    if ([kp isEqualToString:@"position"] || [kp isEqualToString:@"position.y"]) {
        CGFloat rawY = 0.0;
        if (!extractPosY(val, kp, &rawY)) return val;

        BOOL canDockPos = (modelShift > 0.0) || isMetaballChild || isDockableCenterHUDLayer(layer);
        if (canDockPos && isDockableTopYForExt(rawY, ext)) {
            BOOL rawYChanged = (!state->hasRawPosY || fabs(state->rawPosY - rawY) > 0.0001);
            state->hasRawPosY = YES;
            state->rawPosY = rawY;
            binding->adjusted = YES;
            CGFloat effShift = rawY + ext;
            if (rawYChanged) {
                if (state->hasRawHeight)
                    syncBoundsModifiersForLayer(layer, state, effShift, YES);
                else
                    dockUnadjustedBoundsModifiersSkipping(layer, modifier, state, effShift);
            }
            if (fabs(rawY - (-ext)) > 0.0001) {
                id adj = replacePosY(val, kp, -ext);
                if (adj) {
                    if (outChanged) *outChanged = YES;
                    if (outZeroVel) *outZeroVel = YES;
                    return adj;
                }
            }
            return val;
        }

        BOOL wasDockingFromPM = state->hasRawPosY;
        state->hasRawPosY = NO;
        binding->adjusted = NO;
        if (wasDockingFromPM && state->hasRawHeight) {
            if (modelShift > 0.0)
                syncBoundsModifiersForLayer(layer, state, modelShift, YES);
            else
                syncBoundsModifiersForLayer(layer, state, 0.0, NO);
        }
        return val;
    }

    if ([kp isEqualToString:@"bounds"] ||
        [kp isEqualToString:@"bounds.size"] ||
        [kp isEqualToString:@"bounds.size.height"]) {
        CGFloat rawH = 0.0;
        if (!extractBoundsHeight(val, kp, &rawH) || rawH <= 0.0) {
            state->hasRawHeight = NO;
            binding->adjusted = NO;
            return val;
        }
        // Guard against double-shifting when a newly attached bounds modifier is initialized
        // from an already-docked layer.bounds height.
        CGFloat lastH = savedLastDockedHeight(layer);
        if (isInitialAttach && modelShift > 0.0 && lastH > modelShift &&
            fabs(rawH - lastH) < 0.05 && fabs(rawH - layer.bounds.size.height) < 0.05) {
            rawH = fmax(0.0, rawH - modelShift);
            state->hasRawHeight = YES;
            state->rawHeight = rawH;
            binding->adjusted = YES;
            CGFloat effShift = state->hasRawPosY ? (state->rawPosY + ext) : modelShift;
            CGFloat targetH = rawH + effShift;
            if (fabs(targetH - (rawH + modelShift)) > 0.0001) {
                id adj = replaceBoundsHeight(val, kp, targetH);
                if (adj) {
                    if (outChanged) *outChanged = YES;
                    return adj;
                }
            }
            return val;
        }

        state->hasRawHeight = YES;
        state->rawHeight = rawH;

        BOOL pinnedToTop = (modelShift > 0.0) || state->hasRawPosY;
        CGFloat effShift = state->hasRawPosY ? (state->rawPosY + ext) : modelShift;
        if (pinnedToTop && effShift > 0.0) {
            binding->adjusted = YES;
            id adj = replaceBoundsHeight(val, kp, rawH + effShift);
            if (adj) {
                if (outChanged) *outChanged = YES;
                return adj;
            }
        } else {
            binding->adjusted = NO;
        }
        return val;
    }

    return val;
}

static id zeroVerticalVelocityIfNeeded(id vel, NSString *keyPath) {
    if (!vel || !keyPath) return vel;
    if ([keyPath isEqualToString:@"position"] && [vel isKindOfClass:[NSValue class]]) {
        const char *t = [(NSValue *)vel objCType];
        if (t && (strcmp(t, @encode(CGPoint)) == 0 || strcmp(t, @encode(NSPoint)) == 0)) {
            CGPoint pt = CGPointZero;
            [(NSValue *)vel getValue:&pt size:sizeof(pt)];
            if (fabs(pt.y) > 0.0001) {
                pt.y = 0.0;
                return [NSValue valueWithBytes:&pt objCType:t];
            }
        }
    } else if ([keyPath isEqualToString:@"position.y"] && [vel isKindOfClass:[NSNumber class]]) {
        if (fabs([(NSNumber *)vel doubleValue]) > 0.0001)
            return @(0.0);
    }
    return vel;
}

static BOOL isTrackedGeometryKeyPath(NSString *kp) {
    return kp && ([kp hasPrefix:@"position"] || [kp hasPrefix:@"bounds"]);
}

static BOOL isOverlaySyncKeyPath(NSString *kp) {
    return kp && ([kp hasPrefix:@"bounds"] || [kp hasPrefix:@"position"] ||
                  [kp isEqualToString:@"opacity"] || [kp isEqualToString:@"cornerRadius"] ||
                  [kp isEqualToString:@"backgroundColor"]);
}

static void niAddPresentationModifier(CALayer *self, SEL cmd, id modifier) {
    if (modifier && isCampoSDFElementLayer(self)) {
        trackLayer(self);
        if (squareTopCornersEnabled) {
            applyCampoSDFTopBleedIfNeeded(self);
            NIModifierBinding *binding = [NIModifierBinding new];
            binding->layer = self;
            binding->adjusted = NO;
            objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);

            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
            BOOL changed = NO;
            id adj = processCampoSDFPresentationModifierValue(self, modifier, binding, [pm value], YES, &changed);
            if (changed && origPMSetValue) {
                BOOL prev = inPMSetValue;
                inPMSetValue = YES;
                origPMSetValue(modifier, @selector(setValue:), adj);
                inPMSetValue = prev;
            }
        }
        origAddPresentationModifier(self, cmd, modifier);
        return;
    }
    BOOL shouldSyncOverlay = NO;
    BOOL ensureOverlayAfter = NO;
    if (squareTopCornersEnabled && modifier && isPotentialCenterHUDModifierLayer(self)) {
        id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)modifier;
        NSString *kp = [pm keyPath];
        id curVal = [pm value];
        BOOL dockable = isDockableCenterHUDLayer(self);
        BOOL floatSec = dockable && shouldFloatSecondaryLayerWithUpdatedPM(self, modifier, curVal);
        if (dockable) {
            if (floatSec) {
                floatSecondaryLayerIfNeeded(self, modifier);
            } else {
                if (isCenterHUDPillLayer(self)) {
                    CACornerMask mask = bottomCornersForLayer(self, NULL);
                    if (self.maskedCorners != mask)
                        origSetMaskedCorners(self, @selector(setMaskedCorners:), mask);
                }
                if (savedTopShift(self) <= 0.0)
                    dockLayerModelDirectIfNeeded(self, YES);
                ensureOverlayAfter = YES;
            }
        }
        NIModifierBinding *binding = [NIModifierBinding new];
        binding->layer = self;
        binding->adjusted = NO;
        objc_setAssociatedObject(modifier, kPMBindingKey, binding, OBJC_ASSOCIATION_RETAIN);

        BOOL changed = NO;
        BOOL zeroVel = NO;
        id adj = processPresentationModifierValue(self, modifier, binding, curVal, YES, &changed, &zeroVel);
        (void)zeroVel;
        if (isTrackedGeometryKeyPath(kp) && isDockableCenterHUDLayer(self) &&
            !atomic_load(&loggedPM) && !atomic_exchange(&loggedPM, true)) {
            os_log(cornerLog,
                   "Hooked CAPresentationModifier on %{public}s (name=%{public}@): keyPath=%{public}@ additive=%d shift=%.2f targetY=%.1f changed=%d val=%{public}@",
                   class_getName(object_getClass(self)), self.name ?: @"(null)",
                   kp, [pm additive], savedTopShift(self), -topExtensionForLayer(self), changed, curVal);
        }
        if (changed && origPMSetValue) {
            BOOL prev = inPMSetValue;
            inPMSetValue = YES;
            origPMSetValue(modifier, @selector(setValue:), adj);
            inPMSetValue = prev;
        }
        shouldSyncOverlay = isOverlaySyncKeyPath(kp);
    }
    origAddPresentationModifier(self, cmd, modifier);
    if (ensureOverlayAfter && !shouldFloatSecondaryLayer(self))
        ensureTopOverlayAttachmentForLayer(self);
    if (shouldSyncOverlay || ensureOverlayAfter)
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
}

static void niRemovePresentationModifier(CALayer *self, SEL cmd, id modifier) {
    origRemovePresentationModifier(self, cmd, modifier);
    if (modifier)
        objc_setAssociatedObject(modifier, kPMBindingKey, nil, OBJC_ASSOCIATION_RETAIN);

    NICampoSDFState *campoState = campoSDFStateForLayer(self, NO);
    if (campoState) {
        BOOL hasPosPM = NO;
        BOOL hasBoundsPM = NO;
        NSArray *mods = campoPresentationModifiersForLayer(self);
        for (id m in mods) {
            id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)m;
            if ([pm additive]) continue;
            NSString *kp = [pm keyPath];
            if ([kp isEqualToString:@"position"] || [kp isEqualToString:@"position.y"])
                hasPosPM = YES;
            else if ([kp isEqualToString:@"bounds"] || [kp isEqualToString:@"bounds.size"] ||
                     [kp isEqualToString:@"bounds.size.height"])
                hasBoundsPM = YES;
        }
        if (!hasPosPM) campoState->hasRawPMPosY = NO;
        if (!hasBoundsPM) campoState->hasRawPMHeight = NO;
        return;
    }

    NILayerPMState *state = pmStateForLayer(self, NO);
    if (state) {
        BOOL hasPosPM = NO;
        BOOL hasBoundsPM = NO;
        SEL modsSel = NSSelectorFromString(@"presentationModifiers");
        if ([self respondsToSelector:modsSel]) {
            NSArray * (*getMods)(id, SEL) = (NSArray * (*)(id, SEL))[self methodForSelector:modsSel];
            NSArray *mods = getMods ? getMods(self, modsSel) : nil;
            for (id m in mods) {
                id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)m;
                if ([pm additive]) continue;
                NSString *kp = [pm keyPath];
                if ([kp isEqualToString:@"position"] || [kp isEqualToString:@"position.y"])
                    hasPosPM = YES;
                else if ([kp isEqualToString:@"bounds"] || [kp isEqualToString:@"bounds.size"] ||
                         [kp isEqualToString:@"bounds.size.height"])
                    hasBoundsPM = YES;
            }
        }
        BOOL clearedPos = (state->hasRawPosY && !hasPosPM);
        if (!hasPosPM) state->hasRawPosY = NO;
        if (!hasBoundsPM) state->hasRawHeight = NO;
        if (clearedPos && state->hasRawHeight) {
            CGFloat modelShift = savedTopShift(self);
            if (modelShift > 0.0)
                syncBoundsModifiersForLayer(self, state, modelShift, YES);
            else
                syncBoundsModifiersForLayer(self, state, 0.0, NO);
        }
    }

    if (objc_getAssociatedObject(self, kTopOverlayKey) != nil || isEarHostPillLayer(self))
        syncTopOverlayForLayerWithSiblings(self, nil, nil, YES);
}

static void niPMSetValue(id self, SEL cmd, id val) {
    NIModifierBinding *binding = nil;
    id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)self;
    NSString *kp = nil;
    BOOL isCampo = NO;
    if (squareTopCornersEnabled && !inPMSetValue) {
        binding = objc_getAssociatedObject(self, kPMBindingKey);
        CALayer *layer = binding ? binding->layer : nil;
        if (layer) {
            kp = [pm keyPath];
            BOOL changed = NO;
            if (isCampoSDFElementLayer(layer)) {
                isCampo = YES;
                id adj = processCampoSDFPresentationModifierValue(layer, self, binding, val, NO, &changed);
                if (changed) val = adj;
            } else {
                BOOL zeroVel = NO;
                id adj = processPresentationModifierValue(layer, self, binding, val, NO, &changed, &zeroVel);
                (void)zeroVel;
                if (changed) val = adj;
            }
        }
    }
    BOOL prev = inPMSetValue;
    inPMSetValue = YES;
    origPMSetValue(self, cmd, val);
    inPMSetValue = prev;
    if (!isCampo && binding && binding->layer && isOverlaySyncKeyPath(kp)) {
        if (!shouldFloatSecondaryLayerWithUpdatedPM(binding->layer, self, val))
            ensureTopOverlayAttachmentForLayer(binding->layer);
        syncTopOverlayForLayerWithSiblings(binding->layer, self, val, YES);
    }
}

static void niPMSetValueVelocity(id self, SEL cmd, id val, id vel) {
    NIModifierBinding *binding = nil;
    id<NICAPresentationModifier> pm = (id<NICAPresentationModifier>)self;
    NSString *kp = nil;
    BOOL isCampo = NO;
    if (squareTopCornersEnabled && !inPMSetValue) {
        binding = objc_getAssociatedObject(self, kPMBindingKey);
        CALayer *layer = binding ? binding->layer : nil;
        if (layer) {
            kp = [pm keyPath];
            BOOL changed = NO;
            if (isCampoSDFElementLayer(layer)) {
                isCampo = YES;
                id adj = processCampoSDFPresentationModifierValue(layer, self, binding, val, NO, &changed);
                if (changed) val = adj;
            } else {
                BOOL zeroVel = NO;
                id adj = processPresentationModifierValue(layer, self, binding, val, NO, &changed, &zeroVel);
                if (changed) val = adj;
                if (zeroVel) vel = zeroVerticalVelocityIfNeeded(vel, kp);
            }
        }
    }
    BOOL prev = inPMSetValue;
    inPMSetValue = YES;
    origPMSetValueVelocity(self, cmd, val, vel);
    inPMSetValue = prev;
    if (!isCampo && binding && binding->layer && isOverlaySyncKeyPath(kp)) {
        if (!shouldFloatSecondaryLayerWithUpdatedPM(binding->layer, self, val))
            ensureTopOverlayAttachmentForLayer(binding->layer);
        syncTopOverlayForLayerWithSiblings(binding->layer, self, val, YES);
    }
}

static CAAnimation *adjustedAnimationIfNeeded(CAAnimation *anim, CGFloat shift, CGFloat ext, BOOL *outChanged) {
    if (outChanged) *outChanged = NO;
    if (!anim || shift <= 0.0) return anim;

    if ([anim isKindOfClass:[CABasicAnimation class]]) {
        CABasicAnimation *basic = (CABasicAnimation *)anim;
        NSString *kp = basic.keyPath;
        BOOL additive = basic.isAdditive;
        BOOL fromChanged = NO, toChanged = NO;
        id adjFrom = adjustAnimatedValue(basic.fromValue, kp, additive, shift, ext, &fromChanged);
        id adjTo = adjustAnimatedValue(basic.toValue, kp, additive, shift, ext, &toChanged);
        if (fromChanged || toChanged) {
            CABasicAnimation *copy = [basic copy];
            if (fromChanged) copy.fromValue = adjFrom;
            if (toChanged) copy.toValue = adjTo;
            if (outChanged) *outChanged = YES;
            return copy;
        }
    } else if ([anim isKindOfClass:[CAAnimationGroup class]]) {
        CAAnimationGroup *group = (CAAnimationGroup *)anim;
        NSArray<CAAnimation *> *children = group.animations;
        NSMutableArray<CAAnimation *> *newChildren = nil;
        for (NSUInteger i = 0; i < children.count; i++) {
            BOOL childChanged = NO;
            CAAnimation *adjChild = adjustedAnimationIfNeeded(children[i], shift, ext, &childChanged);
            if (childChanged) {
                if (!newChildren) newChildren = [children mutableCopy];
                newChildren[i] = adjChild;
            }
        }
        if (newChildren) {
            CAAnimationGroup *copy = [group copy];
            copy.animations = newChildren;
            if (outChanged) *outChanged = YES;
            return copy;
        }
    }
    return anim;
}

static BOOL isOverlayMirrorKeyPath(NSString *kp) {
    return kp && ([kp isEqualToString:@"bounds"] ||
                  [kp isEqualToString:@"bounds.size"] ||
                  [kp isEqualToString:@"bounds.size.width"] ||
                  [kp isEqualToString:@"bounds.size.height"] ||
                  [kp isEqualToString:@"cornerRadius"]);
}

static void addMirroredOverlayPathAnimation(CALayer *pill, NITopOverlayAttachment *ov,
                                            CABasicAnimation *templateAnim, NSString *key,
                                            CGRect fromBounds, CGFloat fromCR,
                                            CGRect toBounds, CGFloat toCR) {
    if (fromBounds.size.width < 0.0) fromBounds.size.width = 0.0;
    if (fromBounds.size.height < 0.0) fromBounds.size.height = 0.0;
    if (toBounds.size.width < 0.0) toBounds.size.width = 0.0;
    if (toBounds.size.height < 0.0) toBounds.size.height = 0.0;
    if (fromCR < 0.0) fromCR = 0.0;
    if (toCR < 0.0) toCR = 0.0;

    BOOL flipped = isLayerFlipped(pill);
    CGFloat fromScreenTopY = flipped ? fmax(0.0, -pill.position.y) : fromBounds.size.height;
    CGFloat toScreenTopY = flipped ? fmax(0.0, -pill.position.y) : toBounds.size.height;
    CGFloat fromLeftR = 0.0, fromRightR = 0.0;
    CGFloat toLeftR = 0.0, toRightR = 0.0;
    computeEarRadiiForLayer(pill, fromBounds, pill.position, fromCR, &fromLeftR, &fromRightR);
    computeEarRadiiForLayer(pill, toBounds, pill.position, toCR, &toLeftR, &toRightR);
    if (fromLeftR <= 0.001 && fromRightR <= 0.001 && toLeftR <= 0.001 && toRightR <= 0.001)
        return;

    CGPathRef fromPath = createConcaveEarsPath(fromBounds.size.width, fromBounds.size.height, fromCR, fromLeftR, fromRightR, fromScreenTopY, flipped);
    CGPathRef toPath = createConcaveEarsPath(toBounds.size.width, toBounds.size.height, toCR, toLeftR, toRightR, toScreenTopY, flipped);
    if (fromPath && toPath) {
        CABasicAnimation *pathAnim = [templateAnim copy];
        pathAnim.keyPath = @"path";
        pathAnim.additive = NO;
        pathAnim.fromValue = (__bridge id)fromPath;
        pathAnim.toValue = (__bridge id)toPath;
        pathAnim.byValue = nil;
        origAddAnimation(ov->overlay, @selector(addAnimation:forKey:), pathAnim, key);
    }
    if (fromPath) CGPathRelease(fromPath);
    if (toPath) CGPathRelease(toPath);
}

static void mirrorTopOverlayAnimation(CALayer *pill, CAAnimation *anim, NSString *key) {
    NITopOverlayAttachment *ov = objc_getAssociatedObject(pill, kTopOverlayKey);
    if (!ov || !anim || !squareTopCornersEnabled || !earsEnabledForCurrentConfig()) return;
    if ([anim isKindOfClass:[CABasicAnimation class]]) {
        CABasicAnimation *basic = (CABasicAnimation *)anim;
        NSString *kp = basic.keyPath;
        if (!isOverlayMirrorKeyPath(kp)) return;

        CGRect fromBounds = pill.bounds;
        CGRect toBounds = pill.bounds;
        CGFloat fromCR = pill.cornerRadius;
        CGFloat toCR = pill.cornerRadius;
        CGPoint dummyPos = pill.position;
        float dummyOp = pill.opacity;
        BOOL hasFrom = NO, hasTo = NO;
        if (basic.fromValue)
            hasFrom = applyModifierValueToGeometry(kp, basic.fromValue, basic.isAdditive, &fromBounds, &dummyPos, &dummyOp, &fromCR);
        if (basic.toValue)
            hasTo = applyModifierValueToGeometry(kp, basic.toValue, basic.isAdditive, &toBounds, &dummyPos, &dummyOp, &toCR);
        if (!hasFrom && !hasTo) return;
        addMirroredOverlayPathAnimation(pill, ov, basic, key, fromBounds, fromCR, toBounds, toCR);
    } else if ([anim isKindOfClass:[CAAnimationGroup class]]) {
        CAAnimationGroup *group = (CAAnimationGroup *)anim;
        CGRect fromBounds = pill.bounds;
        CGRect toBounds = pill.bounds;
        CGFloat fromCR = pill.cornerRadius;
        CGFloat toCR = pill.cornerRadius;
        CGPoint dummyPos = pill.position;
        float dummyOp = pill.opacity;
        CABasicAnimation *templateAnim = nil;
        BOOL anyMatched = NO;
        for (CAAnimation *child in group.animations) {
            if (![child isKindOfClass:[CABasicAnimation class]]) continue;
            CABasicAnimation *basic = (CABasicAnimation *)child;
            NSString *kp = basic.keyPath;
            if (!isOverlayMirrorKeyPath(kp)) continue;
            BOOL matchedFrom = basic.fromValue && applyModifierValueToGeometry(kp, basic.fromValue, basic.isAdditive, &fromBounds, &dummyPos, &dummyOp, &fromCR);
            BOOL matchedTo = basic.toValue && applyModifierValueToGeometry(kp, basic.toValue, basic.isAdditive, &toBounds, &dummyPos, &dummyOp, &toCR);
            if (matchedFrom || matchedTo) {
                anyMatched = YES;
                if (!templateAnim) templateAnim = basic;
            }
        }
        if (anyMatched && templateAnim) {
            addMirroredOverlayPathAnimation(pill, ov, templateAnim, key, fromBounds, fromCR, toBounds, toCR);
        }
    }
}

static void niAddAnimation(CALayer *self, SEL cmd, CAAnimation *anim, NSString *key) {
    if (squareTopCornersEnabled && anim && isCampoSDFElementLayer(self)) {
        applyCampoSDFTopBleedIfNeeded(self);
        BOOL changed = NO;
        CAAnimation *adj = adjustedCampoSDFAnimationIfNeeded(self, anim, &changed);
        if (changed) anim = adj;
        origAddAnimation(self, cmd, anim, key);
        return;
    }
    if (squareTopCornersEnabled && anim && isDockableCenterHUDLayer(self) && !shouldFloatSecondaryLayer(self) && self.anchorPoint.y == 0.0) {
        if (savedTopShift(self) <= 0.0)
            dockLayerToTopIfNeeded(self);
        ensureAndSyncTopOverlayForLayer(self);
        CGFloat shift = savedTopShift(self);
        if (shift > 0.0) {
            CGFloat ext = topExtensionForLayer(self);
            BOOL changed = NO;
            CAAnimation *adj = adjustedAnimationIfNeeded(anim, shift, ext, &changed);
            if ([anim isKindOfClass:[CAPropertyAnimation class]]) {
                NSString *kp = ((CAPropertyAnimation *)anim).keyPath;
                if (isTrackedGeometryKeyPath(kp) && !atomic_load(&loggedAnim) && !atomic_exchange(&loggedAnim, true)) {
                    os_log(cornerLog,
                           "Hooked CAAnimation %{public}s on %{public}s (name=%{public}@): keyPath=%{public}@ additive=%d shift=%.2f targetY=%.1f changed=%d",
                           class_getName(object_getClass(anim)),
                           class_getName(object_getClass(self)), self.name ?: @"(null)",
                           kp, ((CAPropertyAnimation *)anim).isAdditive, shift, -ext, changed);
                }
            }
            if (changed) anim = adj;
            mirrorTopOverlayAnimation(self, anim, key);
        }
    }
    origAddAnimation(self, cmd, anim, key);
}

static id niWinInit(NSWindow *self, SEL cmd, NSRect contentRect, NSWindowStyleMask style,
                    NSBackingStoreType backingStoreType, BOOL flag) {
    contentRect = extendedWindowFrameIfNeeded(self, contentRect);
    return origWinInit(self, cmd, contentRect, style, backingStoreType, flag);
}

static void niWinSetFrameDisplay(NSWindow *self, SEL cmd, NSRect frameRect, BOOL flag) {
    frameRect = extendedWindowFrameIfNeeded(self, frameRect);
    origWinSetFrameDisplay(self, cmd, frameRect, flag);
}

static void niWinSetFrameDisplayAnimate(NSWindow *self, SEL cmd, NSRect frameRect, BOOL displayFlag, BOOL animateFlag) {
    frameRect = extendedWindowFrameIfNeeded(self, frameRect);
    origWinSetFrameDisplayAnimate(self, cmd, frameRect, displayFlag, animateFlag);
}

static void refreshLayerForCurrentConfig(CALayer *layer) {
    if (!layer) return;
    if (isCampoSDFElementLayer(layer)) {
        if (squareTopCornersEnabled)
            applyCampoSDFTopBleedIfNeeded(layer);
        else
            removeCampoSDFTopBleedIfNeeded(layer);
        return;
    }
    if (squareTopCornersEnabled && !shouldFloatSecondaryLayer(layer)) {
        applySquareTopCorners(layer);
    } else {
        if (isCenterHUDPillLayer(layer)) {
            CACornerMask allCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                      kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
            if (layer.maskedCorners != allCorners)
                origSetMaskedCorners(layer, @selector(setMaskedCorners:), allCorners);
        }
        syncTopOverlayForLayerWithSiblings(layer, nil, nil, YES);
        undockLayerIfNeeded(layer);
    }
}

static void walkAndRefreshLayerTree(CALayer *layer, NSMutableSet<CALayer *> *visited) {
    if (!layer || [visited containsObject:layer]) return;
    [visited addObject:layer];
    refreshLayerForCurrentConfig(layer);
    NSArray<CALayer *> *subs = [layer.sublayers copy];
    for (CALayer *sub in subs)
        walkAndRefreshLayerTree(sub, visited);
}

static void refreshWindowFrameForCurrentConfig(NSWindow *win) {
    if (!isCenterHUDWindowClass(win) || win.frame.size.height <= 100.0) return;
    NSRect f = win.frame;
    for (NSScreen *screen in [NSScreen screens]) {
        NSRect sf = screen.frame;
        if (fabs(f.size.width - sf.size.width) >= 2.0) continue;
        CGFloat top = f.origin.y + f.size.height;
        CGFloat screenTop = sf.origin.y + sf.size.height;
        if (squareTopCornersEnabled && fabs(top - screenTop) < 0.5) {
            f.size.height += kWindowTopExtension;
            origWinSetFrameDisplay(win, @selector(setFrame:display:), f, YES);
            return;
        }
        if (!squareTopCornersEnabled && fabs(top - (screenTop + kWindowTopExtension)) < 0.5) {
            f.size.height -= kWindowTopExtension;
            origWinSetFrameDisplay(win, @selector(setFrame:display:), f, YES);
            return;
        }
    }
}

void NIUpdateCornerConfig(NIConfig config, os_log_t log) {
    BOOL effectiveSquare = config.enabled && config.squareTopCorners;
    CGFloat newEarRadius = (config.earRadius > 0.0) ? config.earRadius : 0.0;
    if (!atomic_load(&installed)) {
        if (!effectiveSquare) return;
        if (!NIInstallCornerHooks(config, log)) return;
    }

    squareTopCornersEnabled = effectiveSquare;
    floatingBubblesEnabled = config.floatingBubbles;
    matchCornerRadiusEnabled = config.matchCornerRadius;
    configuredEarRadius = newEarRadius;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    NSMutableSet<CALayer *> *visited = [NSMutableSet set];
    NSMutableSet<NSWindow *> *windows = [NSMutableSet set];
    for (NSWindow *w in [[NSApplication sharedApplication] windows]) {
        if (isCenterHUDWindowClass(w) && w.frame.size.height > 100.0)
            [windows addObject:w];
    }
    for (NSWindow *w in trackedWindows) {
        if (isCenterHUDWindowClass(w) && w.frame.size.height > 100.0)
            [windows addObject:w];
    }
    for (NSWindow *w in windows) {
        refreshWindowFrameForCurrentConfig(w);
        CALayer *rootLayer = w.contentView.superview.layer ?: w.contentView.layer;
        walkAndRefreshLayerTree(rootLayer, visited);
    }
    for (CALayer *layer in [trackedLayers allObjects]) {
        if (![visited containsObject:layer]) {
            [visited addObject:layer];
            refreshLayerForCurrentConfig(layer);
        }
    }

    [CATransaction commit];
    os_log(log, "Live-reloaded corner config: enabled=%d squareTopCorners=%d floatingBubbles=%d matchCornerRadius=%d earRadius=%.1f pt (refreshed %lu layers)",
           config.enabled, squareTopCornersEnabled, floatingBubblesEnabled, matchCornerRadiusEnabled, configuredEarRadius, (unsigned long)visited.count);
}

static BOOL checkSignature(Method m, const char *expected) {
    return m && strcmp(method_getTypeEncoding(m), expected) == 0;
}

BOOL NIInstallCornerHooks(NIConfig config, os_log_t log) {
    if (!config.enabled || !config.squareTopCorners) {
        os_log(log, "Corner hooks inactive (enabled=%d squareTopCorners=%d), preserving native pill corners",
               config.enabled, config.squareTopCorners);
        return NO;
    }
    if (atomic_load(&installed)) return NO;

    Class layerCls = [CALayer class];
    Method mCurve = class_getInstanceMethod(layerCls, @selector(setCornerCurve:));
    Method mRadius = class_getInstanceMethod(layerCls, @selector(setCornerRadius:));
    Method mMask = class_getInstanceMethod(layerCls, @selector(setMaskedCorners:));
    Method mMasksToBounds = class_getInstanceMethod(layerCls, @selector(setMasksToBounds:));
    Method mHidden = class_getInstanceMethod(layerCls, @selector(setHidden:));
    Method mOpacity = class_getInstanceMethod(layerCls, @selector(setOpacity:));
    Method mBgColor = class_getInstanceMethod(layerCls, @selector(setBackgroundColor:));
    Method mAdd = class_getInstanceMethod(layerCls, @selector(addSublayer:));
    Method mInsIdx = class_getInstanceMethod(layerCls, @selector(insertSublayer:atIndex:));
    Method mInsBelow = class_getInstanceMethod(layerCls, @selector(insertSublayer:below:));
    Method mInsAbove = class_getInstanceMethod(layerCls, @selector(insertSublayer:above:));
    Method mSetSubs = class_getInstanceMethod(layerCls, @selector(setSublayers:));
    Method mFilters = class_getInstanceMethod(layerCls, @selector(setFilters:));
    Method mPos = class_getInstanceMethod(layerCls, @selector(setPosition:));
    Method mBounds = class_getInstanceMethod(layerCls, @selector(setBounds:));
    Method mAddAnim = class_getInstanceMethod(layerCls, @selector(addAnimation:forKey:));
    Method mViewFrame = class_getInstanceMethod([NSView class], @selector(setFrame:));
    Method mWinInit = class_getInstanceMethod([NSWindow class], @selector(initWithContentRect:styleMask:backing:defer:));
    Method mWinFrame = class_getInstanceMethod([NSWindow class], @selector(setFrame:display:));
    Method mWinFrameAnim = class_getInstanceMethod([NSWindow class], @selector(setFrame:display:animate:));

    if (!checkSignature(mCurve, "v24@0:8@16") ||
        !checkSignature(mRadius, "v24@0:8d16") ||
        !checkSignature(mMask, "v24@0:8Q16") ||
        !checkSignature(mMasksToBounds, "v20@0:8B16") ||
        !checkSignature(mHidden, "v20@0:8B16") ||
        !checkSignature(mOpacity, "v20@0:8f16") ||
        !checkSignature(mBgColor, "v24@0:8^{CGColor=}16") ||
        !checkSignature(mAdd, "v24@0:8@16") ||
        !checkSignature(mInsIdx, "v28@0:8@16I24") ||
        !checkSignature(mInsBelow, "v32@0:8@16@24") ||
        !checkSignature(mInsAbove, "v32@0:8@16@24") ||
        !checkSignature(mSetSubs, "v24@0:8@16") ||
        !checkSignature(mFilters, "v24@0:8@16") ||
        !checkSignature(mPos, "v32@0:8{CGPoint=dd}16") ||
        !checkSignature(mBounds, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16") ||
        !checkSignature(mAddAnim, "v32@0:8@16@24") ||
        !checkSignature(mViewFrame, "v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16") ||
        !checkSignature(mWinInit, "@68@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16Q48Q56B64") ||
        !checkSignature(mWinFrame, "v52@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16B48") ||
        !checkSignature(mWinFrameAnim, "v56@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16B48B52")) {
        os_log_error(log, "CALayer/NSView/NSWindow corner ABI unavailable, skipping squareTopCorners hooks");
        return NO;
    }

    cornerLog = log;
    squareTopCornersEnabled = config.squareTopCorners;
    floatingBubblesEnabled = config.floatingBubbles;
    matchCornerRadiusEnabled = config.matchCornerRadius;
    configuredEarRadius = (config.earRadius > 0.0) ? config.earRadius : 0.0;
    sdfElementLayerClass = NSClassFromString(@"CASDFElementLayer");
    trackedLayers = [NSHashTable weakObjectsHashTable];
    trackedWindows = [NSHashTable weakObjectsHashTable];

    origSetCornerCurve = (SetCurveIMP)method_getImplementation(mCurve);
    origSetCornerRadius = (SetRadiusIMP)method_getImplementation(mRadius);
    origSetMaskedCorners = (SetMaskedCornersIMP)method_getImplementation(mMask);
    origSetMasksToBounds = (SetMasksToBoundsIMP)method_getImplementation(mMasksToBounds);
    origSetHidden = (SetHiddenIMP)method_getImplementation(mHidden);
    origSetOpacity = (SetOpacityIMP)method_getImplementation(mOpacity);
    origSetBackgroundColor = (SetBackgroundColorIMP)method_getImplementation(mBgColor);
    origAddSublayer = (AddSublayerIMP)method_getImplementation(mAdd);
    origInsertSublayerAtIndex = (InsertSublayerAtIndexIMP)method_getImplementation(mInsIdx);
    origInsertSublayerBelow = (InsertSublayerRelativeIMP)method_getImplementation(mInsBelow);
    origInsertSublayerAbove = (InsertSublayerRelativeIMP)method_getImplementation(mInsAbove);
    origSetSublayers = (SetSublayersIMP)method_getImplementation(mSetSubs);
    origSetFilters = (SetFiltersIMP)method_getImplementation(mFilters);
    origSetPosition = (SetPositionIMP)method_getImplementation(mPos);
    origSetBounds = (SetBoundsIMP)method_getImplementation(mBounds);
    origAddAnimation = (AddAnimationIMP)method_getImplementation(mAddAnim);
    origViewSetFrame = (ViewSetFrameIMP)method_getImplementation(mViewFrame);
    origWinInit = (WinInitIMP)method_getImplementation(mWinInit);
    origWinSetFrameDisplay = (WinSetFrameDisplayIMP)method_getImplementation(mWinFrame);
    origWinSetFrameDisplayAnimate = (WinSetFrameDisplayAnimateIMP)method_getImplementation(mWinFrameAnim);

    method_setImplementation(mCurve, (IMP)niSetCornerCurve);
    method_setImplementation(mRadius, (IMP)niSetCornerRadius);
    method_setImplementation(mMask, (IMP)niSetMaskedCorners);
    method_setImplementation(mMasksToBounds, (IMP)niSetMasksToBounds);
    method_setImplementation(mHidden, (IMP)niSetHidden);
    method_setImplementation(mOpacity, (IMP)niSetOpacity);
    method_setImplementation(mBgColor, (IMP)niSetBackgroundColor);
    method_setImplementation(mAdd, (IMP)niAddSublayer);
    method_setImplementation(mInsIdx, (IMP)niInsertSublayerAtIndex);
    method_setImplementation(mInsBelow, (IMP)niInsertSublayerBelow);
    method_setImplementation(mInsAbove, (IMP)niInsertSublayerAbove);
    method_setImplementation(mSetSubs, (IMP)niSetSublayers);
    method_setImplementation(mFilters, (IMP)niSetFilters);
    method_setImplementation(mPos, (IMP)niSetPosition);
    method_setImplementation(mBounds, (IMP)niSetBounds);
    method_setImplementation(mAddAnim, (IMP)niAddAnimation);
    method_setImplementation(mViewFrame, (IMP)niViewSetFrame);
    method_setImplementation(mWinInit, (IMP)niWinInit);
    method_setImplementation(mWinFrame, (IMP)niWinSetFrameDisplay);
    method_setImplementation(mWinFrameAnim, (IMP)niWinSetFrameDisplayAnimate);

    // Optional private QuartzCore CAPresentationModifier hooks for MenuBarCore fluid spring animations.
    BOOL pmHooked = NO;
    Class pmCls = NSClassFromString(@"CAPresentationModifier");
    Method mAddPM = class_getInstanceMethod(layerCls, NSSelectorFromString(@"addPresentationModifier:"));
    Method mRemPM = class_getInstanceMethod(layerCls, NSSelectorFromString(@"removePresentationModifier:"));
    Method mPMVal = pmCls ? class_getInstanceMethod(pmCls, @selector(setValue:)) : NULL;
    Method mPMValVel = pmCls ? class_getInstanceMethod(pmCls, @selector(setValue:velocity:)) : NULL;
    if (checkSignature(mAddPM, "v24@0:8@16") &&
        checkSignature(mRemPM, "v24@0:8@16") &&
        checkSignature(mPMVal, "v24@0:8@16") &&
        checkSignature(mPMValVel, "v32@0:8@16@24")) {
        origAddPresentationModifier = (AddPresentationModifierIMP)method_getImplementation(mAddPM);
        origRemovePresentationModifier = (RemovePresentationModifierIMP)method_getImplementation(mRemPM);
        origPMSetValue = (PMSetValueIMP)method_getImplementation(mPMVal);
        origPMSetValueVelocity = (PMSetValueVelocityIMP)method_getImplementation(mPMValVel);
        method_setImplementation(mAddPM, (IMP)niAddPresentationModifier);
        method_setImplementation(mRemPM, (IMP)niRemovePresentationModifier);
        method_setImplementation(mPMVal, (IMP)niPMSetValue);
        method_setImplementation(mPMValVel, (IMP)niPMSetValueVelocity);
        pmHooked = YES;
    }

    atomic_store(&installed, true);
    os_log(log, "Installed CALayer/NSView/NSWindow squareTopCorners + top-dock + unified overlay hooks (windowExt=+%.1f pt, metaballBleed=+%.1f pt, campoSDFBleed=+%.1f pt, campoSDF=%d, matchCornerRadius=%d, earRadius=%.1f pt, floatingBubbles=%d, pmHook=%d)",
           kWindowTopExtension, kMetaballTopBleed, kCampoSDFTopBleed, sdfElementLayerClass != Nil, matchCornerRadiusEnabled, configuredEarRadius, floatingBubblesEnabled, pmHooked);
    return YES;
}
