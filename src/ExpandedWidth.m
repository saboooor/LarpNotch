#import "LarpNotch.h"
#import "ActivityMetrics.h"
#import <objc/runtime.h>
#import <stdatomic.h>
#import <math.h>

static os_log_t widthLog;
static atomic_bool initialized, enabled, didLog, didLogDynamic, didLogSceneMin;
static atomic_bool hookedElemSetter, hookedHostedSetter;
static double renderedWidth;
static double integratedMinWidth;
static Class dimensionClass, itemClass;
static SEL selElemMin, selHostedMin;

typedef void (*SetSizeValueIMP)(id, SEL, NSValue *);
typedef void (*SetValueForPropIMP)(id, SEL, id, SEL);
typedef void (*AddSceneExtIMP)(id, SEL, Class);
typedef void (*AddSceneExtApplyIMP)(id, SEL, Class, id);
typedef id (*ParamsInitSpecIMP)(id, SEL, id);
typedef void (*UpdateBlockIMP)(id, SEL, id);
typedef void (*PerformUpdateCompIMP)(id, SEL, id, id);
static SetSizeValueIMP origSetElementViewMinSize;
static SetSizeValueIMP origSetHostedMinSize;
static SetValueForPropIMP origSetValueForProperty;
static AddSceneExtIMP origAddSceneExtension;
static AddSceneExtApplyIMP origAddSceneExtensionApplying;
static ParamsInitSpecIMP origParamsInitSpec;
static UpdateBlockIMP origParamsUpdateBlock;
static UpdateBlockIMP origScenePerformUpdate;
static PerformUpdateCompIMP origScenePerformUpdateComp;

static BOOL signature(Class cls, SEL sel, const char *expected) {
    Method m = class_getInstanceMethod(cls, sel);
    return m && !strcmp(method_getTypeEncoding(m), expected);
}

static BOOL isObjectArgVoidSignature(Method m) {
    if (!m) return NO;
    const char *enc = method_getTypeEncoding(m);
    return enc && (!strcmp(enc, "v24@0:8@16") || !strcmp(enc, "v24@0:8@\"NSValue\"16"));
}

static NSValue *adjustedIntegratedMinSize(NSValue *sizeVal, const char *setterName) {
    if (!atomic_load(&enabled) || !sizeVal || ![sizeVal isKindOfClass:[NSValue class]]) return sizeVal;
    const char *t = [sizeVal objCType];
    if (!t || (strcmp(t, @encode(CGSize)) != 0 && strcmp(t, @encode(NSSize)) != 0))
        return sizeVal;
    CGSize sz = CGSizeZero;
    [sizeVal getValue:&sz size:sizeof(sz)];
    double target = fmin(integratedMinWidth, 408.0);
    // Expanded integrated Live Activity scenes pass the notch footprint (~208 x 37.5 pt)
    // as elementViewMinimumSize, while compact/minimal roles pass width 0.
    if (sz.width >= 180.0 && sz.width < target && sz.height >= 30.0 && sz.height <= 45.0) {
        CGFloat origW = sz.width;
        sz.width = target;
        if (!atomic_exchange(&didLogSceneMin, true)) {
            os_log(widthLog, "Expanded integrated scene %{public}s %.1f x %.1f -> %.1f x %.1f pt",
                   setterName, origW, sz.height, sz.width, sz.height);
        }
        return [NSValue valueWithBytes:&sz objCType:t];
    }
    return sizeVal;
}

static void niSetElementViewMinSize(id self, SEL cmd, NSValue *sizeVal) {
    origSetElementViewMinSize(self, cmd, adjustedIntegratedMinSize(sizeVal, "elementViewMinimumSize"));
}

static void niSetHostedMinSize(id self, SEL cmd, NSValue *sizeVal) {
    origSetHostedMinSize(self, cmd, adjustedIntegratedMinSize(sizeVal, "hostedMinimumSize"));
}

