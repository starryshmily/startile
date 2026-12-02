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
    private var outsideClick: Any?
    private var screenObserver: NSObjectProtocol?
    private var appUseObserver: NSObjectProtocol?
    private var swipeMonitor: Any?
    private var titleClickMonitor: Any?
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
    private var resizeStart: (frame: CGRect, mouse: CGFloat)?
    private static let minimumHeight: CGFloat = 290

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.title = "Startile"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: TileHomeView(state: state) { [weak self] top, finished in
            self?.resizeEdge(top: top, finished: finished)
        })
        host.sizingOptions = []
        panel.contentView = host
        state.openSettings = { [weak self] in self?.showSettings() }
        state.openHelp = { [weak self] in self?.showHelp() }
        state.resizeWindow = { [weak self] in self?.fitWindow() }
        state.configureTrigger = { [weak self] in self?.registerTriggers() }
        state.close = { [weak self] in self?.hide() }

        // Keep standard keyboard commands for the key window without creating a status item.
        let commands = NSMenu()
        commands.addItem(withTitle: "关于 Startile", action: #selector(showAbout), keyEquivalent: "")
        commands.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        commands.addItem(withTitle: "退出 Startile", action: #selector(quit), keyEquivalent: "q")
        commands.items.forEach { $0.target = self }
        let appMenu = NSMenu()
        let menuItem = NSMenuItem()
        menuItem.submenu = commands
        appMenu.addItem(menuItem)
        NSApp.mainMenu = appMenu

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
        titleClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.handleTitleDoubleClick(event) ?? false }
            return consumed ? nil : event
        }
        shortcutRecorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let consumed = MainActor.assumeIsolated { self?.recordShortcut(event) ?? false }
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
        if !UserDefaults.standard.bool(forKey: "startile.launched") {
            UserDefaults.standard.set(true, forKey: "startile.launched")
            show()
        } else {
            state.scan()
        }
    }

    private func recordShortcut(_ event: NSEvent) -> Bool {
        guard state.recordingShortcut, let preferences, event.window === preferences else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if Int(event.keyCode) == kVK_Escape, modifiers.isEmpty {
            state.recordingShortcut = false
        } else if let shortcut = ShortcutBinding(event: event) {
            state.shortcut = shortcut
            state.recordingShortcut = false
        } else {
            state.shortcutRecordingHint = "请加修饰键，或按 F 键"
        }
        return true
    }

    private func handleTitleDoubleClick(_ event: NSEvent) -> Bool {
        guard event.window === panel, event.clickCount == 2, !cornerInFlight, state.pageSlide == nil,
              NSApp.modalWindow == nil, let host = panel.contentView else { return false }
        let p = host.convert(event.locationInWindow, from: nil)
        let point = CGPoint(x: p.x, y: host.isFlipped ? p.y : host.bounds.height - p.y)
        guard let id = state.groupTitleAt?(point), state.board.groups.contains(where: { $0.id == id }) else { return false }
        state.renameRequest = id
        return true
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
        if state.shortcutEnabled && !state.recordingShortcut {
            hotkey = HotKey(keyCode: state.shortcut.keyCode, modifiers: state.shortcut.modifiers) { [weak self] in self?.toggle() }
        }
        state.shortcutInUse = state.shortcutEnabled && !state.recordingShortcut && hotkey == nil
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

    private var shouldAnimate: Bool {
        state.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func show() {
        state.scan()
        if wantsPanel {
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let comingFromHidden = !panel.isVisible
        transitionID = UUID()
        wantsPanel = true
        let mouse = NSEvent.mouseLocation
        windowScreen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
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
                    self.fitWindow()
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
        guard wantsPanel else { return }
        wantsPanel = false
        transitionID = UUID()
        let current = transitionID
        panel.ignoresMouseEvents = true
        if let outsideClick { NSEvent.removeMonitor(outsideClick); self.outsideClick = nil }
        if shouldAnimate, state.revealProgress > 0 {
            cornerInFlight = true
            fitWindow(force: true)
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
        state.revealInsets = .init()
        state.revealScreenOffset = .zero
        state.query = ""
        state.editing = false
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === preferences {
            state.library.deepRevealed = false
            state.recordingShortcut = false
        }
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
        guard (force || panel.isVisible), let screen = windowScreen else { return }
        let available = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        // Use logical display size for the automatic styling preset.
        let radius = min(28, max(18, Int((screen.frame.width / 64).rounded())))
        if state.screenCornerRadius != radius { state.screenCornerRadius = radius }
        let sidebar = state.options.sidebarVisible || !state.query.isEmpty ? CGFloat(state.sidebarWidth) + TileHomeView.sidebarDividerWidth : 0
        let footprint = state.board.referenceWidth(options: state.options)
        let minimumBoard: CGFloat = 165
        let width = min(available.width, max(360, sidebar + max(minimumBoard, footprint) + TileHomeView.padding * 2))
        let defaults = UserDefaults.standard
        let topInset = defaults.object(forKey: "startile.panelTop") as? Double ?? Double(available.height * 0.13)
        let bottomInset = defaults.double(forKey: "startile.panelBottom")
        let minimum = min(Self.minimumHeight, available.height)
        let bottom = available.minY + min(max(0, bottomInset), available.height - minimum)
        let top = max(bottom + minimum, available.maxY - min(max(0, topInset), available.height))
        let left = cornerInFlight ? max(0, available.minX - screen.frame.minX) : 0
        let below = cornerInFlight ? max(0, bottom - screen.frame.minY) : 0
        state.revealInsets = .init(leading: left, bottom: below)
        state.revealScreenOffset = CGSize(width: -left, height: below)
        panel.setFrame(CGRect(x: available.minX - left, y: bottom - below, width: width + left,
                              height: top - bottom + below), display: true)
    }

    private func resizeEdge(top: Bool, finished: Bool) {
        guard let available = windowScreen?.visibleFrame.insetBy(dx: 12, dy: 12) else { return }
        let mouse = NSEvent.mouseLocation.y
        if resizeStart == nil { resizeStart = (panel.frame, mouse) }
        guard let start = resizeStart else { return }
        let minimum = min(Self.minimumHeight, available.height)
        let offset = mouse - start.mouse
        let bottom = top ? start.frame.minY : min(start.frame.maxY - minimum, max(available.minY, start.frame.minY + offset))
        let ceiling = top ? max(start.frame.minY + minimum, min(available.maxY, start.frame.maxY + offset)) : start.frame.maxY
        panel.setFrame(CGRect(x: panel.frame.minX, y: bottom, width: panel.frame.width, height: ceiling - bottom), display: true)
        if finished {
            resizeStart = nil
            UserDefaults.standard.set(Double(available.maxY - ceiling), forKey: "startile.panelTop")
            UserDefaults.standard.set(Double(bottom - available.minY), forKey: "startile.panelBottom")
        }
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
