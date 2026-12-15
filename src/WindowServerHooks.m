#define NI_NO_APPKIT 1
#import "LarpNotch.h"
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <math.h>
#import <notify.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <string.h>
#import <unistd.h>
#if __has_include(<ptrauth.h>)
#import <ptrauth.h>
#endif

// CoreUI display shape type enum values observed in SkyLight's evaluate_display_parts:
//   0 = display outline (physical mm bounding rectangle)
//   5 = top-left corner physical path
//   6 = top-right corner physical path
//   7 = bottom-left corner physical path
//   8 = bottom-right corner physical path
static const unsigned long kCUIDisplayShapeOutline = 0;
static const unsigned long kCUIDisplayShapeTopLeft = 5;
static const unsigned long kCUIDisplayShapeTopRight = 6;
static const unsigned long kCUIDisplayShapeBottomLeft = 7;
static const unsigned long kCUIDisplayShapeBottomRight = 8;

typedef CGPathRef (*CUICreateDisplayShapeAndComputeCornerRadiusFn)(unsigned long displayID,
                                                                   unsigned long shapeType,
                                                                   double *outRadius);

// Layout of libc++ std::vector<std::shared_ptr<WS::Displays::Display>>:
//   begin/end point to contiguous { Display *ptr; void *controlBlock; } entries.
typedef struct {
    void *ptr;
    void *ctrl;
} WSSharedDisplayPtr;

typedef struct {
    const WSSharedDisplayPtr *begin;
    const WSSharedDisplayPtr *end;
} WSDisplayVector;

typedef void *(*WSCAManagerFn)(void);
typedef const WSDisplayVector *(*WSActiveDisplaysFn)(const void *manager);
typedef void (*WSEvaluateDisplayPartsFn)(void *display);
typedef CGRect (*WSFullscreenContentBoundsFn)(const void *display);
typedef void (*WSUpdateCursorRestrictionATLMFn)(void);
typedef void (*WSInvalidateStateSeedFn)(void *manager, bool notifyClients);
typedef void (*WSBroadcastSoftCursorROIFn)(void *manager, CGRect roi);
typedef bool (*WSSLCAIsBuiltinFn)(const void *display);
typedef void *(*WSCGXWindowByIDFn)(uint32_t wid);
typedef void (*WSCursorWorkspaceAddWindowFn)(void *cgxWindow);
typedef void (*WSScheduleUpdateAllDisplaysFn)(void *session, uint32_t flags, CFStringRef reason);
typedef uint32_t (*CARenderUpdateGetGainMapLayerCountFn)(void *renderUpdate);
typedef bool (*CARenderUpdateCopyGainMapInfoFromUpdateFn)(void *renderUpdate, void **infos, uint32_t maxCount);

typedef struct {
    void **cuiHookSlot;
    void **gainMapLayerCountSlot;
    void **copyGainMapInfoSlot;
    WSCAManagerFn caManager;
    WSActiveDisplaysFn activeDisplays;
    WSEvaluateDisplayPartsFn evaluateDisplayParts;
    WSFullscreenContentBoundsFn fullscreenBounds;
    WSUpdateCursorRestrictionATLMFn updateCursorATLM;
    WSInvalidateStateSeedFn invalidateStateSeed;
    WSBroadcastSoftCursorROIFn broadcastSoftCursorROI;
    WSSLCAIsBuiltinFn slcaIsBuiltin;
    WSCGXWindowByIDFn windowByID;
    WSCursorWorkspaceAddWindowFn cursorWorkspaceAddWindow;
    WSScheduleUpdateAllDisplaysFn scheduleUpdateAllDisplays;
} WSSkyLightSymbols;

static WSSkyLightSymbols gWS;
static CUICreateDisplayShapeAndComputeCornerRadiusFn gOrigCUICreateDisplayShape;
static CARenderUpdateGetGainMapLayerCountFn gOrigGetGainMapLayerCount;
static CARenderUpdateCopyGainMapInfoFromUpdateFn gOrigCopyGainMapInfo;
static os_log_t gWSLog;
static atomic_bool gWSHooksInstalled;
static atomic_bool gWSNativeActive;
static _Atomic uint32_t gWSCornerBLWID;
static _Atomic uint32_t gWSCornerBRWID;
static os_unfair_lock gWSStateLock = OS_UNFAIR_LOCK_INIT;
static double gWSOverrideRadiusPt = 0.0;
static double gWSLastAppliedRadiusPt = -1.0;
static BOOL gWSLastAppliedActive = NO;
static BOOL gWSHasAppliedOnce = NO;
static double gWSCurrentEvalLogicalWidth = 0.0;
static BOOL gWSCurrentEvalHitBuiltin = NO;
static BOOL gWSIsRefreshingOnMain = NO;
static double gWSLastResolvedRadiusPt = 24.0;
static atomic_bool gWSROIRefreshPending;

static void refreshSoftCursorROIOnlyOnMainQueue(void);

