#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
#import <errno.h>
#import <fcntl.h>
#import <libproc.h>
#import <notify.h>
#import <os/log.h>
#import <pwd.h>
#import <signal.h>
#import <spawn.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import <time.h>
#import <unistd.h>

extern char **environ;

static const char *kMenuBarAgentPath =
    "/System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent";
static const char *kSiriAIPath =
    "/System/Applications/Siri AI.app/Contents/MacOS/Siri AI";
static NSString *const kSupportDir = @"/Library/Application Support/LarpNotch";
static NSString *const kInstalledDylibPath = @"/Library/Application Support/LarpNotch/LarpNotch.dylib";
static NSString *const kInstalledConfigPath = @"/Library/Application Support/LarpNotch/config.json";
static NSString *const kSandboxMirrorPath = @"/tmp/larpnotch.json";

static const char *kNotifyReload = "com.local.larpnotch.reload";
static const char *kNotifyRestart = "com.local.larpnotch.restart";
static const char *kNotifyMenuBarPID = "com.local.larpnotch.menubaragent.pid";
static const char *kNotifySiriPID = "com.local.larpnotch.siriai.pid";
static const char *kNotifyDaemonPID = "com.local.larpnotch.daemon.pid";

static os_log_t daemonLog;
static dispatch_queue_t workQueue;
static int menuBarPIDToken = NOTIFY_TOKEN_INVALID;
static int siriPIDToken = NOTIFY_TOKEN_INVALID;
static int daemonPIDToken = NOTIFY_TOKEN_INVALID;

// State tracking (accessed only on workQueue)
static BOOL hasLastEnabled = NO;
static BOOL lastEnabled = YES;
static uint64_t lastActionNs = 0;
static uint64_t siriLastActionNs = 0;

// Crash-loop guard: at most 4 auto-injections within 30 seconds, else pause 60 seconds.
static uint64_t injectTimestampsNs[4] = {0, 0, 0, 0};
static size_t injectStampCount = 0;
static uint64_t backoffUntilNs = 0;

static uint64_t siriInjectTimestampsNs[4] = {0, 0, 0, 0};
static size_t siriInjectStampCount = 0;
static uint64_t siriBackoffUntilNs = 0;

static uint64_t monotonicNowNs(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

static BOOL isBooleanNumber(id value) {
    return [value isKindOfClass:NSNumber.class] &&
           CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

static BOOL findProcessByPath(const char *targetPath, pid_t *outPID, uid_t *outUID, gid_t *outGID) {
    int needed = proc_listallpids(NULL, 0);
    if (needed <= 0) return NO;

    size_t capacity = (size_t)needed + 64;
    pid_t *pids = calloc(capacity, sizeof(pid_t));
    if (!pids) return NO;

    int count = proc_listallpids(pids, (int)(capacity * sizeof(pid_t)));
    BOOL found = NO;
    char pathBuf[PROC_PIDPATHINFO_MAXSIZE];

    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        if (proc_pidpath(pid, pathBuf, sizeof(pathBuf)) <= 0) continue;
        if (strcmp(pathBuf, targetPath) != 0) continue;

        struct proc_bsdinfo bsdInfo;
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, sizeof(bsdInfo)) == (int)sizeof(bsdInfo)) {
            if (outPID) *outPID = pid;
            if (outUID) *outUID = bsdInfo.pbi_uid;
            if (outGID) *outGID = bsdInfo.pbi_gid;
            found = YES;
            break;
        }
    }

    free(pids);
    return found;
}

static BOOL findMenuBarAgent(pid_t *outPID, uid_t *outUID, gid_t *outGID) {
    return findProcessByPath(kMenuBarAgentPath, outPID, outUID, outGID);
}

static BOOL findSiriAI(pid_t *outPID, uid_t *outUID) {
    return findProcessByPath(kSiriAIPath, outPID, outUID, NULL);
}

