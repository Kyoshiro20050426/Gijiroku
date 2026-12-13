import AppKit

// Plain AppKit lifecycle: every window (control panel, inference page, settings) is created
// by AppDelegate, so nothing opens on its own at launch.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
