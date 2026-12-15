#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <os/log.h>
#if !defined(NI_NO_APPKIT)
#import <AppKit/AppKit.h>
#endif

typedef struct {
    BOOL enabled;
    BOOL forceHUDFrame;
    BOOL squareTopCorners;
    BOOL floatingBubbles;
    BOOL matchCornerRadius;
    BOOL bottomCornersEnabled;
    BOOL bottomCornersNative;
    CGFloat bottomCornerRadius;
    CGFloat earRadius;
    CGFloat paddingX;
    CGFloat paddingY;
    CGFloat expandedWidth;
    CGFloat nowPlayingWidth;
} NIConfig;

static const NIConfig NI_DEFAULT_CONFIG = {
    .enabled = YES,
    .forceHUDFrame = NO,
    .squareTopCorners = YES,
    .floatingBubbles = NO,
    .matchCornerRadius = YES,
    .bottomCornersEnabled = NO,
    .bottomCornersNative = NO,
    .bottomCornerRadius = 0.0,
    .earRadius = 8.0,
    .paddingX = 0.0,
    .paddingY = 0.0,
    .expandedWidth = 440.0,
    .nowPlayingWidth = 366.0,
};

NSString *NIDefaultConfigPath(void);
NIConfig NILoadConfig(NSString *path, os_log_t log);
NIConfig NILaunchConfig(os_log_t log);
NIConfig NIReloadConfig(os_log_t log);
#if !defined(NI_NO_APPKIT)
BOOL NIInstallScreenHooks(Class cls, NIConfig config, os_log_t log);
void NIUpdateScreenConfig(NIConfig config, os_log_t log);
BOOL NIInstallCornerHooks(NIConfig config, os_log_t log);
void NIUpdateCornerConfig(NIConfig config, os_log_t log);
BOOL NIInstallNowPlayingHooks(NIConfig config, os_log_t log);
BOOL NISetNowPlayingWidth(double width);
BOOL NIInstallSpotlightHooks(NIConfig config, os_log_t log);
void NIUpdateSpotlightConfig(NIConfig config, os_log_t log);
void NIInstallScreenCornerOverlay(NIConfig config, os_log_t log);
void NIUpdateScreenCornerOverlayConfig(NIConfig config, os_log_t log);
CGPathRef NICreateBottomCornerMaskPath(CGPathRef bezelPath, CGSize screenSize, BOOL isRight, CGSize *outBoxSize);
CGPathRef NICreateBottomCornerMaskPathWithRadius(CGPathRef bezelPath,
                                                 CGSize screenSize,
                                                 BOOL isRight,
                                                 CGFloat overrideRadius,
                                                 CGFloat referenceTopRadius,
                                                 CGSize *outBoxSize);
CGPathRef NICreateFallbackBottomCornerMaskPath(CGFloat radius, BOOL isRight, CGSize *outBoxSize);
void NIEnableExpandedWidth(NIConfig config, os_log_t log);
void NIUpdateExpandedWidthConfig(NIConfig config, os_log_t log);
#endif
BOOL NIInstallWindowServerHooks(NIConfig config, os_log_t log);
void NIUpdateWindowServerConfig(NIConfig config, os_log_t log);
CGPathRef NICreateMirroredBottomCornerPhysicalPath(CGPathRef topCornerPath,
                                                   CGRect physicalOutlineBounds,
                                                   BOOL isRight,
                                                   double topRadiusMM,
                                                   double targetScale,
                                                   double *outRadiusMM);
CGRect NIComputeBottomCornerSoftCursorROI(CGRect builtinDisplayBounds, double cornerRadiusPt);
CGRect NIComputeCornerWindowSoftCursorLocalRect(double cornerRadiusPt);
BOOL NIResolveWindowServerSymbolsForTesting(BOOL *outHasHookSlot, BOOL *outHasRefreshSymbols);
