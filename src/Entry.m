#import "LarpNotch.h"
#import <libproc.h>
#import <notify.h>
#import <string.h>
#import <unistd.h>

static os_log_t menuBarAgentLog;
static os_log_t mediaRemoteLog;
static os_log_t siriAILog;

static NIConfig loadConfig(os_log_t log) {
    if (getenv("LARPNOTCH_CONFIG"))
        return NILaunchConfig(log);
    return NIReloadConfig(log);
}

static void handleMenuBarReloadNotification(CFNotificationCenterRef center,
                                            void *observer,
                                            CFNotificationName name,
                                            const void *object,
                                            CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        os_log_t log = menuBarAgentLog;
        if (!log) return;
        NIConfig updated = NIReloadConfig(log);
        NIUpdateScreenConfig(updated, log);
        NIUpdateExpandedWidthConfig(updated, log);
        NIUpdateCornerConfig(updated, log);
        NIUpdateScreenCornerOverlayConfig(updated, log);
    });
}

static void handleMediaRemoteReloadNotification(CFNotificationCenterRef center,
                                                void *observer,
                                                CFNotificationName name,
                                                const void *object,
                                                CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        os_log_t log = mediaRemoteLog;
        if (!log) return;
        NIConfig updated = NIReloadConfig(log);
        NISetNowPlayingWidth(updated.enabled ? updated.nowPlayingWidth : 286.0);
    });
}

static void handleSiriAIReloadNotification(CFNotificationCenterRef center,
                                           void *observer,
                                           CFNotificationName name,
                                           const void *object,
                                           CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        os_log_t log = siriAILog;
        if (!log) return;
        NIConfig updated = NIReloadConfig(log);
        NIUpdateSpotlightConfig(updated, log);
    });
}

static void publishLoadedPID(const char *notifyName) {
    int token = 0;
    if (notify_register_check(notifyName, &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, (uint64_t)getpid());
        notify_post(notifyName);
    }
}

__attribute__((constructor))
static void NIStart(void) {
    char executable[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), executable, sizeof executable) <= 0)
        return;

    const char *baseName = strrchr(executable, '/');
    baseName = baseName ? baseName + 1 : executable;

    const BOOL isWindowServer =
        strcmp(executable, "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/Resources/WindowServer") == 0 ||
        strcmp(baseName, "WindowServer") == 0;
    if (isWindowServer) {
        // Strictly isolated WindowServer path: zero AppKit UI calls.
        @autoreleasepool {
            os_log_t log = os_log_create("com.local.notchisland", "WindowServer");
            os_log(log, "LarpNotch loaded in WindowServer, pid=%d", getpid());
            NIConfig config = loadConfig(log);
            NIInstallWindowServerHooks(config, log);
        }
        return;
    }

    const BOOL isMenuBarAgent =
        strcmp(executable, "/System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent") == 0;
    const BOOL isMediaRemoteUI =
        strcmp(executable, "/System/Library/CoreServices/MediaRemoteUIService.app/Contents/MacOS/MediaRemoteUIService") == 0;
    const BOOL isSiriAI =
        strcmp(executable, "/System/Applications/Siri AI.app/Contents/MacOS/Siri AI") == 0;
    if (!isMenuBarAgent && !isMediaRemoteUI && !isSiriAI)
        return;

    @autoreleasepool {
        if (isMenuBarAgent) {
            os_log_t log = os_log_create("com.local.larpnotch", "MenuBarAgent");
            menuBarAgentLog = log;
            os_log(log, "LarpNotch loaded in MenuBarAgent, pid=%d", getpid());
            publishLoadedPID("com.local.larpnotch.menubaragent.pid");
            NIConfig config = loadConfig(log);
            if (NIInstallScreenHooks([NSScreen class], config, log)) {
                NIEnableExpandedWidth(config, log);
                NIInstallCornerHooks(config, log);
            }
            NIInstallScreenCornerOverlay(config, log);
            CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
            CFNotificationCenterAddObserver(darwin,
                                            NULL,
                                            handleMenuBarReloadNotification,
                                            CFSTR("com.local.larpnotch.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin,
                                            NULL,
                                            handleMenuBarReloadNotification,
                                            CFSTR("com.local.notchisland.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            os_log(log, "Registered Darwin reload observers in MenuBarAgent");
        } else if (isSiriAI) {
            os_log_t log = os_log_create("com.local.larpnotch", "SiriAI");
            siriAILog = log;
            os_log(log, "LarpNotch loaded in Siri AI, pid=%d", getpid());
            publishLoadedPID("com.local.larpnotch.siriai.pid");
            NIConfig config = loadConfig(log);
            NIInstallSpotlightHooks(config, log);
            CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
            CFNotificationCenterAddObserver(darwin,
                                            NULL,
                                            handleSiriAIReloadNotification,
                                            CFSTR("com.local.larpnotch.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin,
                                            NULL,
                                            handleSiriAIReloadNotification,
                                            CFSTR("com.local.notchisland.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            os_log(log, "Registered Darwin reload observers in Siri AI");
        } else {
            os_log_t log = os_log_create("com.local.larpnotch", "MediaRemoteUIService");
            mediaRemoteLog = log;
            os_log(log, "LarpNotch loaded in MediaRemoteUIService, pid=%d", getpid());
            NIConfig config = loadConfig(log);
            if (config.enabled)
                NIInstallNowPlayingHooks(config, log);
            CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
            CFNotificationCenterAddObserver(darwin,
                                            NULL,
                                            handleMediaRemoteReloadNotification,
                                            CFSTR("com.local.larpnotch.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(darwin,
                                            NULL,
                                            handleMediaRemoteReloadNotification,
                                            CFSTR("com.local.notchisland.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
        }
    }
}