static inline void *signCodePointer(void *rawAddr) {
    if (!rawAddr) return NULL;
#if __has_feature(ptrauth_calls)
    return ptrauth_sign_unauthenticated(rawAddr, ptrauth_key_function_pointer, 0);
#else
    return rawAddr;
#endif
}

static BOOL resolveSkyLightSymbols(WSSkyLightSymbols *out) {
    memset(out, 0, sizeof(*out));

    const uint32_t imageCount = _dyld_image_count();
    for (uint32_t i = 0; i < imageCount; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        const char *base = strrchr(name, '/');
        base = base ? base + 1 : name;
        if (strcmp(base, "SkyLight") != 0 || !strstr(name, "/SkyLight.framework/")) continue;

        const struct mach_header_64 *mh = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!mh || mh->magic != MH_MAGIC_64) continue;
        const intptr_t slide = _dyld_get_image_vmaddr_slide(i);

        const struct load_command *lc = (const struct load_command *)(mh + 1);
        const struct symtab_command *symtab = NULL;
        uintptr_t linkeditBase = 0;

        for (uint32_t c = 0; c < mh->ncmds; c++) {
            if (lc->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
                if (strcmp(seg->segname, SEG_LINKEDIT) == 0) {
                    linkeditBase = (uintptr_t)(seg->vmaddr + slide - seg->fileoff);
                }
            } else if (lc->cmd == LC_SYMTAB) {
                symtab = (const struct symtab_command *)lc;
            }
            lc = (const struct load_command *)((const uint8_t *)lc + lc->cmdsize);
        }

        if (!symtab || !linkeditBase) return NO;

        const struct nlist_64 *syms = (const struct nlist_64 *)(linkeditBase + symtab->symoff);
        const char *strs = (const char *)(linkeditBase + symtab->stroff);

        for (uint32_t s = 0; s < symtab->nsyms; s++) {
            if (syms[s].n_un.n_strx == 0 || syms[s].n_value == 0) continue;
            if ((syms[s].n_type & N_STAB) != 0) continue;

            const char *symName = strs + syms[s].n_un.n_strx;
            void *addr = (void *)(syms[s].n_value + slide);

            if (!out->cuiHookSlot &&
                (strcmp(symName, "__ZZL55getCUICreateDisplayShapeAndComputeCornerRadiusSymbolLocvE3ptr.0") == 0 ||
                 strncmp(symName, "__ZZL55getCUICreateDisplayShapeAndComputeCornerRadiusSymbolLocvE3ptr", 67) == 0)) {
                out->cuiHookSlot = (void **)addr;
            } else if (!out->caManager &&
                       strcmp(symName, "__ZN2WS8Displays9CAManagerEv") == 0) {
                out->caManager = (WSCAManagerFn)signCodePointer(addr);
            } else if (!out->activeDisplays &&
                       strcmp(symName, "__ZNK2WS8Displays11CAWSManager15active_displaysEv") == 0) {
                out->activeDisplays = (WSActiveDisplaysFn)signCodePointer(addr);
            } else if (!out->evaluateDisplayParts &&
                       strcmp(symName, "__ZN2WS8Displays7Display22evaluate_display_partsEv") == 0) {
                out->evaluateDisplayParts = (WSEvaluateDisplayPartsFn)signCodePointer(addr);
            } else if (!out->fullscreenBounds &&
                       strcmp(symName, "__ZNK2WS8Displays7Display25fullscreen_content_boundsEv") == 0) {
                out->fullscreenBounds = (WSFullscreenContentBoundsFn)signCodePointer(addr);
            } else if (!out->updateCursorATLM &&
                       strcmp(symName, "_WSUpdateCursorRestrictionATLM") == 0) {
                out->updateCursorATLM = (WSUpdateCursorRestrictionATLMFn)signCodePointer(addr);
            } else if (!out->invalidateStateSeed &&
                       strcmp(symName, "__ZN2WS8Displays11CAWSManager21invalidate_state_seedEb") == 0) {
                out->invalidateStateSeed = (WSInvalidateStateSeedFn)signCodePointer(addr);
            } else if (!out->broadcastSoftCursorROI &&
                       strcmp(symName, "__ZN2WS8Displays11CAWSManager48broadcast_centerhud_soft_cursor_roi_global_spaceE6CGRect") == 0) {
                out->broadcastSoftCursorROI = (WSBroadcastSoftCursorROIFn)signCodePointer(addr);
            } else if (!out->slcaIsBuiltin &&
                       strcmp(symName, "__ZNK2WS8Displays11SLCADisplay10is_builtinEv") == 0) {
                out->slcaIsBuiltin = (WSSLCAIsBuiltinFn)signCodePointer(addr);
            } else if (!out->windowByID &&
                       strcmp(symName, "_CGXWindowByID") == 0) {
                out->windowByID = (WSCGXWindowByIDFn)signCodePointer(addr);
            } else if (!out->cursorWorkspaceAddWindow &&
                       strcmp(symName, "_WSCursorWorkspaceAddWindow") == 0) {
                out->cursorWorkspaceAddWindow = (WSCursorWorkspaceAddWindowFn)signCodePointer(addr);
            } else if (!out->scheduleUpdateAllDisplays &&
                       strcmp(symName, "_CGXScheduleUpdateAllDisplays") == 0) {
                out->scheduleUpdateAllDisplays = (WSScheduleUpdateAllDisplaysFn)signCodePointer(addr);
            } else if (!out->gainMapLayerCountSlot &&
                       (strcmp(symName, "__ZZL46getCARenderUpdateGetGainMapLayerCountSymbolLocvE3ptr.0") == 0 ||
                        strncmp(symName, "__ZZL46getCARenderUpdateGetGainMapLayerCountSymbolLocvE3ptr", 58) == 0)) {
                out->gainMapLayerCountSlot = (void **)addr;
            } else if (!out->copyGainMapInfoSlot &&
                       (strcmp(symName, "__ZZL51getCARenderUpdateCopyGainMapInfoFromUpdateSymbolLocvE3ptr.0") == 0 ||
                        strncmp(symName, "__ZZL51getCARenderUpdateCopyGainMapInfoFromUpdateSymbolLocvE3ptr", 63) == 0)) {
                out->copyGainMapInfoSlot = (void **)addr;
            }
        }
        break;
    }

    return out->cuiHookSlot != NULL;
}

