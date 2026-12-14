#import "LarpNotch.h"
#import <libproc.h>
#import <notify.h>
#import <unistd.h>

static os_log_t menuBarAgentLog;
static os_log_t mediaRemoteLog;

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

static void publishLoadedMenuBarAgentPID(void) {
    int token = 0;
    if (notify_register_check("com.local.larpnotch.menubaragent.pid", &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, (uint64_t)getpid());
        notify_post("com.local.larpnotch.menubaragent.pid");
    }
}

__attribute__((constructor))
static void NIStart(void) {
    char executable[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), executable, sizeof executable) <= 0)
        return;

    const BOOL isMenuBarAgent =
        strcmp(executable, "/System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent") == 0;
    const BOOL isMediaRemoteUI =
        strcmp(executable, "/System/Library/CoreServices/MediaRemoteUIService.app/Contents/MacOS/MediaRemoteUIService") == 0;
    if (!isMenuBarAgent && !isMediaRemoteUI)
        return;

    @autoreleasepool {
        if (isMenuBarAgent) {
            os_log_t log = os_log_create("com.local.larpnotch", "MenuBarAgent");
            menuBarAgentLog = log;
            os_log(log, "LarpNotch loaded in MenuBarAgent, pid=%d", getpid());
            publishLoadedMenuBarAgentPID();
            NIConfig config = loadConfig(log);
            if (NIInstallScreenHooks([NSScreen class], config, log)) {
                NIEnableExpandedWidth(config, log);
                NIInstallCornerHooks(config, log);
            }
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            NULL,
                                            handleMenuBarReloadNotification,
                                            CFSTR("com.local.larpnotch.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            os_log(log, "Registered Darwin reload observer for com.local.larpnotch.reload");
        } else {
            os_log_t log = os_log_create("com.local.larpnotch", "MediaRemoteUIService");
            mediaRemoteLog = log;
            os_log(log, "LarpNotch loaded in MediaRemoteUIService, pid=%d", getpid());
            NIConfig config = loadConfig(log);
            if (config.enabled)
                NIInstallNowPlayingHooks(config, log);
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            NULL,
                                            handleMediaRemoteReloadNotification,
                                            CFSTR("com.local.larpnotch.reload"),
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
        }
    }
}
