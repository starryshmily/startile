import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class StartileApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = LauncherState()
    private let panel = LauncherPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
    private var preferences: NSWindow?
    private var helpWindow: NSWindow?
    private var hotkey: HotKey?
    private var searchHotkey: HotKey?
    private var statusItem: NSStatusItem?
    private var restarting = false
    private var outsideClick: Any?
    private var screenObserver: NSObjectProtocol?
    private var appUseObserver: NSObjectProtocol?
    private var swipeMonitor: Any?
    private var renameClickMonitor: Any?
    private var shortcutRecorderMonitor: Any?
    private var swipeDistance: CGFloat = 0
    private enum SwipeAxis { case undecided, horizontal, vertical }
    private var swipeAxis = SwipeAxis.undecided
    private var swipeVerticalDistance: CGFloat = 0
    private var ignoresHorizontalMomentum = false
    private var wheelTime: TimeInterval = 0
    private var cornerInFlight = false
    private lazy var cornerWatcher = HotCornerWatcher { [weak self] in self?.toggle() }
    private var windowScreen: NSScreen?
    private var wantsPanel = false
    private var transitionID = UUID()
    private var heightBeforePreview: PanelHeightDraft?
    private static let minimumHeight: CGFloat = 290

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.title = "Startile"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: TileHomeView(state: state))
        host.sizingOptions = []
        panel.contentView = host
        state.openSettings = { [weak self] in self?.showSettings() }
        state.openHelp = { [weak self] in self?.showHelp() }
        state.beginHeightPreview = { [weak self] in self?.beginHeightPreview() }
        state.resizeWindow = { [weak self] in self?.fitWindow() }
        state.configureTrigger = { [weak self] in self?.registerTriggers() }
        state.configureMenuBar = { [weak self] in self?.configureMenuBar() }
        state.close = { [weak self] in self?.hide() }

        // Keep keyboard commands available independently of the menu bar icon.
        let commands = NSMenu()
        commands.addItem(withTitle: "关于 Startile", action: #selector(showAbout), keyEquivalent: "")
        commands.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        commands.addItem(withTitle: "撤销布局操作", action: #selector(undoLayout), keyEquivalent: "z")
        commands.addItem(withTitle: "退出 Startile", action: #selector(quit), keyEquivalent: "q")
        commands.items.forEach { $0.target = self }
        let appMenu = NSMenu()
        let menuItem = NSMenuItem()
        menuItem.submenu = commands
        appMenu.addItem(menuItem)
        NSApp.mainMenu = appMenu
        configureMenuBar()

        state.library.startClock()
        state.watchInstallations()
        appUseObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier
                else { return }
                self?.state.library.record(id)
            }
        }
        registerTriggers()
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handleSwipe(event) ?? false }
            return consumed ? nil : event
        }
        renameClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let accepted = MainActor.assumeIsolated { self?.finishGroupRenameOutside(event) ?? true }
            return accepted ? event : nil
        }
        shortcutRecorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.recordShortcut(event) || self.submitGroupRename(event) || self.navigateSearch(event)
            }
            return consumed ? nil : event
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return }
                self.windowScreen = self.panel.screen ?? NSScreen.main
                self.fitWindow()
            }
        }
        show()
    }

    private func recordShortcut(_ event: NSEvent) -> Bool {
        guard let target = state.recordingShortcut, let preferences, event.window === preferences else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if Int(event.keyCode) == kVK_Escape, modifiers.isEmpty {
            state.recordingShortcut = nil
        } else if let shortcut = ShortcutBinding(event: event) {
            let other = target == .panel ? state.searchShortcut : state.shortcut
            if other?.keyCode == shortcut.keyCode && other?.modifiers == shortcut.modifiers {
                state.shortcutRecordingHint = "与另一项快捷键重复，请换一个"
            } else {
                if target == .panel { state.shortcut = shortcut }
                else { state.searchShortcut = shortcut }
                state.recordingShortcut = nil
            }
        } else {
            state.shortcutRecordingHint = "请加修饰键，或按 F 键"
        }
        return true
    }

    private func finishGroupRenameOutside(_ event: NSEvent) -> Bool {
        guard event.window === panel, let host = panel.contentView else {
            return state.finishGroupRenameOutside?(nil) ?? true
        }
        let p = host.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: p.x, y: host.isFlipped ? p.y : host.bounds.height - p.y)
        return state.finishGroupRenameOutside?(point) ?? true
    }

    private func submitGroupRename(_ event: NSEvent) -> Bool {
        guard event.window === panel,
              event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter else { return false }
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() {
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let self, let editor, self.panel.firstResponder === editor, !editor.hasMarkedText() else { return }
                _ = self.state.submitGroupRename?(true)
            }
            return false
        }
        return state.submitGroupRename?(false) ?? false
    }

    private func handleSwipe(_ event: NSEvent) -> Bool {
        guard event.window === panel, state.board.pageCount > 1, state.canPageSwipe?() != false else { return false }

        if !event.momentumPhase.isEmpty { return ignoresHorizontalMomentum }
        let phase = event.phase
        let shifted = event.modifierFlags.contains(.shift)
        let x = shifted && event.scrollingDeltaX == 0 ? event.scrollingDeltaY : event.scrollingDeltaX
        let y: CGFloat = shifted ? 0 : event.scrollingDeltaY

        if !event.hasPreciseScrollingDeltas || phase.isEmpty {
            guard abs(x) > abs(y) * 1.35, x != 0 else { return false }
            if event.timestamp - wheelTime >= 0.26 {
                wheelTime = event.timestamp
                state.selectPage(state.board.pageIndex + (x > 0 ? -1 : 1))
            }
            return true
        }

        if phase.contains(.began) || phase.contains(.mayBegin) {
            resetSwipe()
            ignoresHorizontalMomentum = false
        }
        if phase.contains(.cancelled) || phase.contains(.ended) {
            let consumed = swipeAxis == .horizontal
            if consumed {
                state.endPageSwipe(cancelled: phase.contains(.cancelled))
                ignoresHorizontalMomentum = true
            }
            resetSwipe()
            return consumed
        }
        if swipeAxis == .vertical { return false }
        swipeDistance += x
        if swipeAxis == .undecided {
            swipeVerticalDistance += abs(y)
            if max(abs(swipeDistance), swipeVerticalDistance) < 5 { return false }
            swipeAxis = abs(swipeDistance) > swipeVerticalDistance * 1.35 ? .horizontal : .vertical
        }
        guard swipeAxis == .horizontal else { return false }
        state.followPageSwipe(distance: swipeDistance)
        return true
    }

    private func resetSwipe() {
        swipeAxis = .undecided
        swipeDistance = 0
        swipeVerticalDistance = 0
    }

    private func registerTriggers() {
        cornerWatcher.region = state.region
        cornerWatcher.corner = state.corner
        hotkey = nil
        searchHotkey = nil
        let recording = state.recordingShortcut != nil
        if state.shortcutEnabled, !recording, let shortcut = state.shortcut {
            hotkey = HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in self?.toggle() }
        }
        state.shortcutInUse = state.shortcutEnabled && state.shortcut != nil && !recording && hotkey == nil
        if !recording, let shortcut = state.searchShortcut {
            searchHotkey = HotKey(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) { [weak self] in
                guard let self, NSApp.modalWindow == nil else { return }
                self.show(focusSearch: true)
            }
        }
        state.searchShortcutInUse = state.searchShortcut != nil && !recording && searchHotkey == nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    func application(_ app: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "startile" {
            switch url.host?.lowercased() {
            case "open": show()
            case "close": hide()
            case "toggle": toggle()
            case "settings": showSettings()
            case "help": showHelp()
            case "about": showAbout()
            default: break
            }
        }
    }

    @objc private func toggle() {
        guard NSApp.modalWindow == nil else { return }
        wantsPanel ? hide() : show()
    }
    @objc private func quit() { NSApp.terminate(nil) }

    private func configureMenuBar() {
        if !state.showMenuBarIcon {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = NSImage(systemSymbolName: "square.grid.2x2.fill", accessibilityDescription: "Startile")
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "Startile"

        let menu = NSMenu(title: "Startile")
        menu.addItem(withTitle: "打开 Startile", action: #selector(showFromMenuBar), keyEquivalent: "")
        menu.addItem(withTitle: "搜索应用", action: #selector(searchFromMenuBar), keyEquivalent: "")
        menu.addItem(withTitle: "打开设置…", action: #selector(showSettings), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "重启 Startile", action: #selector(restartFromMenuBar), keyEquivalent: "")
        menu.addItem(withTitle: "退出 Startile", action: #selector(quit), keyEquivalent: "")
        menu.items.filter { !$0.isSeparatorItem }.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    @objc private func showFromMenuBar() { show() }

    @objc private func searchFromMenuBar() { show(focusSearch: true) }

    @objc private func restartFromMenuBar() {
        guard !restarting, NSApp.modalWindow == nil else { return }
        restarting = true
        saveHeightPreview()
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait for this instance to release its global shortcuts before launching the next.
        relaunch.arguments = ["-c", """
            for attempt in $(/usr/bin/seq 1 100); do
                if ! kill -0 "$1" 2>/dev/null; then
                    exec /usr/bin/open -n "$2"
                fi
                /bin/sleep 0.1
            done
            """, "startile-restart", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path]
        do {
            try relaunch.run()
            NSApp.terminate(nil)
        } catch {
            restarting = false
            show()
            state.error = "无法重新打开 Startile。\(error.localizedDescription)"
        }
    }

    @objc private func undoLayout() {
        guard NSApp.modalWindow == nil, let window = NSApp.keyWindow else { return }
        if let editor = window.firstResponder as? NSTextView, editor.isEditable {
            if editor.undoManager?.canUndo == true, window !== panel || !state.searchIsFocused || !state.query.isEmpty {
                editor.undoManager?.undo()
                return
            }
            if window !== panel || !state.searchIsFocused { return }
        }
        if window === panel { state.undoBoardLayout() }
    }

    private func navigateSearch(_ event: NSEvent) -> Bool {
        guard event.window === panel, NSApp.modalWindow == nil,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        switch Int(event.keyCode) {
        case kVK_UpArrow: return state.navigateSearch(by: -1)
        case kVK_DownArrow: return state.navigateSearch(by: 1)
        default: return false
        }
    }

    private var shouldAnimate: Bool {
        state.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func show(focusSearch: Bool = false) {
        state.scan()
        if wantsPanel {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            if focusSearch { state.focusRequest = UUID() }
            return
        }
        let comingFromHidden = !panel.isVisible
        transitionID = UUID()
        wantsPanel = true
        if comingFromHidden || windowScreen == nil {
            let mouse = NSEvent.mouseLocation
            windowScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        }
        let animated = shouldAnimate
        cornerInFlight = animated
        fitWindow(force: true)
        if comingFromHidden {
            state.revealCorner = .bottomLeft
            state.revealProgress = animated ? 0 : 1
        }
        panel.ignoresMouseEvents = animated
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        state.focusRequest = UUID()
        if animated {
            // Give the newly ordered window a turn to lay out its collapsed state.
            let current = transitionID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.wantsPanel, self.transitionID == current else { return }
                withAnimation(.timingCurve(0.28, 0.75, 0.34, 1, duration: 0.47)) {
                    self.state.revealProgress = 1
                } completion: { [weak self] in
                    guard let self, self.wantsPanel, self.transitionID == current else { return }
                    self.cornerInFlight = false
                    self.panel.ignoresMouseEvents = false
                }
            }
        } else {
            state.revealProgress = 1
        }
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, NSApp.modalWindow == nil else { return }
                    self.hide()
                }
            }
        }
    }

    private func hide() {
        guard wantsPanel, state.finishGroupRenameOutside?(nil) != false else { return }
        wantsPanel = false
        transitionID = UUID()
        let current = transitionID
        panel.ignoresMouseEvents = true
        if let outsideClick { NSEvent.removeMonitor(outsideClick); self.outsideClick = nil }
        if shouldAnimate, state.revealProgress > 0 {
            cornerInFlight = true
            withAnimation(.timingCurve(0.36, 0.02, 0.79, 0.32, duration: 0.32)) {
                state.revealProgress = 0
            } completion: { [weak self] in
                self?.finishHiding(current)
            }
        } else {
            state.revealProgress = 0
            finishHiding(current)
        }
    }

    private func finishHiding(_ id: UUID) {
        guard transitionID == id, !wantsPanel else { return }
        panel.orderOut(nil)
        state.cancelPageMotion()
        resetSwipe()
        ignoresHorizontalMomentum = false
        cornerInFlight = false
        state.query = ""
        state.editing = false
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === preferences {
            saveHeightPreview()
            state.library.deepRevealed = false
            state.recordingShortcut = nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        saveHeightPreview()
    }

    @objc private func showAbout() {
        state.settingsCategory = .about
        showSettings()
    }

    @objc private func showSettings() {
        if preferences == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 736, height: 640),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Startile 设置"
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.contentView = NSHostingView(rootView: SettingsView(state: state))
            window.center()
            preferences = window
        }
        NSApp.activate()
        preferences?.makeKeyAndOrderFront(nil)
    }

    private func showHelp() {
        if helpWindow == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 730, height: 610),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Startile 帮助"
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.contentView = NSHostingView(rootView: HelpView())
            window.center()
            helpWindow = window
        }
        NSApp.activate()
        helpWindow?.makeKeyAndOrderFront(nil)
    }

    private func fitWindow(force: Bool = false) {
        guard (force || (wantsPanel && panel.isVisible)), let screen = windowScreen else { return }
        let available = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        // Use logical display size for the automatic styling preset.
        let radius = min(28, max(18, Int((screen.frame.width / 64).rounded())))
        if state.screenCornerRadius != radius { state.screenCornerRadius = radius }
        let sidebar = state.options.sidebarVisible || !state.query.isEmpty ? CGFloat(state.sidebarWidth) + TileHomeView.sidebarDividerWidth : 0
        let footprint = state.board.referenceWidth(options: state.options)
        let minimumBoard: CGFloat = 165
        let width = min(available.width, max(360, sidebar + max(minimumBoard, footprint) + TileHomeView.padding * 2))
        let insets = state.panelHeightDraft ?? heightDraft(for: available)
        let minimum = min(Self.minimumHeight, available.height)
        let bottom = available.minY + min(CGFloat(insets.bottom), available.height - minimum)
        let top = max(bottom + minimum, available.maxY - CGFloat(insets.top))
        // Keep the transparent space to the screen corner in the window for its
        // entire visible lifetime. Resizing it at either animation boundary
        // would temporarily put the SwiftUI layout and window frame out of sync.
        let left = max(0, available.minX - screen.frame.minX)
        let below = max(0, bottom - screen.frame.minY)
        let revealOffset = CGSize(width: -left, height: below)
        if state.revealScreenOffset != revealOffset {
            state.revealInsets = .init(leading: left, bottom: below)
            state.revealScreenOffset = revealOffset
        }
        let frame = CGRect(x: available.minX - left, y: bottom - below, width: width + left,
                           height: top - bottom + below)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func heightDraft(for available: CGRect) -> PanelHeightDraft {
        let maximum = max(0, Int(available.height - Self.minimumHeight))
        let defaultTop = min(maximum, Int((available.height * 0.13).rounded()))
        let defaults = UserDefaults.standard
        let bottom = min(maximum, max(0, defaults.integer(forKey: "startile.panelBottom")))
        let top = defaults.object(forKey: "startile.panelTop") == nil ? defaultTop : defaults.integer(forKey: "startile.panelTop")
        return PanelHeightDraft(top: min(maximum - bottom, max(0, top)), bottom: bottom,
                                maximumInset: maximum, defaultTop: defaultTop)
    }

    private func beginHeightPreview() {
        if !wantsPanel { show() }
        guard let available = windowScreen?.visibleFrame.insetBy(dx: 12, dy: 12) else { return }
        if state.panelHeightDraft == nil {
            let draft = heightDraft(for: available)
            heightBeforePreview = draft
            state.panelHeightDraft = draft
        }
        if let preferences {
            panel.order(.below, relativeTo: preferences.windowNumber)
            preferences.makeKeyAndOrderFront(nil)
        }
    }

    private func saveHeightPreview() {
        guard let draft = state.panelHeightDraft, let previous = heightBeforePreview else { return }
        if draft.top != previous.top { UserDefaults.standard.set(draft.top, forKey: "startile.panelTop") }
        if draft.bottom != previous.bottom { UserDefaults.standard.set(draft.bottom, forKey: "startile.panelBottom") }
        heightBeforePreview = nil
        state.panelHeightDraft = nil
    }
}

let args = CommandLine.arguments
if args.count == 3, args[1] == "--write-icon" {
    do { try AppIcon.write(to: URL(fileURLWithPath: args[2])) }
    catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = StartileApp()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