static NSString *userConfigPathForUID(uid_t uid) {
    struct passwd pw;
    struct passwd *result = NULL;
    char buf[16384];
    if (getpwuid_r(uid, &pw, buf, sizeof(buf), &result) == 0 && result && result->pw_dir) {
        NSString *home = [NSString stringWithUTF8String:result->pw_dir];
        return [home stringByAppendingPathComponent:@".config/larpnotch.json"];
    }
    return nil;
}

static void writeFileAtomicallyIfChanged(NSString *path, NSData *data, mode_t mode,
                                         BOOL setOwner, uid_t uid, gid_t gid) {
    NSData *existing = [NSData dataWithContentsOfFile:path];
    if (existing && [existing isEqualToData:data]) {
        // Still ensure permissions/ownership are correct if file already exists.
        struct stat st;
        if (stat(path.fileSystemRepresentation, &st) == 0) {
            if ((st.st_mode & 0777) != mode)
                chmod(path.fileSystemRepresentation, mode);
            if (setOwner && (st.st_uid != uid || st.st_gid != gid))
                chown(path.fileSystemRepresentation, uid, gid);
        }
        return;
    }

    NSString *tmpPath = [path stringByAppendingFormat:@".tmp.%d", getpid()];
    const char *tmpCStr = tmpPath.fileSystemRepresentation;
    const char *dstCStr = path.fileSystemRepresentation;

    int fd = open(tmpCStr, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, mode);
    if (fd < 0) {
        os_log_error(daemonLog, "Failed to open temp config %{public}@: errno=%d", tmpPath, errno);
        return;
    }

    const uint8_t *bytes = data.bytes;
    size_t remaining = data.length;
    BOOL ok = YES;
    while (remaining > 0) {
        ssize_t n = write(fd, bytes, remaining);
        if (n < 0) {
            if (errno == EINTR) continue;
            ok = NO;
            break;
        }
        bytes += n;
        remaining -= (size_t)n;
    }
    fchmod(fd, mode);
    if (setOwner) {
        (void)fchown(fd, uid, gid);
    }
    close(fd);

    if (!ok || rename(tmpCStr, dstCStr) != 0) {
        os_log_error(daemonLog, "Failed to atomically sync config to %{public}@: errno=%d", path, errno);
        unlink(tmpCStr);
    }
}

// Reads user config (falling back to installed persistent copy), keeps /tmp/larpnotch.json
// and /Library/Application Support/LarpNotch/config.json synchronized, and returns `enabled`.
static BOOL readAndSyncConfig(uid_t uid, gid_t gid) {
    NSString *userPath = userConfigPathForUID(uid);
    NSData *data = nil;
    BOOL fromUserConfig = NO;

    if (userPath) {
        data = [NSData dataWithContentsOfFile:userPath];
        if (data) fromUserConfig = YES;
    }
    if (!data) {
        data = [NSData dataWithContentsOfFile:kInstalledConfigPath];
    }
    if (!data) {
        data = [NSData dataWithContentsOfFile:kSandboxMirrorPath];
    }

    if (data) {
        // Keep /tmp/larpnotch.json owned by the GUI user so LarpNotchSettings.app
        // can atomically replace it inside sticky /tmp without EPERM.
        writeFileAtomicallyIfChanged(kSandboxMirrorPath, data, 0644, YES, uid, gid);
        if (fromUserConfig) {
            [[NSFileManager defaultManager] createDirectoryAtPath:kSupportDir
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:nil];
            writeFileAtomicallyIfChanged(kInstalledConfigPath, data, 0644, NO, 0, 0);
        }

        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([json isKindOfClass:NSDictionary.class] && json[@"enabled"] && isBooleanNumber(json[@"enabled"])) {
            return [json[@"enabled"] boolValue];
        }
    }

    return YES;
}