BOOL NIResolveWindowServerSymbolsForTesting(BOOL *outHasHookSlot, BOOL *outHasRefreshSymbols) {
    // Ensure SkyLight is loaded in the test process before scanning LC_SYMTAB.
    dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    WSSkyLightSymbols syms;
    BOOL hasSlot = resolveSkyLightSymbols(&syms);
    BOOL hasRefresh = (syms.caManager != NULL &&
                       syms.activeDisplays != NULL &&
                       syms.evaluateDisplayParts != NULL &&
                       syms.updateCursorATLM != NULL &&
                       syms.invalidateStateSeed != NULL &&
                       syms.broadcastSoftCursorROI != NULL &&
                       syms.windowByID != NULL &&
                       syms.cursorWorkspaceAddWindow != NULL &&
                       syms.scheduleUpdateAllDisplays != NULL &&
                       syms.gainMapLayerCountSlot != NULL &&
                       syms.copyGainMapInfoSlot != NULL);
    if (outHasHookSlot) *outHasHookSlot = hasSlot;
    if (outHasRefreshSymbols) *outHasRefreshSymbols = hasRefresh;
    return hasSlot && hasRefresh;
}

CGRect NIComputeBottomCornerSoftCursorROI(CGRect builtinDisplayBounds, double cornerRadiusPt) {
    if (CGRectIsNull(builtinDisplayBounds) ||
        CGRectIsEmpty(builtinDisplayBounds) ||
        CGRectIsInfinite(builtinDisplayBounds) ||
        !isfinite(builtinDisplayBounds.origin.x) ||
        !isfinite(builtinDisplayBounds.origin.y) ||
        builtinDisplayBounds.size.width <= 40.0 ||
        builtinDisplayBounds.size.height <= 40.0) {
        return CGRectNull;
    }

    const double effectiveRadius = (isfinite(cornerRadiusPt) && cornerRadiusPt > 0.5)
        ? cornerRadiusPt
        : 24.0;
    const double maxHeight = builtinDisplayBounds.size.height * 0.45;
    double roiHeight = ceil(effectiveRadius * 2.0) + 12.0;
    if (roiHeight < 28.0) roiHeight = 28.0;
    if (roiHeight > maxHeight) roiHeight = maxHeight;

    return CGRectMake(builtinDisplayBounds.origin.x,
                      builtinDisplayBounds.origin.y + builtinDisplayBounds.size.height - roiHeight,
                      builtinDisplayBounds.size.width,
                      roiHeight);
}

CGRect NIComputeCornerWindowSoftCursorLocalRect(double cornerRadiusPt) {
    const double r = (isfinite(cornerRadiusPt) && cornerRadiusPt > 0.5) ? cornerRadiusPt : 24.0;
    const double box = fmin(fmax(ceil(r * 2.0), 32.0), 220.0);
    // Extend 48 pt upward above the corner mask box so WindowServer transitions from the hardware
    // cursor plane to the composited cursor window before the arrow tail touches the rounded curve.
    return CGRectMake(0.0, 0.0, box, box + 48.0);
}

