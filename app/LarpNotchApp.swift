import AppKit
import Combine
import CoreFoundation
import Darwin
import SwiftUI

@_silgen_name("notify_register_check")
private func liNotifyRegisterCheck(_ name: UnsafePointer<CChar>, _ outToken: UnsafeMutablePointer<Int32>) -> UInt32

@_silgen_name("notify_get_state")
private func liNotifyGetState(_ token: Int32, _ state: UnsafeMutablePointer<UInt64>) -> UInt32

@_silgen_name("notify_set_state")
private func liNotifySetState(_ token: Int32, _ state: UInt64) -> UInt32

@_silgen_name("notify_post")
private func liNotifyPost(_ name: UnsafePointer<CChar>) -> UInt32

private let kReloadNotificationName = "com.local.larpnotch.reload" as CFString
private let kNotchIslandReloadNotificationName = "com.local.notchisland.reload" as CFString
private let kRestartNotificationName = "com.local.larpnotch.restart" as CFString
private let kStatusNotificationName = "com.local.larpnotch.menubaragent.pid"
private let kSiriStatusNotificationName = "com.local.larpnotch.siriai.pid"
private let kDaemonNotificationName = "com.local.larpnotch.daemon.pid"
private let kWindowServerStatusNotificationName = "com.local.notchisland.windowserver.pid"
private let kWindowServerAttachCommand = "sudo cp \"/Library/Application Support/LarpNotch/LarpNotch.dylib\" /Library/GPUBundles/LarpNotch.dylib && sudo chmod 755 /Library/GPUBundles/LarpNotch.dylib && sudo lldb -p $(pgrep -x WindowServer) -b -o 'expr (void*)dlopen(\"/Library/GPUBundles/LarpNotch.dylib\", 2)' -o 'detach'"
private let kStagedTmpDylibPaths = [
    "/tmp/NotchIsland.dylib",
    "/tmp/LarpNotch.dylib",
]
private let kWindowServerBundleDylibPaths = [
    "/Library/GPUBundles/LarpNotch.dylib",
    "/Library/GPUBundles/NotchIsland.dylib",
]

private let kLegacyDaemonLabels = [
    "com.local.larpisland.daemon",
    "com.local.notchisland.daemon",
]
private let kLegacyPaths = [
    "/Library/LaunchDaemons/com.local.larpisland.daemon.plist",
    "/Library/Application Support/LarpIsland",
    "/Applications/LarpIsland.app",
    "/Library/LaunchDaemons/com.local.notchisland.daemon.plist",
    "/Library/Application Support/NotchIsland",
    "/Applications/NotchIslandSettings.app",
]
private let kLegacyNotifyKeys = [
    "com.local.larpisland.daemon.pid",
    "com.local.larpisland.menubaragent.pid",
    "com.local.notchisland.daemon.pid",
    "com.local.notchisland.menubaragent.pid",
]
private let kLegacyConfigFilenames = ["larpisland.json", "notchisland.json"]

private let kSupportDir = "/Library/Application Support/LarpNotch"
private let kInstalledDylibPath = "/Library/Application Support/LarpNotch/LarpNotch.dylib"
private let kInstalledDaemonPath = "/Library/Application Support/LarpNotch/LarpNotchDaemon"
private let kInstalledConfigPath = "/Library/Application Support/LarpNotch/config.json"
private let kSandboxMirrorPath = "/tmp/larpnotch.json"
private let kDaemonLabel = "com.local.larpnotch.daemon"
private let kDaemonPlistPath = "/Library/LaunchDaemons/com.local.larpnotch.daemon.plist"

struct LarpNotchConfig: Codable, Equatable {
    var enabled: Bool = true
    var forceHUDFrame: Bool = false
    var squareTopCorners: Bool = true
    var floatingBubbles: Bool = false
    var matchCornerRadius: Bool = true
    var bottomCornersEnabled: Bool = false
    var bottomCornersNative: Bool = false
    var bottomCornerRadius: Double = 0.0
    var earRadius: Double = 8.0
    var paddingX: Double = 0.0
    var paddingY: Double = 0.0
    var expandedWidth: Double = 440.0
    var nowPlayingWidth: Double = 366.0

    static let defaults = LarpNotchConfig()

