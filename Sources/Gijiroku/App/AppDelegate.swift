import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var panel: ControlPanel?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = buildMenu()
        state.start()
        showPanel()
        if state.settings.providers.isEmpty || state.settings.outputDirectory == nil {
            showSettings()
        }
    }

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Gijiroku について", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item("設定…", #selector(showSettingsAction), ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Gijiroku を隠す", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Gijiroku を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu(appMenu, "Gijiroku"))

        let edit = NSMenu(title: "編集")
        edit.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu(edit, "編集"))

        let record = NSMenu(title: "録音")
        let toggle = item("録音の開始／停止", #selector(toggleRecording), "r")
        toggle.keyEquivalentModifierMask = [.command, .option]
        record.addItem(toggle)
        main.addItem(submenu(record, "録音"))

        let window = NSMenu(title: "ウインドウ")
        window.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        window.addItem(item("操作パネル", #selector(showPanelAction), "1"))
        window.addItem(item("推論開始ページ", #selector(showMainAction), "2"))
        main.addItem(submenu(window, "ウインドウ"))
        NSApp.windowsMenu = window
        return main
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func submenu(_ menu: NSMenu, _ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.submenu = menu
        return i
    }

    @objc private func showSettingsAction() { showSettings() }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "設定"
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(settings: state.settings, templates: state.templates))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Clicking the Dock icon opens the inference page.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: state.recorder.isRecording ? "録音を停止" : "録音を開始", action: #selector(toggleRecording), keyEquivalent: "")
        menu.addItem(withTitle: "操作パネルを表示", action: #selector(showPanelAction), keyEquivalent: "")
        menu.addItem(withTitle: "推論開始ページを表示", action: #selector(showMainAction), keyEquivalent: "")
        return menu
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.recorder.isRecording else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "録音中です"
        alert.informativeText = "録音を停止して保存してから終了しますか？"
        alert.addButton(withTitle: "停止して終了")
        alert.addButton(withTitle: "キャンセル")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task {
            await state.recorder.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc private func toggleRecording() { state.recorder.toggle() }
    @objc private func showPanelAction() { showPanel() }
    @objc private func showMainAction() { showMain() }

    func showPanel() {
        if panel == nil {
            let view = ControlPanelView(recorder: state.recorder, openMain: { [weak self] in self?.showMain() })
            panel = ControlPanel(rootView: view)
        }
        if panel?.isMiniaturized == true { panel?.deminiaturize(nil) }
        panel?.orderFrontRegardless()
    }

    func showMain() {
        if mainWindow == nil {
            let view = MainView(
                app: state,
                library: state.library,
                recorder: state.recorder,
                settings: state.settings,
                templates: state.templates,
                power: state.power,
                openSettings: { [weak self] in self?.showSettings() }
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Gijiroku"
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.setFrameAutosaveName("MainWindow")
            if !window.setFrameUsingName("MainWindow") { window.center() }
            mainWindow = window
        }
        if mainWindow?.isMiniaturized == true { mainWindow?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }
}

/// Floating panel at the top-left of the screen. Minimise (yellow) sends it to the Dock,
/// close (red) only hides it, zoom (green) is disabled.
final class ControlPanel: NSPanel {
    init<V: View>(rootView: V) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 120),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "Gijiroku"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        backgroundColor = .black
        standardWindowButton(.zoomButton)?.isEnabled = false

        let hosting = NSHostingView(rootView: rootView.padding(.top, 28))
        hosting.sizingOptions = [.preferredContentSize]
        contentView = hosting

        setFrameAutosaveName("ControlPanel")
        if !setFrameUsingName("ControlPanel") { placeTopLeft() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func placeTopLeft() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        layoutIfNeeded()
        let size = frame.size
        setFrameOrigin(NSPoint(x: visible.minX + 12, y: visible.maxY - size.height - 12))
    }
}
