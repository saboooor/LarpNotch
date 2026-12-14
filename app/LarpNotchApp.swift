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
private let kRestartNotificationName = "com.local.larpnotch.restart" as CFString
private let kStatusNotificationName = "com.local.larpnotch.menubaragent.pid"
private let kDaemonNotificationName = "com.local.larpnotch.daemon.pid"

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
        case earRadius
        case paddingX
        case paddingY
        case expandedWidth
        case nowPlayingWidth
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LarpNotchConfig.defaults
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? d.enabled
        forceHUDFrame = (try? c.decodeIfPresent(Bool.self, forKey: .forceHUDFrame)) ?? d.forceHUDFrame
        squareTopCorners = (try? c.decodeIfPresent(Bool.self, forKey: .squareTopCorners)) ?? d.squareTopCorners
        earRadius = Self.clamp((try? c.decodeIfPresent(Double.self, forKey: .earRadius)) ?? d.earRadius, 0, 16)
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

        // Reset MenuBarAgent loaded-PID state so the newly started daemon performs one clean injection.
        resetNotifyState(kStatusNotificationName)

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
        for path in kLegacyPaths {
            try? FileManager.default.removeItem(atPath: path)
        }

        resetNotifyState(kDaemonNotificationName)
        resetNotifyState(kStatusNotificationName)
        for key in kLegacyNotifyKeys {
            resetNotifyState(key)
        }

        if let user {
            _ = runTool("/bin/launchctl", ["kickstart", "-kp", "gui/\(user.uid)/com.apple.MenuBarAgent"])
        }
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
    @Published var serviceState: ServiceState = .notInstalled
    @Published var sipState: SIPState = .unknown
    @Published var statusMessage: String?
    @Published var setupError: String?
    @Published var isRestarting: Bool = false
    @Published var isRunningSetup: Bool = false

    let configURL: URL
    private var saveWorkItem: DispatchWorkItem?
    private var statusTimer: Timer?
    private var notifyToken: Int32 = 0
    private var hasNotifyToken: Bool = false
    private var daemonToken: Int32 = 0
    private var hasDaemonToken: Bool = false
    private var suppressAutoSave: Bool = false

    var isDaemonRunning: Bool {
        serviceState.daemonPID != nil
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.configURL = home.appendingPathComponent(".config/larpnotch.json")
        self.config = Self.loadFromDisk(url: self.configURL)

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
        guard !suppressAutoSave else { return }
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

    func scheduleSave() {
        guard !suppressAutoSave else { return }
        saveWorkItem?.cancel()
        let snapshot = config
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.persistAndNotify(snapshot)
            }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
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
            statusMessage = "Failed to encode config"
            return
        }
        do {
            let dir = configURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try finalData.write(to: configURL, options: .atomic)
            writeSandboxMirror(data: finalData)
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName(kReloadNotificationName),
                nil,
                nil,
                true
            )
            statusMessage = customMessage ?? "Saved & applied live"
        } catch {
            statusMessage = "Save error: \(error.localizedDescription)"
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

    private static func currentMenuBarAgentPID() -> pid_t? {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first,
           !app.isTerminated {
            return app.processIdentifier
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        proc.arguments = ["-x", "MenuBarAgent"]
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
        statusTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatus()
            }
        }
    }
}

// MARK: - SwiftUI Views

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let decimals: Int
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .frame(width: 135, alignment: .leading)
            Slider(value: $value, in: range, step: step)
                .disabled(disabled)
            Text(formattedValue)
                .font(.system(.body, design: .monospaced).monospacedDigit())
                .foregroundStyle(disabled ? .tertiary : .secondary)
                .frame(width: 68, alignment: .trailing)
        }
    }

    private var formattedValue: String {
        let format = decimals == 0 ? "%.0f" : "%.\(decimals)f"
        return "\(String(format: format, value)) \(unit)"
    }
}