    enum CodingKeys: String, CodingKey {
        case enabled
        case forceHUDFrame
        case squareTopCorners
        case floatingBubbles
        case matchCornerRadius
        case bottomCornersEnabled
        case bottomCornersNative
        case bottomCornerRadius
        case earRadius
        case paddingX
        case paddingY
        case expandedWidth
        case nowPlayingWidth
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case roundBottomScreenCorners
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        let d = LarpNotchConfig.defaults
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        forceHUDFrame = (try? c.decodeIfPresent(Bool.self, forKey: .forceHUDFrame)) ?? d.forceHUDFrame
        squareTopCorners = (try? c.decodeIfPresent(Bool.self, forKey: .squareTopCorners)) ?? d.squareTopCorners
        floatingBubbles = (try? c.decodeIfPresent(Bool.self, forKey: .floatingBubbles)) ?? d.floatingBubbles
        matchCornerRadius = (try? c.decodeIfPresent(Bool.self, forKey: .matchCornerRadius)) ?? d.matchCornerRadius
        if let explicit = try? c.decodeIfPresent(Bool.self, forKey: .bottomCornersEnabled) {
            bottomCornersEnabled = explicit
        } else if let legacyVal = try? legacy.decodeIfPresent(Bool.self, forKey: .roundBottomScreenCorners) {
            bottomCornersEnabled = legacyVal
        } else {
            bottomCornersEnabled = d.bottomCornersEnabled
        }
        bottomCornersNative = (try? c.decodeIfPresent(Bool.self, forKey: .bottomCornersNative)) ?? d.bottomCornersNative
        bottomCornerRadius = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .bottomCornerRadius)) ?? d.bottomCornerRadius, 0, 64)
        earRadius = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .earRadius)) ?? d.earRadius, 0, 48)
        paddingX = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .paddingX)) ?? d.paddingX, -20, 20)
        paddingY = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .paddingY)) ?? d.paddingY, -20, 20)
        expandedWidth = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .expandedWidth)) ?? d.expandedWidth, 300, 550)
        nowPlayingWidth = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .nowPlayingWidth)) ?? d.nowPlayingWidth, 286, 500)
    }

    func encodedJSONData() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(self),
              var str = String(data: raw, encoding: .utf8) else { return nil }
        str.append("\n")
        return str.data(using: .utf8)
    }

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        guard v.isFinite else { return lo }
        return min(max(v, lo), hi)
    }
}

enum InjectionStatus: Equatable {
    case active(pid: pid_t)
    case notLoaded(menuBarPID: pid_t?)
    case menuBarNotRunning
}

enum WindowServerHookStatus: Equatable {
    case loaded(pid: pid_t)
    case notLoaded(windowServerPID: pid_t?)

    var isLoaded: Bool {
        if case .loaded = self { return true }
        return false
    }
}

enum ServiceState: Equatable {
    case notInstalled
    case stopped
    case updateAvailable(daemonPID: pid_t?)
    case running(pid: pid_t)

    var isInstalled: Bool {
        switch self {
        case .notInstalled: return false
        case .stopped, .updateAvailable, .running: return true
        }
    }

    var daemonPID: pid_t? {
        switch self {
        case .running(let pid): return pid
        case .updateAvailable(let pid): return pid
        case .notInstalled, .stopped: return nil
        }
    }
}

enum SIPState: Equatable {
    case unknown
    case disabled
    case enabled(detail: String)
}

// MARK: - Self-Contained Privileged Setup (runs inside LarpNotch.app with zero external scripts)

private enum PrivilegedSetup {
    struct UserContext {
        let uid: uid_t
        let gid: gid_t
        let home: String
    }

    static func bundledResourceURL(named name: String) -> URL? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent(name),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let fallback = execURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources")
            .appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    static func installedBinariesMatchBundle() -> Bool {
        guard let bundleDylib = bundledResourceURL(named: "LarpNotch.dylib"),
              let bundleDaemon = bundledResourceURL(named: "LarpNotchDaemon") else {
            return false
        }
        guard let bDylib = try? Data(contentsOf: bundleDylib),
              let iDylib = try? Data(contentsOf: URL(fileURLWithPath: kInstalledDylibPath)),
              bDylib == iDylib else {
            return false
        }
        guard let bDaemon = try? Data(contentsOf: bundleDaemon),
              let iDaemon = try? Data(contentsOf: URL(fileURLWithPath: kInstalledDaemonPath)),
              bDaemon == iDaemon else {
            return false
        }
        return true
    }