static BOOL isCornerOverlayRenderUpdate(void *renderUpdate) {
    if (!renderUpdate || !gWS.windowByID) return NO;
    if (!atomic_load(&gWSNativeActive)) return NO;

    const uint32_t wids[2] = {
        atomic_load(&gWSCornerBLWID),
        atomic_load(&gWSCornerBRWID),
    };
    for (size_t i = 0; i < 2; i++) {
        if (wids[i] == 0) continue;
        void *win = gWS.windowByID(wids[i]);
        if (!win) continue;
        // Matches SkyLight WSWindowSessionComputeSoftCursorROI offsets:
        //   caWin        = *(void **)(win + 0x18)
        //   activeIdx    = *(uint64_t *)(caWin + 0x638) (0 or 1)
        //   renderUpdate = *(void **)(caWin + 0x2d0 + activeIdx * 0x1b0)
        void *caWin = *(void *const *)((const uint8_t *)win + 0x18);
        if (!caWin) continue;
        const uint64_t activeIdx = *(const uint64_t *)((const uint8_t *)caWin + 0x638);
        if (activeIdx > 1) continue;
        void *winRenderUpdate = *(void *const *)((const uint8_t *)caWin + 0x2d0 + activeIdx * 0x1b0);
        if (winRenderUpdate == renderUpdate) {
            return YES;
        }
    }
    return NO;
}

static uint32_t hookCARenderUpdateGetGainMapLayerCount(void *renderUpdate) {
    CARenderUpdateGetGainMapLayerCountFn orig = gOrigGetGainMapLayerCount;
    const uint32_t stockCount = orig ? orig(renderUpdate) : 0;
    if (stockCount > 0) {
        return stockCount;
    }
    return isCornerOverlayRenderUpdate(renderUpdate) ? 1 : 0;
}

static bool hookCARenderUpdateCopyGainMapInfoFromUpdate(void *renderUpdate, void **infos, uint32_t maxCount) {
    CARenderUpdateGetGainMapLayerCountFn origCountFn = gOrigGetGainMapLayerCount;
    CARenderUpdateCopyGainMapInfoFromUpdateFn origCopyFn = gOrigCopyGainMapInfo;
    if (origCountFn && origCopyFn && origCountFn(renderUpdate) > 0) {
        return origCopyFn(renderUpdate, infos, maxCount);
    }
    if (!infos || maxCount == 0 || !infos[0] || !isCornerOverlayRenderUpdate(renderUpdate)) {
        return false;
    }

    os_unfair_lock_lock(&gWSStateLock);
    const double effectiveRadius = (gWSOverrideRadiusPt > 0.0) ? gWSOverrideRadiusPt : gWSLastResolvedRadiusPt;
    os_unfair_lock_unlock(&gWSStateLock);

    const CGRect localRect = NIComputeCornerWindowSoftCursorLocalRect(effectiveRadius);
    // CARenderUpdateGainMapLayerInfoCreate allocates 48-byte (0x30) CAGainMapLayerInfo entries.
    // WSWindowSessionComputeSoftCursorROI reads the window-local CGRect at offset +0x10..+0x28.
    uint8_t *info = (uint8_t *)infos[0];
    memset(info, 0, 0x30);
    info[0] = 1;
    info[1] = 1;
    memcpy(info + 0x10, &localRect, sizeof(localRect));
    return true;
}

CGPathRef NICreateMirroredBottomCornerPhysicalPath(CGPathRef topCornerPath,
                                                   CGRect physicalOutlineBounds,
                                                   BOOL isRight,
                                                   double topRadiusMM,
                                                   double targetScale,
                                                   double *outRadiusMM) {
    if (!topCornerPath ||
        CGRectIsEmpty(physicalOutlineBounds) ||
        CGRectIsInfinite(physicalOutlineBounds)) {
        if (outRadiusMM) *outRadiusMM = 0.0;
        return NULL;
    }

    // CoreUI physical display shapes use Y-down coordinates in millimeters:
    // top edge at minY (0), bottom edge at maxY (H). Mirror across y' = (minY + maxY) - y.
    const double mirrorY = CGRectGetMinY(physicalOutlineBounds) + CGRectGetMaxY(physicalOutlineBounds);
    CGAffineTransform xform = CGAffineTransformMake(1.0, 0.0, 0.0, -1.0, 0.0, mirrorY);

    double appliedScale = 1.0;
    if (isfinite(targetScale) && targetScale > 0.0 && fabs(targetScale - 1.0) > 1e-4) {
        const double maxDim = fmin(physicalOutlineBounds.size.width, physicalOutlineBounds.size.height) * 0.45;
        const double maxScale = (topRadiusMM > 1e-4) ? fmin(3.0, maxDim / topRadiusMM) : 3.0;
        appliedScale = fmin(fmax(targetScale, 0.05), fmax(0.05, maxScale));

        const double apexX = isRight ? CGRectGetMaxX(physicalOutlineBounds) : CGRectGetMinX(physicalOutlineBounds);
        const double apexY = CGRectGetMaxY(physicalOutlineBounds);
        CGAffineTransform toOrigin = CGAffineTransformMakeTranslation(-apexX, -apexY);
        CGAffineTransform scaleTx = CGAffineTransformMakeScale(appliedScale, appliedScale);
        CGAffineTransform fromOrigin = CGAffineTransformMakeTranslation(apexX, apexY);
        CGAffineTransform scaleAboutApex = CGAffineTransformConcat(toOrigin, CGAffineTransformConcat(scaleTx, fromOrigin));
        xform = CGAffineTransformConcat(xform, scaleAboutApex);
    }

    if (outRadiusMM) {
        *outRadiusMM = (isfinite(topRadiusMM) && topRadiusMM > 0.0) ? (topRadiusMM * appliedScale) : 0.0;
    }
    return CGPathCreateCopyByTransformingPath(topCornerPath, &xform);
}