static BOOL isPIDInjected(int token, pid_t pid) {
    if (pid <= 0 || token == NOTIFY_TOKEN_INVALID) return NO;
    uint64_t statePID = 0;
    if (notify_get_state(token, &statePID) != NOTIFY_STATUS_OK) return NO;
    return statePID == (uint64_t)pid;
}

static void clearPIDState(int token, const char *name) {
    if (token != NOTIFY_TOKEN_INVALID) {
        notify_set_state(token, 0);
        notify_post(name);
    }
}

static int runLaunchctl(NSArray<NSString *> *args, NSString **outOutput) {
    int pipefd[2] = {-1, -1};
    BOOL hasPipe = (pipe(pipefd) == 0);

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    if (hasPipe) {
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
        posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
        posix_spawn_file_actions_addclose(&actions, pipefd[0]);
        posix_spawn_file_actions_addclose(&actions, pipefd[1]);
    } else {
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    }

    NSUInteger count = args.count;
    char **argv = calloc(count + 2, sizeof(char *));
    argv[0] = (char *)"/bin/launchctl";
    for (NSUInteger i = 0; i < count; i++) {
        argv[i + 1] = (char *)args[i].UTF8String;
    }
    argv[count + 1] = NULL;

    pid_t child = 0;
    int rc = posix_spawn(&child, "/bin/launchctl", &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    free(argv);

    if (hasPipe) close(pipefd[1]);

    if (rc != 0) {
        if (hasPipe) close(pipefd[0]);
        return -rc;
    }

    NSMutableData *buf = hasPipe ? [NSMutableData data] : nil;
    if (hasPipe) {
        uint8_t chunk[512];
        ssize_t n;
        while ((n = read(pipefd[0], chunk, sizeof(chunk))) > 0) {
            [buf appendBytes:chunk length:(NSUInteger)n];
        }
        close(pipefd[0]);
    }

    int status = 0;
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}

    if (outOutput && buf.length > 0) {
        NSString *text = [[NSString alloc] initWithData:buf encoding:NSUTF8StringEncoding];
        *outOutput = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }

    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return -1;
}

static BOOL recordInjectionAndCheckBackoff(uint64_t nowNs, uint64_t stamps[4], size_t *count,
                                           uint64_t *untilNs, const char *label) {
    const uint64_t kWindowNs = 30ULL * NSEC_PER_SEC;
    const uint64_t kBackoffNs = 60ULL * NSEC_PER_SEC;

    if (*count == 4 && (nowNs - stamps[0]) < kWindowNs) {
        *untilNs = nowNs + kBackoffNs;
        os_log_error(daemonLog,
                     "Crash-loop detected on %{public}s (4 injections in <30s); pausing auto-injection for 60s",
                     label);
        return NO;
    }

    if (*count < 4) {
        stamps[(*count)++] = nowNs;
    } else {
        memmove(&stamps[0], &stamps[1], 3 * sizeof(uint64_t));
        stamps[3] = nowNs;
    }
    return YES;
}

static void resetBackoff(void) {
    injectStampCount = 0;
    backoffUntilNs = 0;
    siriInjectStampCount = 0;
    siriBackoffUntilNs = 0;
}

static void injectService(uid_t uid, NSString *serviceLabel) {
    if (access(kInstalledDylibPath.fileSystemRepresentation, R_OK) != 0) {
        os_log_error(daemonLog, "Installed dylib missing at %{public}@; cannot inject", kInstalledDylibPath);
        return;
    }

    NSString *target = [NSString stringWithFormat:@"gui/%u/%@", uid, serviceLabel];
    NSString *envArg = [NSString stringWithFormat:@"DYLD_INSERT_LIBRARIES=%@", kInstalledDylibPath];

    NSString *out = nil;
    int rc = runLaunchctl(@[@"debug", target, @"--environment", envArg], &out);
    if (rc != 0) {
        os_log_error(daemonLog, "launchctl debug %{public}@ failed (rc=%d): %{public}@", target, rc, out ?: @"");
        return;
    }

    out = nil;
    rc = runLaunchctl(@[@"kickstart", @"-kp", target], &out);
    if (rc != 0) {
        os_log_error(daemonLog, "launchctl kickstart (inject) %{public}@ failed (rc=%d): %{public}@", target, rc, out ?: @"");
        return;
    }
    os_log(daemonLog, "Injected LarpNotch into %{public}@ (%{public}@)", target, out ?: @"ok");
}

