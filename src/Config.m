#import "LarpNotch.h"
#import <math.h>
#import <pwd.h>
#import <unistd.h>

static NSString *const kInstalledConfigPath = @"/Library/Application Support/LarpNotch/config.json";
static NSString *const kSandboxConfigMirrorPath = @"/tmp/larpnotch.json";

static BOOL isBoolean(id value) {
    return [value isKindOfClass:NSNumber.class] &&
           CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

static BOOL validPadding(id value) {
    return !value || ([value isKindOfClass:NSNumber.class] && !isBoolean(value) &&
                      isfinite([value doubleValue]) && fabs([value doubleValue]) <= 100);
}

static CGFloat readWidth(NSDictionary *json, NSString *key, CGFloat fallback, os_log_t log) {
    id value = json[key];
    if (!value) return fallback;
    if ([value isKindOfClass:NSNumber.class] && !isBoolean(value)) {
        double width = [value doubleValue];
        if (isfinite(width) && width > 0 && width <= 1024) return width;
    }
    os_log_error(log, "Invalid %{public}@, using %.1f pt", key, fallback);
    return fallback;
}

static CGFloat readRadius(NSDictionary *json, NSString *key, CGFloat fallback, os_log_t log) {
    id value = json[key];
    if (!value) return fallback;
    if ([value isKindOfClass:NSNumber.class] && !isBoolean(value)) {
        double radius = [value doubleValue];
        if (isfinite(radius) && radius >= 0.0 && radius <= 64.0) return radius;
    }
    os_log_error(log, "Invalid %{public}@, using %.1f pt", key, fallback);
    return fallback;
}

static NIConfig parseConfig(NSData *data, os_log_t log) {
    NIConfig defaults = NI_DEFAULT_CONFIG;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:NSDictionary.class] ||
        (json[@"enabled"] && !isBoolean(json[@"enabled"])) ||
        (json[@"forceHUDFrame"] && !isBoolean(json[@"forceHUDFrame"])) ||
        (json[@"squareTopCorners"] && !isBoolean(json[@"squareTopCorners"])) ||
        (json[@"floatingBubbles"] && !isBoolean(json[@"floatingBubbles"])) ||
        (json[@"matchCornerRadius"] && !isBoolean(json[@"matchCornerRadius"])) ||
        (json[@"bottomCornersEnabled"] && !isBoolean(json[@"bottomCornersEnabled"])) ||
        (json[@"bottomCornersNative"] && !isBoolean(json[@"bottomCornersNative"])) ||
        (json[@"roundBottomScreenCorners"] && !isBoolean(json[@"roundBottomScreenCorners"])) ||
        !validPadding(json[@"paddingX"]) || !validPadding(json[@"paddingY"])) {
        os_log_error(log, "Invalid config, using defaults");
        return defaults;
    }
    NIConfig config = defaults;
    if (json[@"enabled"])
        config.enabled = [json[@"enabled"] boolValue];
    config.forceHUDFrame = [json[@"forceHUDFrame"] boolValue];
    if (json[@"squareTopCorners"])
        config.squareTopCorners = [json[@"squareTopCorners"] boolValue];
    if (json[@"floatingBubbles"])
        config.floatingBubbles = [json[@"floatingBubbles"] boolValue];
    if (json[@"matchCornerRadius"])
        config.matchCornerRadius = [json[@"matchCornerRadius"] boolValue];
    if (json[@"bottomCornersEnabled"])
        config.bottomCornersEnabled = [json[@"bottomCornersEnabled"] boolValue];
    else if (json[@"roundBottomScreenCorners"])
        config.bottomCornersEnabled = [json[@"roundBottomScreenCorners"] boolValue];
    if (json[@"bottomCornersNative"])
        config.bottomCornersNative = [json[@"bottomCornersNative"] boolValue];
    config.bottomCornerRadius = readRadius(json, @"bottomCornerRadius", defaults.bottomCornerRadius, log);
    config.earRadius = readRadius(json, @"earRadius", defaults.earRadius, log);
    config.paddingX = [json[@"paddingX"] doubleValue];
    config.paddingY = [json[@"paddingY"] doubleValue];
    config.expandedWidth = readWidth(json, @"expandedWidth", defaults.expandedWidth, log);
    config.nowPlayingWidth = readWidth(json, @"nowPlayingWidth", defaults.nowPlayingWidth, log);
    os_log(log, "Read config, enabled=%d expandedWidth=%.1f pt nowPlayingWidth=%.1f pt squareTopCorners=%d floatingBubbles=%d matchCornerRadius=%d bottomCorners=(enabled=%d native=%d radius=%.1f) earRadius=%.1f pt padding=(%.1f, %.1f) forceHUD=%d",
           config.enabled, config.expandedWidth, config.nowPlayingWidth, config.squareTopCorners, config.floatingBubbles, config.matchCornerRadius,
           config.bottomCornersEnabled, config.bottomCornersNative, config.bottomCornerRadius,
           config.earRadius, config.paddingX, config.paddingY, config.forceHUDFrame);
    return config;
}