static CGPathRef hookCUICreateDisplayShapeAndComputeCornerRadius(unsigned long displayID,
                                                                 unsigned long shapeType,
                                                                 double *outRadius) {
    CUICreateDisplayShapeAndComputeCornerRadiusFn orig = gOrigCUICreateDisplayShape;
    if (!orig) {
        if (outRadius) *outRadius = 0.0;
        return NULL;
    }

    if (displayID == 0) {
        gWSCurrentEvalHitBuiltin = YES;
    }

    CGPathRef stock = orig(displayID, shapeType, outRadius);
    if (stock != NULL) {
        return stock;
    }

    // Built-in display passes displayID == 0 in WS::Displays::Display::create_bezel_physical_path.
    if (displayID != 0 ||
        !atomic_load(&gWSNativeActive) ||
        (shapeType != kCUIDisplayShapeBottomLeft && shapeType != kCUIDisplayShapeBottomRight)) {
        if (outRadius) *outRadius = 0.0;
        return NULL;
    }

    const unsigned long topShapeType = (shapeType == kCUIDisplayShapeBottomLeft)
        ? kCUIDisplayShapeTopLeft
        : kCUIDisplayShapeTopRight;

    double topRadiusMM = 0.0;
    CGPathRef topPath = orig(displayID, topShapeType, &topRadiusMM);
    if (!topPath) {
        if (outRadius) *outRadius = 0.0;
        return NULL;
    }

    CGPathRef outlinePath = orig(displayID, kCUIDisplayShapeOutline, NULL);
    if (!outlinePath) {
        CGPathRelease(topPath);
        if (outRadius) *outRadius = 0.0;
        return NULL;
    }

    const CGRect outlineBounds = CGPathGetPathBoundingBox(outlinePath);
    CGPathRelease(outlinePath);

    os_unfair_lock_lock(&gWSStateLock);
    const double overridePt = gWSOverrideRadiusPt;
    os_unfair_lock_unlock(&gWSStateLock);

    double targetScale = 1.0;
    if (overridePt > 0.0 && topRadiusMM > 1e-4 && outlineBounds.size.width > 1.0) {
        const double logicalW = gWSCurrentEvalLogicalWidth;
        if (logicalW > 100.0) {
            const double topLogicalPt = topRadiusMM * (logicalW / outlineBounds.size.width);
            if (topLogicalPt > 0.5) {
                targetScale = overridePt / topLogicalPt;
            }
        }
    }

    double mirroredRadiusMM = 0.0;
    CGPathRef mirrored = NICreateMirroredBottomCornerPhysicalPath(topPath,
                                                                  outlineBounds,
                                                                  shapeType == kCUIDisplayShapeBottomRight,
                                                                  topRadiusMM,
                                                                  targetScale,
                                                                  &mirroredRadiusMM);
    CGPathRelease(topPath);

    if (mirrored && outlineBounds.size.width > 1.0 && mirroredRadiusMM > 1e-4) {
        const double logicalW = gWSCurrentEvalLogicalWidth;
        if (logicalW > 100.0) {
            const double resolvedPt = mirroredRadiusMM * (logicalW / outlineBounds.size.width);
            if (isfinite(resolvedPt) && resolvedPt > 0.5) {
                os_unfair_lock_lock(&gWSStateLock);
                gWSLastResolvedRadiusPt = resolvedPt;
                os_unfair_lock_unlock(&gWSStateLock);
            }
        }
        // If WindowServer re-evaluated displays outside our config reload (e.g. display scaling/arrangement change),
        // keep the bottom soft-cursor ROI aligned with the new built-in display bounds.
        if (!gWSIsRefreshingOnMain && !atomic_exchange(&gWSROIRefreshPending, true)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                atomic_store(&gWSROIRefreshPending, false);
                refreshSoftCursorROIOnlyOnMainQueue();
            });
        }
    }

    if (outRadius) *outRadius = mirrored ? mirroredRadiusMM : 0.0;
    if (gWSLog && mirrored) {
        os_log_debug(gWSLog, "Synthesized built-in physical corner shape=%lu radiusMM=%.3f (scale=%.3f)",
                     shapeType, mirroredRadiusMM, targetScale);
    }
    return mirrored;
}