static void tryHookRealizedSceneMinSizeSetters(void) {
    if (atomic_load(&hookedElemSetter) && atomic_load(&hookedHostedSetter)) return;
    Class sceneSettingsCls = NSClassFromString(@"FBSSceneSettings");
    if (!sceneSettingsCls) return;
    if (!atomic_load(&hookedElemSetter)) {
        Method mElem = class_getInstanceMethod(sceneSettingsCls, NSSelectorFromString(@"setElementViewMinimumSize:"));
        if (isObjectArgVoidSignature(mElem) && !atomic_exchange(&hookedElemSetter, true)) {
            origSetElementViewMinSize = (SetSizeValueIMP)method_getImplementation(mElem);
            method_setImplementation(mElem, (IMP)niSetElementViewMinSize);
            os_log(widthLog, "Hooked realized -[FBSSceneSettings setElementViewMinimumSize:] (target=%.2f pt)",
                   fmin(integratedMinWidth, 408.0));
        }
    }
    if (!atomic_load(&hookedHostedSetter)) {
        Method mHosted = class_getInstanceMethod(sceneSettingsCls, NSSelectorFromString(@"setHostedMinimumSize:"));
        if (isObjectArgVoidSignature(mHosted) && !atomic_exchange(&hookedHostedSetter, true)) {
            origSetHostedMinSize = (SetSizeValueIMP)method_getImplementation(mHosted);
            method_setImplementation(mHosted, (IMP)niSetHostedMinSize);
            os_log(widthLog, "Hooked realized -[FBSSceneSettings setHostedMinimumSize:] (target=%.2f pt)",
                   fmin(integratedMinWidth, 408.0));
        }
    }
}

static void niSetValueForProperty(id self, SEL cmd, id val, SEL prop) {
    if (prop && (prop == selElemMin || prop == selHostedMin)) {
        val = adjustedIntegratedMinSize(val, sel_getName(prop));
    }
    origSetValueForProperty(self, cmd, val, prop);
}

static void niAddSceneExtension(id self, SEL cmd, Class extCls) {
    origAddSceneExtension(self, cmd, extCls);
    tryHookRealizedSceneMinSizeSetters();
}

static void niAddSceneExtensionApplying(id self, SEL cmd, Class extCls, id settings) {
    origAddSceneExtensionApplying(self, cmd, extCls, settings);
    tryHookRealizedSceneMinSizeSetters();
}

static id niParamsInitSpec(id self, SEL cmd, id spec) {
    id res = origParamsInitSpec(self, cmd, spec);
    tryHookRealizedSceneMinSizeSetters();
    return res;
}

static void niParamsUpdateBlock(id self, SEL cmd, id block) {
    tryHookRealizedSceneMinSizeSetters();
    origParamsUpdateBlock(self, cmd, block);
}

static void niScenePerformUpdate(id self, SEL cmd, id block) {
    tryHookRealizedSceneMinSizeSetters();
    origScenePerformUpdate(self, cmd, block);
}

static void niScenePerformUpdateComp(id self, SEL cmd, id block, id comp) {
    tryHookRealizedSceneMinSizeSetters();
    origScenePerformUpdateComp(self, cmd, block, comp);
}