static void restartStockService(uid_t uid, NSString *serviceLabel, int token, const char *notifyName) {
    NSString *target = [NSString stringWithFormat:@"gui/%u/%@", uid, serviceLabel];
    clearPIDState(token, notifyName);

    NSString *out = nil;
    int rc = runLaunchctl(@[@"kickstart", @"-kp", target], &out);
    if (rc != 0) {
        os_log_error(daemonLog, "launchctl kickstart (stock) %{public}@ failed (rc=%d): %{public}@", target, rc, out ?: @"");
        return;
    }
    os_log(daemonLog, "Restarted stock %{public}@ (%{public}@)", target, out ?: @"ok");
}

static void reconcileSiriAI(uid_t guiUID, BOOL enabled, BOOL enabledChanged, BOOL forceRestart, BOOL fromUserTrigger) {
    pid_t siriPID = 0;
    uid_t siriUID = 0;
    if (!findSiriAI(&siriPID, &siriUID) || siriUID != guiUID) {
        return;
    }

    BOOL injected = isPIDInjected(siriPIDToken, siriPID);
    uint64_t nowNs = monotonicNowNs();

    if (!forceRestart && !enabledChanged && siriLastActionNs != 0 &&
        (nowNs - siriLastActionNs) < (4ULL * NSEC_PER_SEC)) {
        return;
    }

    if (forceRestart) {
        if (enabled) {
            injectService(guiUID, @"com.apple.campo");
        } else {
            restartStockService(guiUID, @"com.apple.campo", siriPIDToken, kNotifySiriPID);
        }
        siriLastActionNs = monotonicNowNs();
        return;
    }

    if (enabled && !injected) {
        if (!fromUserTrigger && nowNs < siriBackoffUntilNs) {
            return;
        }
        if (!fromUserTrigger && !recordInjectionAndCheckBackoff(nowNs, siriInjectTimestampsNs,
                                                                &siriInjectStampCount, &siriBackoffUntilNs,
                                                                "com.apple.campo")) {
            return;
        }
        injectService(guiUID, @"com.apple.campo");
        siriLastActionNs = monotonicNowNs();
    } else if (!enabled && injected) {
        restartStockService(guiUID, @"com.apple.campo", siriPIDToken, kNotifySiriPID);
        siriLastActionNs = monotonicNowNs();
    }
}

static void reconcile(BOOL forceRestart, BOOL fromUserTrigger) {
    @autoreleasepool {
        pid_t pid = 0;
        uid_t uid = 0;
        gid_t gid = 0;
        if (!findMenuBarAgent(&pid, &uid, &gid)) {
            return;
        }

        BOOL enabled = readAndSyncConfig(uid, gid);
        BOOL enabledChanged = (!hasLastEnabled || lastEnabled != enabled);
        hasLastEnabled = YES;
        lastEnabled = enabled;

        if (fromUserTrigger || enabledChanged) {
            resetBackoff();
        }

        BOOL injected = isPIDInjected(menuBarPIDToken, pid);
        uint64_t nowNs = monotonicNowNs();

        BOOL skipMenuBar = (!forceRestart && !enabledChanged && lastActionNs != 0 &&
                            (nowNs - lastActionNs) < (4ULL * NSEC_PER_SEC));
        if (!skipMenuBar) {
            if (forceRestart) {
                if (enabled) {
                    injectService(uid, @"com.apple.MenuBarAgent");
                } else {
                    restartStockService(uid, @"com.apple.MenuBarAgent", menuBarPIDToken, kNotifyMenuBarPID);
                }
                lastActionNs = monotonicNowNs();
            } else if (enabled && !injected) {
                if (fromUserTrigger || (nowNs >= backoffUntilNs &&
                                        recordInjectionAndCheckBackoff(nowNs, injectTimestampsNs,
                                                                       &injectStampCount, &backoffUntilNs,
                                                                       "com.apple.MenuBarAgent"))) {
                    injectService(uid, @"com.apple.MenuBarAgent");
                    lastActionNs = monotonicNowNs();
                }
            } else if (!enabled && injected) {
                restartStockService(uid, @"com.apple.MenuBarAgent", menuBarPIDToken, kNotifyMenuBarPID);
                lastActionNs = monotonicNowNs();
            }
        }

        reconcileSiriAI(uid, enabled, enabledChanged, forceRestart, fromUserTrigger);
    }
}