static void elevateCornerOverlayWindowsOnMainQueue(void) {
    static int cornerStateToken = -1;
    if (cornerStateToken < 0) {
        int tok = 0;
        if (notify_register_check("com.local.notchisland.cornerwindows", &tok) == NOTIFY_STATUS_OK) {
            cornerStateToken = tok;
        }
    }
    if (cornerStateToken < 0) return;

    uint64_t packed = 0;
    if (notify_get_state(cornerStateToken, &packed) != NOTIFY_STATUS_OK) {
        return;
    }

    const uint32_t blWID = (uint32_t)(packed >> 32);
    const uint32_t brWID = (uint32_t)(packed & 0xFFFFFFFFULL);
    atomic_store(&gWSCornerBLWID, blWID);
    atomic_store(&gWSCornerBRWID, brWID);

    if (!atomic_load(&gWSNativeActive) || packed == 0) {
        if (gWS.scheduleUpdateAllDisplays) {
            gWS.scheduleUpdateAllDisplays(NULL, 0, CFSTR("LarpNotchCornerWindows"));
        }
        return;
    }
    if (!gWS.windowByID || !gWS.cursorWorkspaceAddWindow) return;

    const uint32_t wids[2] = { blWID, brWID };
    NSUInteger promoted = 0;
    for (size_t i = 0; i < 2; i++) {
        if (wids[i] == 0) continue;
        void *win = gWS.windowByID(wids[i]);
        if (win) {
            gWS.cursorWorkspaceAddWindow(win);
            promoted++;
        }
    }

    if (gWS.scheduleUpdateAllDisplays) {
        gWS.scheduleUpdateAllDisplays(NULL, 0, CFSTR("LarpNotchCornerWindows"));
    }

    if (gWSLog && promoted > 0) {
        os_log(gWSLog, "Promoted corner overlay windows to WSCursorWorkspace: bl=%u br=%u (promoted=%lu)",
               blWID, brWID, (unsigned long)promoted);
    }
}

static void broadcastSoftCursorROIForState(void *manager,
                                           BOOL active,
                                           CGRect builtinBounds,
                                           double overridePt) {
    if (!manager || !gWS.broadcastSoftCursorROI) return;

    CGRect roi = CGRectNull;
    if (active && !CGRectIsNull(builtinBounds) && !CGRectIsEmpty(builtinBounds)) {
        os_unfair_lock_lock(&gWSStateLock);
        const double resolvedPt = gWSLastResolvedRadiusPt;
        os_unfair_lock_unlock(&gWSStateLock);
        const double effectivePt = (overridePt > 0.5) ? overridePt : resolvedPt;
        roi = NIComputeBottomCornerSoftCursorROI(builtinBounds, effectivePt);
    }

    gWS.broadcastSoftCursorROI(manager, roi);
    if (gWSLog) {
        if (CGRectIsNull(roi)) {
            os_log(gWSLog, "Cleared WindowServer bottom-corner soft-cursor ROI");
        } else {
            os_log(gWSLog, "Set WindowServer bottom-corner soft-cursor ROI=(%.1f, %.1f, %.1f, %.1f)",
                   roi.origin.x, roi.origin.y, roi.size.width, roi.size.height);
        }
    }
}

static void refreshSoftCursorROIOnlyOnMainQueue(void) {
    if (!gWS.caManager || !gWS.activeDisplays || !gWS.broadcastSoftCursorROI) return;
    const BOOL active = atomic_load(&gWSNativeActive);
    os_unfair_lock_lock(&gWSStateLock);
    const double overridePt = gWSOverrideRadiusPt;
    os_unfair_lock_unlock(&gWSStateLock);

    void *manager = gWS.caManager();
    if (!manager) return;

    CGRect builtinBounds = CGRectNull;
    if (active && gWS.fullscreenBounds) {
        const WSDisplayVector *vec = gWS.activeDisplays(manager);
        if (vec && vec->begin && vec->end >= vec->begin) {
            const size_t count = (size_t)(vec->end - vec->begin);
            if (count <= 32) {
                for (size_t i = 0; i < count; i++) {
                    void *disp = vec->begin[i].ptr;
                    if (!disp) continue;
                    if ((gWS.slcaIsBuiltin && gWS.slcaIsBuiltin(disp)) || (!gWS.slcaIsBuiltin && count == 1)) {
                        builtinBounds = gWS.fullscreenBounds(disp);
                        break;
                    }
                }
            }
        }
    }

    broadcastSoftCursorROIForState(manager, active, builtinBounds, overridePt);
}

