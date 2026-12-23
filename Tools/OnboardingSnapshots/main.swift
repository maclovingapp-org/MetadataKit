import AppKit
import MaclovingOnboarding
import SwiftUI

// Renders every onboarding page to PNG in light and dark, offscreen: no window is shown, no app is
// activated, and the app itself (and ExifTool) never runs. For the owner's review before a release.
//   OnboardingSnapshots <icon.png> <output folder>

/// Draws controls as in the key window, so buttons and switches show their real colours.
final class KeyLookingWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let icon = NSImage(contentsOfFile: arguments[1]) else {
    FileHandle.standardError.write("usage: OnboardingSnapshots <icon.png> <output folder>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.applicationIconImage = icon
MaclovingOnboarding.previewAppName = "Metadata Kit"

let pages = OnboardingContent.pages()
for (index, page) in pages.enumerated() {
    for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let flow = OnboardingFlow(pages: pages, startAt: index)
        let window = KeyLookingWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                                      styleMask: [.titled, .closable, .fullSizeContentView],
                                      backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.appearance = NSAppearance(named: appearance)
        window.contentView = NSHostingView(rootView: MaclovingOnboardingView(flow: flow))
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        guard let frame = window.contentView?.superview else { continue }
        frame.layoutSubtreeIfNeeded()
        guard let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { continue }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let url = output.appendingPathComponent(String(format: "%02d-%@-%@.png", index + 1, page.id, label))
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        print(url.path)
    }
}