static void publishDaemonPID(uint64_t value) {
    if (daemonPIDToken == NOTIFY_TOKEN_INVALID) {
        if (notify_register_check(kNotifyDaemonPID, &daemonPIDToken) != NOTIFY_STATUS_OK) {
            daemonPIDToken = NOTIFY_TOKEN_INVALID;
            return;
        }
    }
    notify_set_state(daemonPIDToken, value);
    notify_post(kNotifyDaemonPID);
}

int main(void) {
    @autoreleasepool {
        daemonLog = os_log_create("com.local.larpnotch", "Daemon");
        workQueue = dispatch_queue_create("com.local.larpnotch.daemon.work", DISPATCH_QUEUE_SERIAL);

        if (notify_register_check(kNotifyMenuBarPID, &menuBarPIDToken) != NOTIFY_STATUS_OK) {
            menuBarPIDToken = NOTIFY_TOKEN_INVALID;
        }
        if (notify_register_check(kNotifySiriPID, &siriPIDToken) != NOTIFY_STATUS_OK) {
            siriPIDToken = NOTIFY_TOKEN_INVALID;
        }

        publishDaemonPID((uint64_t)getpid());
        os_log(daemonLog, "LarpNotchDaemon started, pid=%d", getpid());

        // Handle SIGTERM / SIGINT cleanly so Settings immediately reflects stopped state.
        signal(SIGTERM, SIG_IGN);
        signal(SIGINT, SIG_IGN);

        dispatch_source_t termSource =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, workQueue);
        dispatch_source_set_event_handler(termSource, ^{
            os_log(daemonLog, "LarpNotchDaemon stopping (SIGTERM)");
            publishDaemonPID(0);
            exit(0);
        });
        dispatch_resume(termSource);

        dispatch_source_t intSource =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, workQueue);
        dispatch_source_set_event_handler(intSource, ^{
            os_log(daemonLog, "LarpNotchDaemon stopping (SIGINT)");
            publishDaemonPID(0);
            exit(0);
        });
        dispatch_resume(intSource);

        int reloadToken = NOTIFY_TOKEN_INVALID;
        notify_register_dispatch(kNotifyReload, &reloadToken, workQueue, ^(int token) {
            (void)token;
            os_log(daemonLog, "Received reload notification");
            reconcile(NO, YES);
        });

        int restartToken = NOTIFY_TOKEN_INVALID;
        notify_register_dispatch(kNotifyRestart, &restartToken, workQueue, ^(int token) {
            (void)token;
            os_log(daemonLog, "Received restart notification");
            reconcile(YES, YES);
        });

        // Periodic watchdog to catch login, crashes, or macOS restarting MenuBarAgent.
        dispatch_source_t timer =
            dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, workQueue);
        dispatch_source_set_timer(timer,
                                  dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                                  2ULL * NSEC_PER_SEC,
                                  250ULL * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(timer, ^{
            reconcile(NO, NO);
        });
        dispatch_resume(timer);

        dispatch_main();
    }
    return 0;
}