static void refreshWindowServerDisplayCornersOnMainQueue(BOOL forceRefresh) {
    if (gWSIsRefreshingOnMain) return;

    const BOOL active = atomic_load(&gWSNativeActive);
    os_unfair_lock_lock(&gWSStateLock);
    const double overridePt = gWSOverrideRadiusPt;
    const BOOL changed = !gWSHasAppliedOnce ||
                         active != gWSLastAppliedActive ||
                         fabs(overridePt - gWSLastAppliedRadiusPt) > 1e-4;
    if (!changed && !forceRefresh) {
        os_unfair_lock_unlock(&gWSStateLock);
        return;
    }
    gWSHasAppliedOnce = YES;
    gWSLastAppliedActive = active;
    gWSLastAppliedRadiusPt = overridePt;
    os_unfair_lock_unlock(&gWSStateLock);

    if (!gWS.caManager || !gWS.activeDisplays || !gWS.evaluateDisplayParts ||
        !gWS.updateCursorATLM || !gWS.invalidateStateSeed) {
        if (gWSLog) {
            os_log_error(gWSLog, "Cannot live-refresh WindowServer displays: missing SkyLight symbols");
        }
        return;
    }

    gWSIsRefreshingOnMain = YES;
    void *manager = gWS.caManager();
    NSUInteger evaluated = 0;
    CGRect builtinBounds = CGRectNull;

    if (manager) {
        const WSDisplayVector *vec = gWS.activeDisplays(manager);
        if (vec && vec->begin && vec->end >= vec->begin) {
            const size_t count = (size_t)(vec->end - vec->begin);
            if (count <= 32) {
                for (size_t i = 0; i < count; i++) {
                    void *disp = vec->begin[i].ptr;
                    if (!disp) continue;
                    CGRect bounds = CGRectNull;
                    if (gWS.fullscreenBounds) {
                        bounds = gWS.fullscreenBounds(disp);
                        if (isfinite(bounds.size.width) && bounds.size.width > 100.0) {
                            gWSCurrentEvalLogicalWidth = bounds.size.width;
                        }
                    }
                    gWSCurrentEvalHitBuiltin = NO;
                    gWS.evaluateDisplayParts(disp);
                    if ((gWSCurrentEvalHitBuiltin || (gWS.slcaIsBuiltin && gWS.slcaIsBuiltin(disp))) &&
                        !CGRectIsNull(bounds) && !CGRectIsEmpty(bounds)) {
                        builtinBounds = bounds;
                    }
                    evaluated++;
                }
            }
        }
        gWS.updateCursorATLM();
        gWS.invalidateStateSeed(manager, true);
        broadcastSoftCursorROIForState(manager, active, builtinBounds, overridePt);
        elevateCornerOverlayWindowsOnMainQueue();
    }

    gWSIsRefreshingOnMain = NO;
    if (gWSLog) {
        os_log(gWSLog, "Applied WindowServer native bottom corners: active=%d overrideRadius=%.2f pt displays=%lu",
               active, overridePt, (unsigned long)evaluated);
    }
}

static void publishWindowServerLoadedPID(void) {
    static const char *const kNotifyNames[] = {
        "com.local.notchisland.windowserver.pid",
        "com.local.larpnotch.windowserver.pid",
    };
    const uint64_t pid = (uint64_t)getpid();
    for (size_t i = 0; i < sizeof(kNotifyNames) / sizeof(kNotifyNames[0]); i++) {
        int token = 0;
        if (notify_register_check(kNotifyNames[i], &token) == NOTIFY_STATUS_OK) {
            notify_set_state(token, pid);
            notify_post(kNotifyNames[i]);
        }
    }
}

void NIUpdateWindowServerConfig(NIConfig config, os_log_t log) {
    if (log) gWSLog = log;
    const BOOL nextActive = config.enabled && config.bottomCornersEnabled && config.bottomCornersNative;
    const double nextRadius = (isfinite(config.bottomCornerRadius) && config.bottomCornerRadius > 0.0)
        ? (double)config.bottomCornerRadius
        : 0.0;

    const BOOL prevActive = atomic_exchange(&gWSNativeActive, nextActive);
    os_unfair_lock_lock(&gWSStateLock);
    const double prevRadius = gWSOverrideRadiusPt;
    gWSOverrideRadiusPt = nextRadius;
    os_unfair_lock_unlock(&gWSStateLock);

    if (gWSLog && (prevActive != nextActive || fabs(prevRadius - nextRadius) > 1e-4)) {
        os_log(gWSLog, "WindowServer bottom corner state transition: active %d -> %d, overrideRadius %.2f -> %.2f pt",
               prevActive, nextActive, prevRadius, nextRadius);
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        refreshWindowServerDisplayCornersOnMainQueue(NO);
    });
}

