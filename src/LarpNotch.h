#import <AppKit/AppKit.h>
#import <os/log.h>

typedef struct {
    BOOL enabled;
    BOOL forceHUDFrame;
    BOOL squareTopCorners;
    CGFloat earRadius;
    CGFloat paddingX;
    CGFloat paddingY;
    CGFloat expandedWidth;
    CGFloat nowPlayingWidth;
} NIConfig;

#define NI_DEFAULT_CONFIG ((NIConfig){.enabled = YES, .squareTopCorners = YES, .earRadius = 8.0, .expandedWidth = 440.0, .nowPlayingWidth = 366.0})

void NIEnableExpandedWidth(NIConfig config, os_log_t log);
void NIUpdateExpandedWidthConfig(NIConfig config, os_log_t log);
NSString *NIDefaultConfigPath(void);
NIConfig NILaunchConfig(os_log_t log);
NIConfig NILoadConfig(NSString *path, os_log_t log);
NIConfig NIReloadConfig(os_log_t log);
BOOL NIInstallScreenHooks(Class cls, NIConfig config, os_log_t log);
void NIUpdateScreenConfig(NIConfig config, os_log_t log);
BOOL NIInstallCornerHooks(NIConfig config, os_log_t log);
void NIUpdateCornerConfig(NIConfig config, os_log_t log);
BOOL NIInstallNowPlayingHooks(NIConfig config, os_log_t log);
BOOL NISetNowPlayingWidth(double width);