NSString *NIDefaultConfigPath(void) {
    // NSHomeDirectory may resolve to the app container in a sandboxed host.
    struct passwd pw, *user = NULL;
    char buffer[16384];
    if (getpwuid_r(getuid(), &pw, buffer, sizeof buffer, &user) == 0 && user && user->pw_dir) {
        NSString *home = [NSString stringWithUTF8String:user->pw_dir];
        return [home stringByAppendingPathComponent:@".config/larpnotch.json"];
    }
    return nil;
}

NIConfig NILoadConfig(NSString *path, os_log_t log) {
    NIConfig defaults = NI_DEFAULT_CONFIG;
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    if (!data) {
        if ([error.domain isEqual:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError)
            os_log(log, "No config file, using defaults");
        else
            os_log_error(log, "Cannot read config (%{public}@ %ld), using defaults",
                         error.domain, (long)error.code);
        return defaults;
    }
    return parseConfig(data, log);
}

NIConfig NIReloadConfig(os_log_t log) {
    NSString *primaryPath = NIDefaultConfigPath();
    NSError *primaryError = nil;
    if (primaryPath) {
        NSData *data = [NSData dataWithContentsOfFile:primaryPath options:0 error:&primaryError];
        if (data)
            return parseConfig(data, log);
    }

    // Sandboxed hosts like MenuBarAgent and role users like _windowserver cannot read
    // ~/.config directly; fall back to the world-readable /tmp/larpnotch.json mirror
    // (kept live by Settings/Daemon) and the persistent /Library/Application Support copy.
    NSData *mirrorData = [NSData dataWithContentsOfFile:kSandboxConfigMirrorPath options:0 error:nil];
    if (mirrorData)
        return parseConfig(mirrorData, log);

    NSData *installedData = [NSData dataWithContentsOfFile:kInstalledConfigPath options:0 error:nil];
    if (installedData)
        return parseConfig(installedData, log);

    if (!primaryPath) {
        os_log_error(log, "Cannot resolve user home, using defaults");
    } else if ([primaryError.domain isEqual:NSCocoaErrorDomain] &&
               primaryError.code == NSFileReadNoSuchFileError) {
        os_log(log, "No config file, using defaults");
    } else {
        os_log_error(log, "Cannot read config (%{public}@ %ld), using defaults",
                     primaryError.domain, (long)primaryError.code);
    }
    return NI_DEFAULT_CONFIG;
}

NIConfig NILaunchConfig(os_log_t log) {
    const char *json = getenv("LARPNOTCH_CONFIG");
    if (!json || strlen(json) > 1024) return NI_DEFAULT_CONFIG;
    NSData *data = [NSData dataWithBytes:json length:strlen(json)];
    os_log(log, "Using one-launch config snapshot");
    return parseConfig(data, log);
}
