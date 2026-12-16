import AppKit
import SwiftUI

// The popover supplies the desktop material. Each module adds a separate surface.
private struct Module: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(.white.opacity(scheme == .dark ? 0.105 : 0.55))
                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
            }
            .overlay {
                shape.strokeBorder(.white.opacity(scheme == .dark ? 0.13 : 0.7), lineWidth: 0.6)
                    .allowsHitTesting(false)
            }
    }
}

private extension View {
    func module(_ radius: CGFloat = 21) -> some View { modifier(Module(radius: radius)) }
}

private struct TileStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .background(.primary.opacity(hovered && isEnabled ? 0.055 : 0),
                        in: RoundedRectangle(cornerRadius: 16))
            .opacity(isEnabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1)
            .animation(.easeOut(duration: 0.11), value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

private struct QuickToggle: View {
    let title: String
    let icon: String
    var tint: Color = .blue
    var tile = false
    @Binding var on: Bool

    var body: some View {
        Button { on.toggle() } label: {
            if tile {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        symbol
                        Spacer()
                        state
                    }
                    Text(title).lineLimit(1)
                }
                .padding(.horizontal, 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .module()
            } else {
                HStack(spacing: 9) {
                    symbol
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).lineLimit(1)
                        state
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .buttonStyle(TileStyle())
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
    }

    private var state: some View {
        Text(on ? "On" : "Off").font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private var symbol: some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(on ? Color.white : .secondary)
            .frame(width: 34, height: 34)
            .background(on ? tint : Color.primary.opacity(0.09), in: Circle())
            .animation(.easeOut(duration: 0.16), value: on)
    }
}

// A click sets the value, a drag adjusts it, and arrow keys step it precisely.
private struct LevelControl: View {
    let title: String
    let icon: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var overrideLabel: String? = nil
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool

    private var label: String {
        overrideLabel ?? "\(value.formatted(.number.precision(.fractionLength(0...1)))) pt"
    }

    private func set(_ raw: Double) {
        let rounded = range.lowerBound + ((raw - range.lowerBound) / step).rounded() * step
        let next = min(range.upperBound, max(range.lowerBound, rounded))
        if enabled && next != value { value = next }
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(label).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let span = range.upperBound - range.lowerBound
                let progress = min(1, max(0, (value - range.lowerBound) / span))
                let travel = max(1, geo.size.width - geo.size.height)
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.19))
                    Capsule().fill(.white)
                        .frame(width: geo.size.height + travel * progress)
                        .shadow(color: .black.opacity(0.14), radius: 1.5, y: 0.5)
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.62))
                        .frame(width: geo.size.height)
                }
                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                    guard enabled else { return }
                    let fraction = (gesture.location.x - geo.size.height / 2) / travel
                    set(range.lowerBound + fraction * span)
                })
            }
            .frame(height: 28)
            .focusable(enabled)
            .focused($focused)
            .focusEffectDisabled()
            .overlay {
                if focused { Capsule().stroke(.tint, lineWidth: 2).padding(-2) }
            }
            .onKeyPress(.leftArrow) { set(value - step); return .handled }
            .onKeyPress(.rightArrow) { set(value + step); return .handled }
        }
        .opacity(enabled ? 1 : 0.46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            set(value + (direction == .increment ? step : -step))
        }
    }
}

enum ControlPage { case home, layout, service }

struct ControlCenterView: View {
    @ObservedObject var store: SettingsStore
    @State private var page: ControlPage = .home
    @State private var showUninstallConfirm = false
    @State private var showResetConfirm = false
    @State private var showRevertConfirm = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isSIPEnabled: Bool {
        if case .enabled = store.sipState { return true }
        return false
    }

