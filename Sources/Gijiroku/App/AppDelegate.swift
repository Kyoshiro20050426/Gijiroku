import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var panel: ControlPanel?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = buildMenu()
        state.start()
        showPanel()
        if !state.settings.onboardingDone {
            showOnboarding()
        } else if state.settings.outputDirectory == nil {
            showSettings()
        }
    }

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("Gijiroku について"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(item(L("設定…"), #selector(showSettingsAction), ","))
        appMenu.addItem(item(L("はじめにのガイド…"), #selector(showOnboardingAction), ""))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Gijiroku を隠す"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: L("Gijiroku を終了"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu(appMenu, "Gijiroku"))

        let edit = NSMenu(title: L("編集"))
        edit.addItem(withTitle: L("取り消す"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("やり直す"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("カット"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("コピー"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("ペースト"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("すべてを選択"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu(edit, L("編集")))

        let record = NSMenu(title: L("録音"))
        let toggle = item(L("録音の開始／停止"), #selector(toggleRecording), "r")
        toggle.keyEquivalentModifierMask = [.command, .option]
        record.addItem(toggle)
        main.addItem(submenu(record, L("録音")))

        let window = NSMenu(title: L("ウインドウ"))
        window.addItem(withTitle: L("しまう"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: L("閉じる"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        window.addItem(item(L("操作パネル"), #selector(showPanelAction), "1"))
        window.addItem(item(L("推論開始ページ"), #selector(showMainAction), "2"))
        main.addItem(submenu(window, L("ウインドウ")))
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
    @objc private func showOnboardingAction() { showOnboarding() }

    func showOnboarding() {
        if onboardingWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Gijiroku"
            window.backgroundColor = .black
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: OnboardingView(settings: state.settings) { [weak self] in
                self?.onboardingWindow?.close()
            })
            window.center()
            onboardingWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = L("設定")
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
        menu.addItem(withTitle: state.recorder.isRecording ? L("録音を停止") : L("録音を開始"), action: #selector(toggleRecording), keyEquivalent: "")
        menu.addItem(withTitle: L("操作パネルを表示"), action: #selector(showPanelAction), keyEquivalent: "")
        menu.addItem(withTitle: L("推論開始ページを表示"), action: #selector(showMainAction), keyEquivalent: "")
        return menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.shutDown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state.recorder.isRecording else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L("録音中です")
        alert.informativeText = L("録音を停止して保存してから終了しますか？")
        alert.addButton(withTitle: L("停止して終了"))
        alert.addButton(withTitle: L("キャンセル"))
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
            let view = ControlPanelView(
                recorder: state.recorder,
                openMain: { [weak self] in self?.showMain() },
                resumeLast: { [weak self] in
                    guard let state = self?.state, let id = state.recorder.lastFinishedID else { return }
                    state.resumeRecording(id)
                }
            )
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
                openSettings: { [weak self] in self?.showSettings() },
                openPanel: { [weak self] in self?.showPanel() }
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

        contentView = FittingHostingView(rootView: AnyView(rootView.padding(.top, 28)))

        setFrameAutosaveName("ControlPanel")
        if !setFrameUsingName("ControlPanel") { placeTopLeft() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Grow or shrink to the content's height (e.g. when the timer row appears),
    /// keeping the top edge where it is.
    fileprivate func fitHeight(_ height: CGFloat) {
        let content = contentRect(forFrameRect: frame)
        guard abs(content.height - height) > 0.5 else { return }
        var rect = frameRect(forContentRect: NSRect(x: content.minX, y: content.maxY - height, width: content.width, height: height))
        rect.origin.y = frame.maxY - rect.height
        setFrame(rect, display: true)
    }

    private func placeTopLeft() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        layoutIfNeeded()
        let size = frame.size
        setFrameOrigin(NSPoint(x: visible.minX + 12, y: visible.maxY - size.height - 12))
    }
}

/// Hosting view that asks its panel to match the SwiftUI content's height.
private final class FittingHostingView: NSHostingView<AnyView> {
    override func layout() {
        super.layout()
        let height = fittingSize.height
        DispatchQueue.main.async { [weak self] in
            (self?.window as? ControlPanel)?.fitHeight(height)
        }
    }
}