struct StatusBadge: View {
    let status: InjectionStatus
    let enabled: Bool
    let serviceState: ServiceState

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.callout.weight(.medium))
            Spacer()
            Text(pillLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(pillColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(pillColor.opacity(0.14))
                )
        }
        .padding(.vertical, 2)
    }

    private var dotColor: Color {
        if !serviceState.isInstalled { return .orange }
        if !enabled {
            switch status {
            case .notLoaded: return .secondary
            case .active: return .orange
            case .menuBarNotRunning: return .red
            }
        }
        switch status {
        case .active: return .green
        case .notLoaded: return .orange
        case .menuBarNotRunning: return .red
        }
    }

    private var label: String {
        if !serviceState.isInstalled {
            return "Setup Required — Click Set Up Below"
        }
        if !enabled {
            switch status {
            case .notLoaded:
                return "LarpNotch Off (Stock MenuBarAgent)"
            case .active(let pid):
                return serviceState.daemonPID != nil
                    ? "Disabling LarpNotch (PID \(pid))…"
                    : "LarpNotch Off (Paused in PID \(pid))"
            case .menuBarNotRunning:
                return "MenuBarAgent Not Running"
            }
        }
        switch status {
        case .active(let pid):
            return "LarpNotch Active (PID \(pid))"
        case .notLoaded(let pid):
            if serviceState.daemonPID != nil {
                return "Activating in MenuBarAgent…"
            }
            if let pid {
                return "LarpNotch Not Loaded (PID \(pid))"
            }
            return "LarpNotch Not Loaded"
        case .menuBarNotRunning:
            return "MenuBarAgent Not Running"
        }
    }

    private var pillLabel: String {
        switch serviceState {
        case .running: return "Persistent"
        case .updateAvailable: return "Update Ready"
        case .stopped: return "Service Stopped"
        case .notInstalled: return "Not Set Up"
        }
    }

    private var pillColor: Color {
        switch serviceState {
        case .running: return .secondary
        case .updateAvailable: return .blue
        case .stopped, .notInstalled: return .orange
        }
    }
}