    static func runElevatedSelf(action: String) throws {
        let execPath = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
        let uid = getuid()
        let gid = getgid()
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        let shellCmd = "\(shellQuote(execPath)) \(action) --uid \(uid) --gid \(gid) --home \(shellQuote(home))"
        let appleScriptSource = "do shell script \(appleScriptQuote(shellCmd)) with administrator privileges"

        var errorInfo: NSDictionary?
        guard let script = NSAppleScript(source: appleScriptSource) else {
            throw NSError(domain: "LarpNotchSetup", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to initialize AppleScript authorization."])
        }
        _ = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? -1
            if code == -128 {
                throw NSError(domain: "LarpNotchSetup", code: -128,
                              userInfo: [NSLocalizedDescriptionKey: "Administrator authorization cancelled."])
            }
            let message = (errorInfo[NSAppleScript.errorMessage] as? String)
                ?? (errorInfo[NSAppleScript.errorBriefMessage] as? String)
                ?? "Setup failed (error \(code))."
            throw NSError(domain: "LarpNotchSetup", code: code,
                          userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    static func handleCLIIfRequested() -> Int32? {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let first = args.first, first == "--install" || first == "--uninstall" else {
            return nil
        }

        guard geteuid() == 0 else {
            fputs("Error: \(first) requires root privileges.\n", stderr)
            return 1
        }

        let user = parseUserContext(args: Array(args.dropFirst()))
        do {
            if first == "--install" {
                try performRootInstall(user: user)
            } else {
                try performRootUninstall(user: user)
            }
            return 0
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func parseUserContext(args: [String]) -> UserContext? {
        var uidVal: uid_t?
        var gidVal: gid_t?
        var homeVal: String?

        var i = 0
        while i < args.count {
            let flag = args[i]
            if flag == "--uid", i + 1 < args.count, let v = UInt32(args[i + 1]) {
                uidVal = uid_t(v)
                i += 2
            } else if flag == "--gid", i + 1 < args.count, let v = UInt32(args[i + 1]) {
                gidVal = gid_t(v)
                i += 2
            } else if flag == "--home", i + 1 < args.count {
                homeVal = args[i + 1]
                i += 2
            } else {
                i += 1
            }
        }

        if let uidVal, let gidVal, let homeVal, !homeVal.isEmpty {
            return UserContext(uid: uidVal, gid: gidVal, home: homeVal)
        }

        if let sudoUser = ProcessInfo.processInfo.environment["SUDO_USER"],
           !sudoUser.isEmpty, sudoUser != "root",
           let pw = getpwnam(sudoUser) {
            return UserContext(
                uid: pw.pointee.pw_uid,
                gid: pw.pointee.pw_gid,
                home: String(cString: pw.pointee.pw_dir)
            )
        }

        var st = stat()
        if stat("/dev/console", &st) == 0, st.st_uid != 0,
           let pw = getpwuid(st.st_uid) {
            return UserContext(
                uid: pw.pointee.pw_uid,
                gid: pw.pointee.pw_gid,
                home: String(cString: pw.pointee.pw_dir)
            )
        }
        return nil
    }

    private static func performRootInstall(user: UserContext?) throws {
        guard let dylibSrc = bundledResourceURL(named: "LarpNotch.dylib"),
              let daemonSrc = bundledResourceURL(named: "LarpNotchDaemon") else {
            throw NSError(domain: "LarpNotchSetup", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Bundled LarpNotch.dylib or LarpNotchDaemon missing from app Resources."])
        }

        // Clean up any legacy LarpIsland / NotchIsland installations cleanly.
        for label in kLegacyDaemonLabels {
            _ = runTool("/bin/launchctl", ["bootout", "system/\(label)"])
        }
        for path in kLegacyPaths {
            try? FileManager.default.removeItem(atPath: path)
        }
        for key in kLegacyNotifyKeys {
            resetNotifyState(key)
        }

        // Stop existing LarpNotch daemon before updating binaries.
        _ = runTool("/bin/launchctl", ["bootout", "system/\(kDaemonLabel)"])

        try FileManager.default.createDirectory(atPath: kSupportDir, withIntermediateDirectories: true)
        chown(kSupportDir, 0, 0)
        chmod(kSupportDir, 0o755)

        // Atomic copy avoids SIGBUS if a process maps an older Mach-O image.
        try atomicInstallBinary(from: dylibSrc.path, to: kInstalledDylibPath)
        try atomicInstallBinary(from: daemonSrc.path, to: kInstalledDaemonPath)

        // Migrate / preserve user config and mirror to persistent + sandbox locations.
        if let user {
            let cfgDir = (user.home as NSString).appendingPathComponent(".config")
            let cfgPath = (cfgDir as NSString).appendingPathComponent("larpnotch.json")

            try FileManager.default.createDirectory(atPath: cfgDir, withIntermediateDirectories: true)
            chown(cfgDir, user.uid, user.gid)

            var configData: Data?
            let candidatePaths = [cfgPath] + kLegacyConfigFilenames.map { (cfgDir as NSString).appendingPathComponent($0) }
            for candidate in candidatePaths {
                if FileManager.default.fileExists(atPath: candidate),
                   let raw = try? Data(contentsOf: URL(fileURLWithPath: candidate)) {
                    if let decoded = try? JSONDecoder().decode(LarpNotchConfig.self, from: raw) {
                        configData = decoded.encodedJSONData() ?? raw
                    } else {
                        configData = raw
                    }
                    break
                }
            }
            if configData == nil {
                configData = LarpNotchConfig.defaults.encodedJSONData()
            }

            if let configData {
                try atomicWriteData(configData, to: cfgPath, mode: 0o644, uid: user.uid, gid: user.gid)
                try atomicWriteData(configData, to: kInstalledConfigPath, mode: 0o644, uid: 0, gid: 0)
                try atomicWriteData(configData, to: kSandboxMirrorPath, mode: 0o644, uid: user.uid, gid: user.gid)
            }
        }

        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(kDaemonLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(kInstalledDaemonPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>ProcessType</key>
            <string>Background</string>
        </dict>
        </plist>
        """
        guard let plistData = plistXML.data(using: .utf8) else {
            throw NSError(domain: "LarpNotchSetup", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Failed to encode LaunchDaemon plist."])
        }
        try atomicWriteData(plistData, to: kDaemonPlistPath, mode: 0o644, uid: 0, gid: 0)

        // Reset loaded-PID state so the newly started daemon performs one clean injection.
        resetNotifyState(kStatusNotificationName)
        resetNotifyState(kSiriStatusNotificationName)

        _ = runTool("/bin/launchctl", ["enable", "system/\(kDaemonLabel)"])
        let (rc, output) = runTool("/bin/launchctl", ["bootstrap", "system", kDaemonPlistPath])
        if rc != 0 {
            throw NSError(domain: "LarpNotchSetup", code: Int(rc),
                          userInfo: [NSLocalizedDescriptionKey: "launchctl bootstrap failed (\(rc)): \(output)"])
        }
    }

    private static func performRootUninstall(user: UserContext?) throws {
        _ = runTool("/bin/launchctl", ["bootout", "system/\(kDaemonLabel)"])
        for label in kLegacyDaemonLabels {
            _ = runTool("/bin/launchctl", ["bootout", "system/\(label)"])
        }

        try? FileManager.default.removeItem(atPath: kDaemonPlistPath)
        try? FileManager.default.removeItem(atPath: kSupportDir)
        try? FileManager.default.removeItem(atPath: kSandboxMirrorPath)
        for path in kLegacyPaths + kStagedTmpDylibPaths + kWindowServerBundleDylibPaths {
            try? FileManager.default.removeItem(atPath: path)
        }

        resetNotifyState(kDaemonNotificationName)
        resetNotifyState(kStatusNotificationName)
        resetNotifyState(kSiriStatusNotificationName)
        for key in kLegacyNotifyKeys {
            resetNotifyState(key)
        }

        if let user {
            _ = runTool("/bin/launchctl", ["kickstart", "-kp", "gui/\(user.uid)/com.apple.MenuBarAgent"])
            _ = runTool("/bin/launchctl", ["kickstart", "-kp", "gui/\(user.uid)/com.apple.campo"])
        }
        _ = runTool("/usr/bin/killall", ["MediaRemoteUIService"])
    }

    private static func atomicInstallBinary(from src: String, to dst: String) throws {
        let tmp = "\(dst).new.\(getpid())"
        try? FileManager.default.removeItem(atPath: tmp)
        try FileManager.default.copyItem(atPath: src, toPath: tmp)
        chown(tmp, 0, 0)
        chmod(tmp, 0o755)
        let (rc, out) = runTool("/usr/bin/codesign", ["--verify", "--strict", tmp])
        if rc != 0 {
            try? FileManager.default.removeItem(atPath: tmp)
            throw NSError(domain: "LarpNotchSetup", code: Int(rc),
                          userInfo: [NSLocalizedDescriptionKey: "codesign verification failed for \(dst): \(out)"])
        }
        if rename(tmp, dst) != 0 {
            let err = errno
            try? FileManager.default.removeItem(atPath: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: "Failed to install \(dst) (errno \(err))."])
        }
    }

    private static func atomicWriteData(_ data: Data, to dst: String, mode: mode_t, uid: uid_t, gid: gid_t) throws {
        let tmp = "\(dst).tmp.\(getpid())"
        try data.write(to: URL(fileURLWithPath: tmp), options: [])
        chmod(tmp, mode)
        chown(tmp, uid, gid)
        if rename(tmp, dst) != 0 {
            let err = errno
            try? FileManager.default.removeItem(atPath: tmp)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: "Failed to write \(dst) (errno \(err))."])
        }
    }

    private static func resetNotifyState(_ name: String) {
        var tok: Int32 = 0
        if liNotifyRegisterCheck(name, &tok) == 0 {
            _ = liNotifySetState(tok, 0)
            _ = liNotifyPost(name)
        }
    }

    @discardableResult
    private static func runTool(_ path: String, _ args: [String]) -> (Int32, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (proc.terminationStatus, text)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    private static func shellQuote(_ s: String) -> String {
        "'\(s.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private static func appleScriptQuote(_ s: String) -> String {
        let escaped = s
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

// MARK: - Settings Store

@MainActor
final class SettingsStore: ObservableObject {
    @Published var config: LarpNotchConfig
    @Published var status: InjectionStatus = .menuBarNotRunning
    @Published var windowServerHookStatus: WindowServerHookStatus = .notLoaded(windowServerPID: nil)
    @Published var detectedTopCornerRadius: Double = 0.0
    @Published var serviceState: ServiceState = .notInstalled
    @Published var sipState: SIPState = .unknown
    @Published var statusMessage: String?
    @Published private(set) var saveError: String?
    @Published var setupError: String?
    @Published var isRestarting: Bool = false
    @Published var isReverting: Bool = false
    @Published var isRunningSetup: Bool = false
    @Published var spotlightSiriInNotch: Bool = false {
        didSet {
            guard oldValue != spotlightSiriInNotch else { return }
            handleSpotlightSiriInNotchChanged(spotlightSiriInNotch)
        }
    }

    let configURL: URL
    private var saveWorkItem: DispatchWorkItem?
    private var statusTimer: Timer?
    private var notifyToken: Int32 = 0
    private var hasNotifyToken: Bool = false
    private var daemonToken: Int32 = 0
    private var hasDaemonToken: Bool = false
    private var wsNotifyToken: Int32 = 0
    private var hasWSNotifyToken: Bool = false
    private var suppressAutoSave: Bool = false
    private var lastPersistedConfig: LarpNotchConfig = .defaults

    var isDaemonRunning: Bool {
        serviceState.daemonPID != nil
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.configURL = home.appendingPathComponent(".config/larpnotch.json")
        let loaded = Self.loadFromDisk(url: self.configURL)
        self.config = loaded
        self.lastPersistedConfig = loaded
        self.suppressAutoSave = true
        self.spotlightSiriInNotch = Self.readSpotlightSiriInNotch()
        self.suppressAutoSave = false

        var tok: Int32 = 0
        if liNotifyRegisterCheck(kStatusNotificationName, &tok) == 0 {
            self.notifyToken = tok
            self.hasNotifyToken = true
        }

        var dtok: Int32 = 0
        if liNotifyRegisterCheck(kDaemonNotificationName, &dtok) == 0 {
            self.daemonToken = dtok
            self.hasDaemonToken = true
        }

        var wstok: Int32 = 0
        if liNotifyRegisterCheck(kWindowServerStatusNotificationName, &wstok) == 0 {
            self.wsNotifyToken = wstok
            self.hasWSNotifyToken = true
        }

        syncSandboxMirror(config: self.config)
        checkSIPStatus()
        refreshStatus()
        startStatusMonitoring()
    }

    deinit {
        statusTimer?.invalidate()
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(
            center,
            observer,
            CFNotificationName(kStatusNotificationName as CFString),
            nil
        )
        CFNotificationCenterRemoveObserver(
            center,
            observer,
            CFNotificationName(kDaemonNotificationName as CFString),
            nil
        )
        CFNotificationCenterRemoveObserver(
            center,
            observer,
            CFNotificationName(kWindowServerStatusNotificationName as CFString),
            nil
        )
    }

    private static func loadFromDisk(url: URL) -> LarpNotchConfig {
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(LarpNotchConfig.self, from: data) {
            return decoded
        }
        let dir = url.deletingLastPathComponent()
        for name in kLegacyConfigFilenames {
            let legacyURL = dir.appendingPathComponent(name)
            if let data = try? Data(contentsOf: legacyURL),
               let decoded = try? JSONDecoder().decode(LarpNotchConfig.self, from: data) {
                return decoded
            }
        }
        return .defaults
    }

    func handleEnabledChanged(_ isEnabled: Bool) {
        guard !suppressAutoSave, config != lastPersistedConfig else { return }
        saveWorkItem?.cancel()
        let snapshot = config
        persistAndNotify(snapshot, customMessage: isDaemonRunning
            ? (isEnabled ? "Enabling LarpNotch…" : "Disabling LarpNotch…")
            : (isEnabled ? "Enabled (set up service to activate)" : "Disabled"))

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self else { return }
            self.refreshStatus()
            if self.config.enabled == isEnabled && self.isDaemonRunning {
                self.statusMessage = isEnabled ? "LarpNotch enabled" : "LarpNotch disabled"
            }
        }
    }

    private static func readSpotlightSiriInNotch() -> Bool {
        if let val = CFPreferencesCopyAppValue("SupportsIslandMitosis" as CFString, "com.apple.campo" as CFString) as? Bool {
            return val
        }
        return false
    }

    func handleSpotlightSiriInNotchChanged(_ enabled: Bool) {
        guard !suppressAutoSave else { return }
        statusMessage = enabled ? "Enabling Spotlight & Siri in notch…" : "Disabling Spotlight & Siri in notch…"
        let uid = getuid()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let writeProc = Process()
            writeProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            writeProc.arguments = ["write", "com.apple.campo", "SupportsIslandMitosis", "-bool", enabled ? "YES" : "NO"]
            writeProc.standardOutput = Pipe()
            writeProc.standardError = Pipe()
            try? writeProc.run()
            writeProc.waitUntilExit()

            let restartProc = Process()
            restartProc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            restartProc.arguments = ["kickstart", "-kp", "gui/\(uid)/com.apple.campo"]
            restartProc.standardOutput = Pipe()
            restartProc.standardError = Pipe()
            try? restartProc.run()
            restartProc.waitUntilExit()

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.statusMessage = enabled ? "Spotlight & Siri in notch enabled" : "Spotlight & Siri in notch disabled"
            }
        }
    }

    func scheduleSave() {
        guard !suppressAutoSave, config != lastPersistedConfig else { return }
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.flushPendingSave()
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    func flushPendingSave() {
        guard let item = saveWorkItem, !item.isCancelled else { return }
        saveWorkItem = nil
        persistAndNotify(config)
    }

    var hasStagedTmpDylib: Bool {
        kStagedTmpDylibPaths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    func resetToDefaults() {
        saveWorkItem?.cancel()
        suppressAutoSave = true
        config = .defaults
        suppressAutoSave = false
        persistAndNotify(config, customMessage: "Reset to defaults")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.refreshStatus()
        }
    }

    func revertAndUnload(removeStagedDylib: Bool = false) {
        guard !isReverting, !isRunningSetup else { return }
        isReverting = true
        saveWorkItem?.cancel()

        // Disable LarpNotch first so LarpNotchDaemon does not re-inject on its watchdog tick
        // and any opt-in WindowServer hook immediately turns inactive.
        if config.enabled {
            suppressAutoSave = true
            config.enabled = false
            suppressAutoSave = false
        }
        persistAndNotify(config, customMessage: "Reverting & unloading LarpNotch…")

        let uid = getuid()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var removedStaged = false
            var stagedError: String?
            if removeStagedDylib {
                for path in kStagedTmpDylibPaths where FileManager.default.fileExists(atPath: path) {
                    do {
                        try FileManager.default.removeItem(atPath: path)
                        removedStaged = true
                    } catch {
                        stagedError = error.localizedDescription
                    }
                }
            }

            // Reset notify state where permitted before restarting processes cleanly.
            for name in [kStatusNotificationName, kSiriStatusNotificationName] + kLegacyNotifyKeys {
                var tok: Int32 = 0
                if liNotifyRegisterCheck(name, &tok) == 0 {
                    _ = liNotifySetState(tok, 0)
                    _ = liNotifyPost(name)
                }
            }

            let runSilent: (String, [String]) -> Int32 = { execPath, args in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: execPath)
                proc.arguments = args
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                guard (try? proc.run()) != nil else { return -1 }
                proc.waitUntilExit()
                return proc.terminationStatus
            }

            let menuBarRC = runSilent("/bin/launchctl", ["kickstart", "-kp", "gui/\(uid)/com.apple.MenuBarAgent"])
            _ = runSilent("/bin/launchctl", ["kickstart", "-kp", "gui/\(uid)/com.apple.campo"])
            _ = runSilent("/usr/bin/killall", ["MediaRemoteUIService"])

            let message: String
            if let stagedError {
                message = "Reverted, but could not remove staged dylib: \(stagedError)"
            } else if menuBarRC != 0 {
                message = "Revert finished (MenuBarAgent restart exit \(menuBarRC))"
            } else if removedStaged {
                message = "Reverted, unloaded & removed staged dylib"
            } else {
                message = "Reverted & unloaded cleanly"
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self else { return }
                self.isReverting = false
                self.status = .notLoaded(menuBarPID: Self.currentMenuBarAgentPID())
                self.statusMessage = message
                self.refreshStatus()
            }
        }
    }

    func installOrUpdateService() {
        guard !isRunningSetup else { return }
        isRunningSetup = true
        setupError = nil
        saveWorkItem?.cancel()
        persistAndNotify(config, customMessage: "Setting up background service…")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try PrivilegedSetup.runElevatedSelf(action: "--install")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    self?.isRunningSetup = false
                    self?.setupError = nil
                    self?.statusMessage = "Background service installed & active"
                    self?.refreshStatus()
                }
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    self?.isRunningSetup = false
                    self?.setupError = msg
                    self?.statusMessage = nil
                    self?.refreshStatus()
                }
            }
        }
    }

    func uninstallService() {
        guard !isRunningSetup else { return }
        isRunningSetup = true
        setupError = nil
        statusMessage = "Uninstalling background service…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try PrivilegedSetup.runElevatedSelf(action: "--uninstall")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                    self?.isRunningSetup = false
                    self?.setupError = nil
                    self?.statusMessage = "Background service uninstalled"
                    self?.refreshStatus()
                }
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    self?.isRunningSetup = false
                    self?.setupError = msg
                    self?.statusMessage = nil
                    self?.refreshStatus()
                }
            }
        }
    }

    func restartMenuBarAgent() {
        guard !isRestarting else { return }
        isRestarting = true
        saveWorkItem?.cancel()
        persistAndNotify(config, customMessage: "Restarting MenuBarAgent…")

        if isDaemonRunning {
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(kRestartNotificationName),
                nil,
                nil,
                true
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                self?.isRestarting = false
                self?.statusMessage = "Restarted MenuBarAgent"
                self?.refreshStatus()
            }
            return
        }

        let uid = getuid()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            proc.arguments = ["kickstart", "-kp", "gui/\(uid)/com.apple.MenuBarAgent"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            var message = "Restarted MenuBarAgent"
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus != 0 {
                    let errData = pipe.fileHandleForReading.readDataToEndOfFile()
                    let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    message = errStr.isEmpty ? "Restart failed (exit \(proc.terminationStatus))" : errStr
                }
            } catch {
                message = "Restart failed: \(error.localizedDescription)"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.isRestarting = false
                self?.statusMessage = message
                self?.refreshStatus()
            }
        }
    }

    func refreshStatus() {
        let daemonPID = currentDaemonPID()
        let plistExists = FileManager.default.fileExists(atPath: kDaemonPlistPath)
        let dylibExists = FileManager.default.fileExists(atPath: kInstalledDylibPath)
        let daemonBinExists = FileManager.default.fileExists(atPath: kInstalledDaemonPath)

        if !plistExists || !dylibExists || !daemonBinExists {
            serviceState = .notInstalled
        } else if !PrivilegedSetup.installedBinariesMatchBundle() {
            serviceState = .updateAvailable(daemonPID: daemonPID)
        } else if let daemonPID {
            serviceState = .running(pid: daemonPID)
        } else {
            serviceState = .stopped
        }

        detectedTopCornerRadius = Self.queryBuiltInTopCornerRadius()

        let wsPID = Self.currentProcessPID(named: "WindowServer")
        if let wsPID, wsPID > 0, hasWSNotifyToken {
            var wsStatePID: UInt64 = 0
            if liNotifyGetState(wsNotifyToken, &wsStatePID) == 0 && wsStatePID == UInt64(wsPID) {
                windowServerHookStatus = .loaded(pid: wsPID)
            } else {
                windowServerHookStatus = .notLoaded(windowServerPID: wsPID)
            }
        } else {
            windowServerHookStatus = .notLoaded(windowServerPID: wsPID)
        }

        let runningPID = Self.currentMenuBarAgentPID()
        guard let pid = runningPID, pid > 0 else {
            status = .menuBarNotRunning
            return
        }
        if hasNotifyToken {
            var statePID: UInt64 = 0
            if liNotifyGetState(notifyToken, &statePID) == 0 && statePID == UInt64(pid) {
                status = .active(pid: pid)
                return
            }
        }
        status = .notLoaded(menuBarPID: pid)
    }

    func copyWindowServerAttachCommand() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(kWindowServerAttachCommand, forType: .string)
        statusMessage = "Copied WindowServer attach command"
    }

    private func checkSIPStatus() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/csrutil")
            proc.arguments = ["status"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            guard (try? proc.run()) != nil else { return }
            proc.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let state: SIPState = out.lowercased().contains("disabled")
                ? .disabled
                : (out.isEmpty ? .unknown : .enabled(detail: out))
            DispatchQueue.main.async { [weak self] in
                self?.sipState = state
            }
        }
    }

    private func currentDaemonPID() -> pid_t? {
        guard hasDaemonToken else { return nil }
        var statePID: UInt64 = 0
        guard liNotifyGetState(daemonToken, &statePID) == 0, statePID > 0, statePID <= UInt64(Int32.max) else {
            return nil
        }
        let pid = pid_t(statePID)
        if kill(pid, 0) == 0 || errno == EPERM {
            return pid
        }
        return nil
    }

    private func persistAndNotify(_ cfg: LarpNotchConfig, customMessage: String? = nil) {
        guard let finalData = cfg.encodedJSONData() else {
            saveError = "Couldn’t encode settings."
            return
        }
        do {
            let dir = configURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try finalData.write(to: configURL, options: .atomic)
            writeSandboxMirror(data: finalData)
            let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterPostNotification(
                darwinCenter,
                CFNotificationName(kReloadNotificationName),
                nil,
                nil,
                true
            )
            CFNotificationCenterPostNotification(
                darwinCenter,
                CFNotificationName(kNotchIslandReloadNotificationName),
                nil,
                nil,
                true
            )
            lastPersistedConfig = cfg
            saveError = nil
            statusMessage = customMessage ?? "Saved & applied live"
        } catch {
            saveError = "Save error: \(error.localizedDescription)"
        }
    }

    private func syncSandboxMirror(config cfg: LarpNotchConfig) {
        if let data = cfg.encodedJSONData() {
            writeSandboxMirror(data: data)
        }
    }

    private func writeSandboxMirror(data: Data) {
        let mirrorURL = URL(fileURLWithPath: kSandboxMirrorPath)
        try? data.write(to: mirrorURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: kSandboxMirrorPath)
    }

    private static func currentProcessPID(named processName: String) -> pid_t? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-x", processName]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return nil }
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in out.split(whereSeparator: \.isNewline) {
            if let pid = pid_t(line.trimmingCharacters(in: .whitespaces)) {
                return pid
            }
        }
        return nil
    }

    private static func currentMenuBarAgentPID() -> pid_t? {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first,
           !app.isTerminated {
            return app.processIdentifier
        }
        return currentProcessPID(named: "MenuBarAgent")
    }

    private static func queryBuiltInTopCornerRadius() -> Double {
        typealias SLSDisplayGetCornerRadiiFn = @convention(c) (
            CGDirectDisplayID,
            UnsafeMutablePointer<Double>?,
            UnsafeMutablePointer<Double>?,
            UnsafeMutablePointer<Double>?,
            UnsafeMutablePointer<Double>?
        ) -> CGError

        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let sym = dlsym(handle, "SLSDisplayGetCornerRadii") else {
            return 0.0
        }
        let fn = unsafeBitCast(sym, to: SLSDisplayGetCornerRadiiFn.self)
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &displays, &count) == .success else { return 0.0 }
        for i in 0..<Int(count) {
            let did = displays[i]
            guard CGDisplayIsBuiltin(did) != 0 else { continue }
            var br: Double = 0, bl: Double = 0, tr: Double = 0, tl: Double = 0
            if fn(did, &br, &bl, &tr, &tl) == .success {
                let top = max(tl, tr)
                if top.isFinite && top > 0.5 { return top }
            }
        }
        return 0.0
    }

    private func startStatusMonitoring() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFNotificationCallback = { _, obs, _, _, _ in
            guard let obs else { return }
            let store = Unmanaged<SettingsStore>.fromOpaque(obs).takeUnretainedValue()
            Task { @MainActor in
                store.refreshStatus()
            }
        }
        CFNotificationCenterAddObserver(
            center,
            observer,
            callback,
            kStatusNotificationName as CFString,
            nil,
            .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            center,
            observer,
            callback,
            kDaemonNotificationName as CFString,
            nil,
            .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            center,
            observer,
            callback,
            kWindowServerStatusNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    func monitorWhileOpen(_ open: Bool) {
        statusTimer?.invalidate()
        statusTimer = nil
        guard open else { return }
        refreshStatus()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatus()
            }
        }
    }
}

@main
struct LarpNotchAppMain {
    static func main() {
        if let exitCode = PrivilegedSetup.handleCLIIfRequested() {
            exit(exitCode)
        }
        let app = NSApplication.shared
        let delegate = LarpNotchAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