static void installSceneMinimumSizeHooks(os_log_t log) {
    selElemMin = NSSelectorFromString(@"elementViewMinimumSize");
    selHostedMin = NSSelectorFromString(@"hostedMinimumSize");

    Class fbsSettingsCls = NSClassFromString(@"FBSSettings");
    BOOL hookedBase = NO;
    if (fbsSettingsCls) {
        Method mSetProp = class_getInstanceMethod(fbsSettingsCls, NSSelectorFromString(@"setValue:forProperty:"));
        if (mSetProp && !strcmp(method_getTypeEncoding(mSetProp), "v32@0:8@16:24")) {
            origSetValueForProperty = (SetValueForPropIMP)method_getImplementation(mSetProp);
            method_setImplementation(mSetProp, (IMP)niSetValueForProperty);
            hookedBase = YES;
        }
        Method mAddExt = class_getInstanceMethod(fbsSettingsCls, NSSelectorFromString(@"_addSceneExtension:"));
        if (mAddExt && !strcmp(method_getTypeEncoding(mAddExt), "v24@0:8#16")) {
            origAddSceneExtension = (AddSceneExtIMP)method_getImplementation(mAddExt);
            method_setImplementation(mAddExt, (IMP)niAddSceneExtension);
            hookedBase = YES;
        }
        Method mAddExtApply = class_getInstanceMethod(fbsSettingsCls, NSSelectorFromString(@"_addSceneExtension:applyingSettings:"));
        if (mAddExtApply && !strcmp(method_getTypeEncoding(mAddExtApply), "v32@0:8#16@24")) {
            origAddSceneExtensionApplying = (AddSceneExtApplyIMP)method_getImplementation(mAddExtApply);
            method_setImplementation(mAddExtApply, (IMP)niAddSceneExtensionApplying);
            hookedBase = YES;
        }
    }
    Class paramsCls = NSClassFromString(@"FBSSceneParameters");
    if (paramsCls) {
        Method mInitSpec = class_getInstanceMethod(paramsCls, NSSelectorFromString(@"initWithSpecification:"));
        if (mInitSpec && !strcmp(method_getTypeEncoding(mInitSpec), "@24@0:8@16")) {
            origParamsInitSpec = (ParamsInitSpecIMP)method_getImplementation(mInitSpec);
            method_setImplementation(mInitSpec, (IMP)niParamsInitSpec);
            hookedBase = YES;
        }
        Method mUpdBlk = class_getInstanceMethod(paramsCls, NSSelectorFromString(@"updateSettingsWithBlock:"));
        if (mUpdBlk && !strcmp(method_getTypeEncoding(mUpdBlk), "v24@0:8@?16")) {
            origParamsUpdateBlock = (UpdateBlockIMP)method_getImplementation(mUpdBlk);
            method_setImplementation(mUpdBlk, (IMP)niParamsUpdateBlock);
            hookedBase = YES;
        }
    }
    Class sceneCls = NSClassFromString(@"FBScene");
    if (sceneCls) {
        Method mPerfUpd = class_getInstanceMethod(sceneCls, NSSelectorFromString(@"performUpdate:"));
        if (mPerfUpd && !strcmp(method_getTypeEncoding(mPerfUpd), "v24@0:8@?16")) {
            origScenePerformUpdate = (UpdateBlockIMP)method_getImplementation(mPerfUpd);
            method_setImplementation(mPerfUpd, (IMP)niScenePerformUpdate);
            hookedBase = YES;
        }
        Method mPerfUpdComp = class_getInstanceMethod(sceneCls, NSSelectorFromString(@"performUpdate:withCompletion:"));
        if (mPerfUpdComp && !strcmp(method_getTypeEncoding(mPerfUpdComp), "v32@0:8@?16@?24")) {
            origScenePerformUpdateComp = (PerformUpdateCompIMP)method_getImplementation(mPerfUpdComp);
            method_setImplementation(mPerfUpdComp, (IMP)niScenePerformUpdateComp);
            hookedBase = YES;
        }
    }
    tryHookRealizedSceneMinSizeSetters();
    if (hookedBase || atomic_load(&hookedElemSetter) || atomic_load(&hookedHostedSetter)) {
        os_log(log, "Installed FBSSettings integrated minimumSize hooks (base=%d target=%.2f pt)",
               hookedBase, fmin(integratedMinWidth, 408.0));
    }
}

void NIEnableExpandedWidth(NIConfig config, os_log_t log) {
    if (atomic_load(&initialized)) {
        NIUpdateExpandedWidthConfig(config, log);
        return;
    }
    itemClass = NSClassFromString(@"ActivityUIServices.ActivityItemMetricsRequest");
    dimensionClass = NSClassFromString(@"ActivityUIServices.SizeDimensionRequest");
    if (!NIOriginalApertureInit ||
        !signature(itemClass, @selector(scaleFactor), "d16@0:8") ||
        !signature(itemClass, @selector(widthRequest), "@16@0:8") ||
        !signature(itemClass, @selector(setWidthRequest:), "v24@0:8@16") ||
        !signature(dimensionClass, @selector(minimum), "d16@0:8") ||
        !signature(dimensionClass, @selector(maximum), "d16@0:8") ||
        !signature(dimensionClass, @selector(type), "q16@0:8") ||
        !signature(dimensionClass, @selector(initWithMinimum:maximum:type:), "@40@0:8d16d24q32")) {
        os_log_error(log, "ActivityUIServices metrics ABI unavailable, preserving native widths");
        return;
    }
    widthLog = log;
    renderedWidth = config.expandedWidth;
    integratedMinWidth = config.nowPlayingWidth;
    atomic_store(&enabled, config.enabled);
    atomic_store(&initialized, true);
    installSceneMinimumSizeHooks(log);
    os_log(log, "Expanded width ready, enabled=%d target=%.2f pt", config.enabled, renderedWidth);
}