struct SettingsRootView: View {
    @ObservedObject var store: SettingsStore
    @State private var showUninstallConfirm = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle(isOn: $store.config.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Enable LarpNotch")
                                .font(.body.weight(.semibold))
                            Text("Persists across MenuBarAgent restarts and macOS reboots.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)

                    StatusBadge(
                        status: store.status,
                        enabled: store.config.enabled,
                        serviceState: store.serviceState
                    )
                }

                Section {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Background Service")
                                .font(.body)
                            Text(serviceSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        serviceButtons
                    }

                    if case .enabled = store.sipState {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("System Integrity Protection (SIP) is enabled. Boot into macOS Recovery and run `csrutil disable` so LarpNotch can load into MenuBarAgent.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let err = store.setupError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                } header: {
                    Text("Setup & Persistence")
                }

                Section {
                    Toggle("Square Top Corners (Dock to Bezel)", isOn: $store.config.squareTopCorners)
                    SliderRow(
                        title: "Concave Ear Radius",
                        value: $store.config.earRadius,
                        range: 0...16,
                        step: 0.5,
                        unit: "pt",
                        decimals: 1,
                        disabled: !store.config.enabled || !store.config.squareTopCorners
                    )
                } header: {
                    Text("Notch Styling")
                } footer: {
                    Text("Updates live in MenuBarAgent. Set ear radius to 0 pt to disable concave bezel fillets.")
                }
                .disabled(!store.config.enabled)
                .opacity(store.config.enabled ? 1.0 : 0.55)

                Section {
                    SliderRow(
                        title: "Horizontal Padding",
                        value: $store.config.paddingX,
                        range: -20...20,
                        step: 0.5,
                        unit: "pt",
                        decimals: 1,
                        disabled: !store.config.enabled
                    )
                    SliderRow(
                        title: "Vertical Padding",
                        value: $store.config.paddingY,
                        range: -20...20,
                        step: 0.5,
                        unit: "pt",
                        decimals: 1,
                        disabled: !store.config.enabled
                    )
                    Toggle("Force HUD Frame", isOn: $store.config.forceHUDFrame)
                } header: {
                    Text("Layout & Geometry")
                }
                .disabled(!store.config.enabled)
                .opacity(store.config.enabled ? 1.0 : 0.55)

                Section {
                    SliderRow(
                        title: "Expanded Width",
                        value: $store.config.expandedWidth,
                        range: 300...550,
                        step: 2,
                        unit: "pt",
                        decimals: 0,
                        disabled: !store.config.enabled
                    )
                    SliderRow(
                        title: "Now Playing Width",
                        value: $store.config.nowPlayingWidth,
                        range: 286...500,
                        step: 2,
                        unit: "pt",
                        decimals: 0,
                        disabled: !store.config.enabled
                    )
                } header: {
                    Text("Expanded Widths")
                } footer: {
                    Text("Expanded width updates take effect on new Live Activities; Now Playing width applies on service relaunch.")
                }
                .disabled(!store.config.enabled)
                .opacity(store.config.enabled ? 1.0 : 0.55)

                Section {
                    Link(destination: URL(string: "https://larpdot.luminescent.dev")!) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Also check out LarpDot")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text("LarpDot brings a customizable Dynamic Island overlay to Android with music playback, live activities, and custom presets")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .formStyle(.grouped)
            .onChange(of: store.config.enabled) { _, newValue in
                store.handleEnabledChanged(newValue)
            }
            .onChange(of: store.config) { oldValue, newValue in
                if oldValue.enabled == newValue.enabled {
                    store.scheduleSave()
                }
            }

            Divider()

            HStack(spacing: 10) {
                Button("Reset to Defaults") {
                    store.resetToDefaults()
                }
                .disabled(store.config == .defaults)

                Spacer()

                if let msg = store.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Button(store.isRestarting ? "Restarting…" : "Restart MenuBarAgent") {
                    store.restartMenuBarAgent()
                }
                .disabled(store.isRestarting)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(width: 520, height: 710)
        .alert("Uninstall Background Service?", isPresented: $showUninstallConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) {
                store.uninstallService()
            }
        } message: {
            Text("This removes the LarpNotch LaunchDaemon and restores stock MenuBarAgent. Your saved preferences in ~/.config/larpnotch.json will be kept.")
        }
    }

    private var serviceSubtitle: String {
        switch store.serviceState {
        case .running(let pid):
            let sipSuffix = store.sipState == .disabled ? " · SIP disabled" : ""
            return "Installed & running (PID \(pid))\(sipSuffix)"
        case .updateAvailable:
            return "App bundle contains a newer version — click Update to apply."
        case .stopped:
            return "Installed but not running — click Start to re-enable."
        case .notInstalled:
            return "Installs the persistent LaunchDaemon & hook library from inside this app."
        }
    }

    @ViewBuilder
    private var serviceButtons: some View {
        if store.isRunningSetup {
            ProgressView()
                .controlSize(.small)
        } else {
            switch store.serviceState {
            case .notInstalled:
                Button("Set Up…") {
                    store.installOrUpdateService()
                }
                .buttonStyle(.borderedProminent)
            case .stopped:
                HStack(spacing: 6) {
                    Button("Start…") {
                        store.installOrUpdateService()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Uninstall…") {
                        showUninstallConfirm = true
                    }
                }
            case .updateAvailable:
                HStack(spacing: 6) {
                    Button("Update…") {
                        store.installOrUpdateService()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Uninstall…") {
                        showUninstallConfirm = true
                    }
                }
            case .running:
                HStack(spacing: 6) {
                    Button("Reinstall…") {
                        store.installOrUpdateService()
                    }
                    Button("Uninstall…") {
                        showUninstallConfirm = true
                    }
                }
            }
        }
    }
}

final class LarpNotchAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var store: SettingsStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = SettingsStore()
        self.store = store

        let hosting = NSHostingController(rootView: SettingsRootView(store: store))
        let win = NSWindow(contentViewController: hosting)
        win.title = "LarpNotch"
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.window = win

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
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
        app.run()
    }
}
