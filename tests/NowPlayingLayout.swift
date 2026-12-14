import AppKit
import SwiftUI
import OSLog

// Offscreen experiment. A fixed-width SwiftUI stack sits inside the scene.
// Represent the cover with an NSView so we can measure its actual position.
private struct Cover: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
private func measure(content: CGFloat, scene: CGFloat) -> CGFloat {
    let cover = NSView()
    let root = HStack(spacing: 0) {
        Cover(view: cover).frame(width: 55, height: 55)
        Spacer(minLength: 0)
    }
    .padding(.horizontal, 16)
    .frame(width: content)
    .frame(width: scene)
    let host = NSHostingView(rootView: root)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: scene, height: 100),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    precondition(cover.isDescendant(of: host), "Artwork did not mount")
    let rect = cover.convert(cover.bounds, to: host)
    precondition(abs(rect.width - 55) < 0.51)
    return (host.bounds.width - 208) / 2 - rect.maxX
}

@main
struct NowPlayingLayout {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let log = OSLog(subsystem: "com.local.larpnotch", category: "LayoutTest")
        let target = NILaunchConfig(log).nowPlayingWidth
        if let expected = CommandLine.arguments.dropFirst().first {
            precondition(Double(expected) == Double(target), "Unexpected configured width")
        }
        let original = measure(content: 286, scene: 286)
        let wrapper = measure(content: 286, scene: target)
        let adjusted = measure(content: target, scene: target)
        print("Layout fixture at \(target) pt. Artwork clearance in points, original \(original), outer only \(wrapper), inner and outer \(adjusted)")
        precondition(abs(original + 32) <= 0.51 && abs(original - wrapper) <= 0.51)
        precondition(abs(adjusted - ((target - 208) / 2 - 71)) <= 0.51)
        os_log("Offscreen SwiftUI fixture width %.1f -> %.1f pt, artwork clearance %.1f pt",
               log: log, type: .default, 286.0, Double(target), Double(adjusted))
    }
}