    private var state: (String, Color) {
        if store.saveError != nil { return ("Save failed", .red) }
        if store.setupError != nil { return ("Setup failed", .red) }
        if !store.config.enabled { return ("Off", .secondary) }
        if isSIPEnabled {
            if case .active = store.status { return ("Active", .green) }
            return ("SIP enabled", .orange)
        }
        if !store.serviceState.isInstalled { return ("Setup required", .orange) }
        switch store.status {
        case .active: return ("Active", .green)
        case .notLoaded: return ("Inactive", .orange)
        case .menuBarNotRunning: return ("Unavailable", .orange)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            Group {
                switch page {
                case .home: home
                case .layout: layout
                case .service: service
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
        }
        .padding(14)
        .frame(width: 364, height: 472)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: page)
        .onChange(of: store.config.enabled) { _, on in store.handleEnabledChanged(on) }
        .onChange(of: store.config) { old, new in
            if old.enabled == new.enabled { store.scheduleSave() }
        }
        .alert("Reset settings?", isPresented: $showResetConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) { store.resetToDefaults() }
        }
        .alert("Uninstall background service?", isPresented: $showUninstallConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) { store.uninstallService() }
        } message: {
            Text("Restores the standard menu bar and MediaRemoteUIService, removes installed files, and keeps your saved preferences.")
        }
        .alert("Revert & unload LarpNotch?", isPresented: $showRevertConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Revert & Unload", role: .destructive) {
                store.revertAndUnload(removeStagedDylib: false)
            }
            if store.hasStagedTmpDylib {
                Button("Revert & Remove /tmp Dylib", role: .destructive) {
                    store.revertAndUnload(removeStagedDylib: true)
                }
            }
        } message: {
            Text(store.hasStagedTmpDylib
                 ? "Disables LarpNotch and restarts MenuBarAgent and MediaRemoteUIService. A staged dylib was also found in /tmp."
                 : "Disables LarpNotch and restarts MenuBarAgent and MediaRemoteUIService to restore standard macOS behavior.")
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            if page != .home {
                Button { page = .home } label: {
                    Image(systemName: "chevron.left").font(.body.bold()).frame(width: 29, height: 29).module(15)
                }
                .accessibilityLabel("Back")
                .buttonStyle(TileStyle())
                .keyboardShortcut("[", modifiers: .command)
            }
            Text(page == .home ? "LarpNotch" : page == .layout ? "Layout" : "Service")
                .font(.system(size: 17, weight: .semibold))
            if page == .home {
                HStack(spacing: 5) {
                    Circle().fill(state.1).frame(width: 7, height: 7)
                    Text(state.0).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 2)
            Toggle("Enable LarpNotch", isOn: $store.config.enabled)
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .help("Enable LarpNotch")
            Menu {
                Button("Reset to Defaults…") { showResetConfirm = true }
                    .disabled(store.config == .defaults)
                Button("Revert / Unload…") { showRevertConfirm = true }
                    .disabled(store.isReverting || store.isRunningSetup)
                Link("Explore LarpDot", destination: URL(string: "https://larpdot.luminescent.dev")!)
                Divider()
                Button("Quit LarpNotch") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis").font(.body.bold()).frame(width: 29, height: 29).module(15)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
        .frame(height: 32)
        .padding(.horizontal, 4)
    }

    private var home: some View {
        VStack(spacing: 10) {
            if isSIPEnabled {
                Button { page = .service } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text("SIP is enabled — disable in Recovery to activate.")
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .module(16)
                }
                .buttonStyle(TileStyle())
            }
            HStack(spacing: 10) {
                VStack(spacing: 0) {
                    QuickToggle(title: "Dock to Bezel", icon: "rectangle.topthird.inset.filled",
                                on: $store.config.squareTopCorners)
                    QuickToggle(title: "Float Bubbles", icon: "circle.grid.2x1.fill",
                                on: $store.config.floatingBubbles)
                        .disabled(!store.config.squareTopCorners)
                        .help("Keep secondary bubbles separate from the notch")
                    QuickToggle(title: "Match Radius", icon: "squareshape.dotted.squareshape",
                                on: $store.config.matchCornerRadius)
                        .disabled(!store.config.squareTopCorners)
                        .help("Match the top curves to the island’s corner radius")
                }
                .padding(5).frame(width: 174).module()
                VStack(spacing: 10) {
                    QuickToggle(title: "Bottom Corners", icon: "viewfinder", tint: .teal, tile: true,
                                on: $store.config.bottomCornersEnabled)
                    QuickToggle(title: "Siri & Spotlight", icon: "sparkle.magnifyingglass", tint: .purple,
                                tile: true, on: $store.spotlightSiriInNotch)
                        .help("Show Siri and Spotlight in the notch. Changing this restarts Siri.")
                }
            }
            .frame(height: isSIPEnabled ? 160 : 176)
            .disabled(!store.config.enabled)
            VStack(spacing: 11) {
                LevelControl(title: "Live Activity Width", icon: "waveform.path.ecg",
                             value: $store.config.expandedWidth, range: 300...550, step: 2)
                    .help("Applies to new expanded Live Activities")
                LevelControl(title: "Now Playing Width", icon: "music.note",
                             value: $store.config.nowPlayingWidth, range: 286...500, step: 2)
                    .help("Applies when the media service relaunches")
            }
            .padding(14).module().disabled(!store.config.enabled)
            HStack(spacing: 10) {
                navigation("Layout", icon: "slider.horizontal.3", to: .layout)
                navigation("Service", icon: "gearshape.fill", to: .service)
            }
        }
    }

    private func navigation(_ title: String, icon: String, to target: ControlPage) -> some View {
        Button { page = target } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(title).fontWeight(.medium)
                Spacer()
                if target == .service && needsAttention {
                    Circle().fill(.orange).frame(width: 7, height: 7).accessibilityLabel("Needs attention")
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity).module()
        }
        .buttonStyle(TileStyle())
    }

    private var needsAttention: Bool {
        if isSIPEnabled { return true }
        if case .running = store.serviceState { return store.setupError != nil || store.saveError != nil }
        return true
    }

    private func layoutSwitch(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).fontWeight(.medium)
            Spacer()
            Toggle(title, isOn: isOn).labelsHidden()
        }
    }

    private var layout: some View {
        VStack(spacing: 10) {
            VStack(spacing: 11) {
                LevelControl(title: "Horizontal Padding", icon: "arrow.left.and.right",
                             value: $store.config.paddingX, range: -20...20, step: 0.5)
                LevelControl(title: "Vertical Padding", icon: "arrow.up.and.down",
                             value: $store.config.paddingY, range: -20...20, step: 0.5)
                layoutSwitch("Force HUD Frame", isOn: $store.config.forceHUDFrame)
            }
            .padding(14).module()
            VStack(spacing: 11) {
                LevelControl(title: "Notch Ear Radius", icon: "smallcircle.filled.circle",
                             value: $store.config.earRadius, range: 0...48, step: 0.5,
                             overrideLabel: store.config.matchCornerRadius ? "Matched" : nil)
                    .disabled(!store.config.squareTopCorners || store.config.matchCornerRadius)
                    .help("Turn off Match Radius to set the radius here.")
                LevelControl(title: "Bottom Corner Radius", icon: "viewfinder",
                             value: $store.config.bottomCornerRadius, range: 0...48, step: 0.5,
                             overrideLabel: automaticRadius)
                    .disabled(!store.config.bottomCornersEnabled)
                layoutSwitch("Native Cursor Clamping", isOn: $store.config.bottomCornersNative)
                    .disabled(!store.config.bottomCornersEnabled)
                    .help("Keep the cursor inside the rounded corners")
                if store.config.bottomCornersEnabled && !store.windowServerHookStatus.isLoaded {
                    Text("Native clamping requires WindowServer support. See Service for details.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(14).module()
        }
        .toggleStyle(.switch).controlSize(.small)
        .disabled(!store.config.enabled)
    }

    private var automaticRadius: String? {
        guard store.config.bottomCornerRadius == 0 else { return nil }
        return store.detectedTopCornerRadius > 0.5
            ? String(format: "Auto (%.1f pt)", store.detectedTopCornerRadius) : "Auto"
    }

    private var service: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let error = store.saveError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).textSelection(.enabled).padding(14).module()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label("Background Service", systemImage: "gearshape.2.fill")
                        .font(.headline)
                    Text(serviceSubtitle)
                        .foregroundStyle(.secondary)
                    serviceButtons
                    if case .enabled = store.sipState {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("System Integrity Protection is enabled", systemImage: "info.circle.fill")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.orange)
                            Text("LarpNotch needs SIP disabled to attach to MenuBarAgent. Boot into macOS Recovery, run `csrutil disable` in Terminal, and restart.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let error = store.setupError {
                        Text(error).foregroundStyle(.red).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(15).module()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("MenuBarAgent", systemImage: "menubar.rectangle")
                            .font(.headline)
                        Spacer()
                        Group {
                            switch store.status {
                            case .active(let pid): Text("Active · PID \(pid)")
                            case .notLoaded: Text("Not loaded")
                            case .menuBarNotRunning: Text("Not running")
                            }
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Button(store.isRestarting ? "Restarting…" : "Restart MenuBarAgent") {
                            store.restartMenuBarAgent()
                        }
                        .disabled(store.isRestarting || store.isReverting || store.isRunningSetup)
                        Button(store.isReverting ? "Reverting…" : "Revert / Unload…") {
                            showRevertConfirm = true
                        }
                        .disabled(store.isRestarting || store.isReverting || store.isRunningSetup)
                    }
                }
                .padding(15).module()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("WindowServer", systemImage: "display")
                            .font(.headline)
                        Spacer()
                        Group {
                            switch store.windowServerHookStatus {
                            case .loaded(let pid): Text("Loaded · PID \(pid)")
                            case .notLoaded: Text("Not loaded")
                            }
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                    if !store.windowServerHookStatus.isLoaded {
                        Button("Copy Attach Command") { store.copyWindowServerAttachCommand() }
                    }
                }
                .padding(15).module()
                if store.saveError == nil, let message = store.statusMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var serviceSubtitle: String {
        switch store.serviceState {
        case .running(let pid): return "Running · PID \(pid)"
        case .updateAvailable: return "The app and installed service versions differ."
        case .stopped: return "Installed but stopped."
        case .notInstalled: return "Set up the service to keep LarpNotch running after login."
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

@MainActor
final class LarpNotchAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let popover = NSPopover()
    private var item: NSStatusItem?
    private var store: SettingsStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = status
        guard let button = status.button else { return }
        button.image = Self.icon()
        button.toolTip = "LarpNotch"
        button.setAccessibilityLabel("LarpNotch")
        button.target = self
        button.action = #selector(toggle)
        popover.delegate = self
        popover.behavior = .transient
        store = SettingsStore()
        show()
    }

    private static func icon() -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 17), flipped: false) { _ in
            NSColor.black.set()
            let outline = NSBezierPath(roundedRect: NSRect(x: 1.25, y: 2.25, width: 17.5, height: 12.5),
                                       xRadius: 2.9, yRadius: 2.9)
            outline.lineWidth = 1.5
            outline.stroke()
            NSBezierPath(roundedRect: NSRect(x: 6.25, y: 11.0, width: 7.5, height: 4.0),
                         xRadius: 1.7, yRadius: 1.7).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil) } else { show() }
    }

    private func show() {
        guard let button = item?.button, let store, !popover.isShown else { return }
        store.monitorWhileOpen(true)
        let host = NSHostingController(rootView: ControlCenterView(store: store))
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        store?.monitorWhileOpen(false)
        store?.flushPendingSave()
        popover.contentViewController = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.flushPendingSave()
    }
}