BOOL NIInstallWindowServerHooks(NIConfig config, os_log_t log) {
    gWSLog = log ?: os_log_create("com.local.notchisland", "WindowServer");
    if (atomic_exchange(&gWSHooksInstalled, true)) {
        NIUpdateWindowServerConfig(config, gWSLog);
        return YES;
    }

    if (!resolveSkyLightSymbols(&gWS)) {
        os_log_error(gWSLog, "Failed to resolve SkyLight CoreUI soft-link slot in WindowServer");
        atomic_store(&gWSHooksInstalled, false);
        return NO;
    }

    // Always prefer resolving CoreUI's real symbol directly so reloading a newer dylib into an
    // already-hooked WindowServer cleanly replaces the previous hook instead of chaining into it.
    CUICreateDisplayShapeAndComputeCornerRadiusFn orig = NULL;
    void *coreUI = dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI", RTLD_LAZY);
    if (coreUI) {
        orig = (CUICreateDisplayShapeAndComputeCornerRadiusFn)dlsym(
            coreUI, "CUICreateDisplayShapeAndComputeCornerRadius");
    }
    if (!orig) {
        orig = (CUICreateDisplayShapeAndComputeCornerRadiusFn)(*gWS.cuiHookSlot);
    }
    if (!orig) {
        os_log_error(gWSLog, "Failed to resolve CUICreateDisplayShapeAndComputeCornerRadius in CoreUI");
        atomic_store(&gWSHooksInstalled, false);
        return NO;
    }

    gOrigCUICreateDisplayShape = orig;

    const BOOL initialActive = config.enabled && config.bottomCornersEnabled && config.bottomCornersNative;
    const double initialRadius = (isfinite(config.bottomCornerRadius) && config.bottomCornerRadius > 0.0)
        ? (double)config.bottomCornerRadius
        : 0.0;
    atomic_store(&gWSNativeActive, initialActive);
    os_unfair_lock_lock(&gWSStateLock);
    gWSOverrideRadiusPt = initialRadius;
    os_unfair_lock_unlock(&gWSStateLock);

    // Swap SkyLight's writable soft-link pointer (no code patching, zero-diversity PAC-native).
    *gWS.cuiHookSlot = (void *)hookCUICreateDisplayShapeAndComputeCornerRadius;

    // Hook SkyLight's writable QuartzCore gain-map soft-link pointers used exclusively by
    // WSWindowSessionComputeSoftCursorROI so UpdateDisplays preserves our bottom-corner
    // soft-cursor ROI across frames instead of resetting it to CGRectNull every frame.
    BOOL softCursorROIHooked = NO;
    if (gWS.gainMapLayerCountSlot && gWS.copyGainMapInfoSlot) {
        void *quartzCore = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY);
        CARenderUpdateGetGainMapLayerCountFn origCount = NULL;
        CARenderUpdateCopyGainMapInfoFromUpdateFn origCopy = NULL;
        if (quartzCore) {
            origCount = (CARenderUpdateGetGainMapLayerCountFn)dlsym(
                quartzCore, "CARenderUpdateGetGainMapLayerCount");
            origCopy = (CARenderUpdateCopyGainMapInfoFromUpdateFn)dlsym(
                quartzCore, "CARenderUpdateCopyGainMapInfoFromUpdate");
        }
        if (!origCount) {
            origCount = (CARenderUpdateGetGainMapLayerCountFn)(*gWS.gainMapLayerCountSlot);
        }
        if (!origCopy) {
            origCopy = (CARenderUpdateCopyGainMapInfoFromUpdateFn)(*gWS.copyGainMapInfoSlot);
        }
        if (origCount && origCopy) {
            gOrigGetGainMapLayerCount = origCount;
            gOrigCopyGainMapInfo = origCopy;
            *gWS.gainMapLayerCountSlot = (void *)hookCARenderUpdateGetGainMapLayerCount;
            *gWS.copyGainMapInfoSlot = (void *)hookCARenderUpdateCopyGainMapInfoFromUpdate;
            softCursorROIHooked = YES;
        }
    }

    publishWindowServerLoadedPID();

    static int reloadTokenNotchIsland = 0;
    static int reloadTokenLarpNotch = 0;
    void (^reloadHandler)(int) = ^(int token) {
        (void)token;
        NIConfig updated = NIReloadConfig(gWSLog);
        NIUpdateWindowServerConfig(updated, gWSLog);
    };
    notify_register_dispatch("com.local.notchisland.reload",
                             &reloadTokenNotchIsland,
                             dispatch_get_main_queue(),
                             reloadHandler);
    notify_register_dispatch("com.local.larpnotch.reload",
                             &reloadTokenLarpNotch,
                             dispatch_get_main_queue(),
                             reloadHandler);

    static int cornerWindowsToken = 0;
    notify_register_dispatch("com.local.notchisland.cornerwindows",
                             &cornerWindowsToken,
                             dispatch_get_main_queue(),
                             ^(int token) {
        (void)token;
        elevateCornerOverlayWindowsOnMainQueue();
    });

    os_log(gWSLog, "Installed WindowServer bottom corner hook (pid=%d, initialActive=%d, overrideRadius=%.2f pt, refreshReady=%d, softCursorROIHooked=%d)",
           getpid(),
           initialActive,
           initialRadius,
           (gWS.caManager && gWS.activeDisplays && gWS.evaluateDisplayParts &&
            gWS.updateCursorATLM && gWS.invalidateStateSeed) ? 1 : 0,
           softCursorROIHooked ? 1 : 0);

    if (initialActive) {
        dispatch_async(dispatch_get_main_queue(), ^{
            refreshWindowServerDisplayCornersOnMainQueue(YES);
        });
    } else {
        os_unfair_lock_lock(&gWSStateLock);
        gWSHasAppliedOnce = YES;
        gWSLastAppliedActive = NO;
        gWSLastAppliedRadiusPt = initialRadius;
        os_unfair_lock_unlock(&gWSStateLock);
    }

    return YES;
}