void NIUpdateExpandedWidthConfig(NIConfig config, os_log_t log) {
    if (!atomic_load(&initialized)) return;
    bool prevEnabled = atomic_exchange(&enabled, config.enabled);
    if (prevEnabled != config.enabled ||
        renderedWidth != config.expandedWidth ||
        integratedMinWidth != config.nowPlayingWidth) {
        renderedWidth = config.expandedWidth;
        integratedMinWidth = config.nowPlayingWidth;
        os_log(log, "Reloaded expanded widths: enabled=%d expandedWidth=%.2f pt nowPlayingWidth=%.2f pt",
               config.enabled, renderedWidth, integratedMinWidth);
    }
}

static void adjustWidth(id<NIActivityItem> item, CGSize obstruction) {
    if (![item isKindOfClass:itemClass]) return;
    id<NIDimension> width = [item widthRequest];
    if (![width isKindOfClass:dimensionClass]) return;
    double scale = [item scaleFactor];
    if (!isfinite(scale) || !(obstruction.width > 0 && obstruction.height > 0 &&
                              obstruction.width * scale < renderedWidth)) return;

    double target;
    const BOOL dynamic = scale == 1.0 && width.minimum == 208 && width.maximum == 408 &&
                         CGSizeEqualToSize(obstruction, CGSizeMake(210, 40));
    if (dynamic) {
        // The media client reports 286 pt even with a 386 pt dynamic minimum.
        if (!NIFixedDimension) return;
        target = fmin(renderedWidth, width.maximum);
    } else if (fabs(scale - 0.8) <= 0.0001 && width.minimum == 374 && width.maximum == 374) {
        target = renderedWidth / scale;
    } else {
        return;
    }
    // Replace only this item's dimension. Other roles may share the original.
    id<NIDimension> replacement = dynamic
        ? (__bridge_transfer id)NIFixedDimension(target, (__bridge void *)dimensionClass)
        : [(id<NIDimension>)[dimensionClass alloc] initWithMinimum:target maximum:target type:[width type]];
    if (!replacement || [replacement minimum] != target || [replacement maximum] != target) return;
    [item setWidthRequest:replacement];
    if (dynamic) {
        if (!atomic_exchange(&didLogDynamic, true))
            os_log(widthLog, "Dynamic expanded width %.1f..%.1f -> fixed %.1f..%.1f pt, obstruction=%.1f",
                   width.minimum, width.maximum, item.widthRequest.minimum, item.widthRequest.maximum,
                   obstruction.width);
    } else if (!atomic_exchange(&didLog, true)) {
        double applied = [[item widthRequest] minimum];
        os_log(widthLog, "Expanded width original=%.2f overridden=%.2f scale=%.3f rendered=%.2f -> %.2f pt",
               [width minimum], applied, scale, [width minimum] * scale, applied * scale);
    }
}

static void *NI_SWIFT apertureInit(NI_METRIC_ARGS) {
    if (atomic_load(&enabled) && expanded != leading && expanded != trailing && expanded != minimal)
        adjustWidth((__bridge id<NIActivityItem>)expanded, obstruction);
    return NIOriginalApertureInit(obstruction, margin, expanded, leading, trailing, minimal, selfObject);
}

// dyld binds this pair at launch. Calls from this image retain the original binding.
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement, *original; } apertureBinding = {
    (const void *)apertureInit, (const void *)NIOriginalApertureInit
};
