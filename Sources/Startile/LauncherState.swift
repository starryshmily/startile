import AppKit
import Observation
import SwiftUI

enum PanelBackground: String, CaseIterable {
    case frosted, glass
    var title: String { self == .frosted ? "磨砂" : "液态玻璃" }
    var defaultIntensity: Double { self == .frosted ? 0.64 : 0.55 }
}

struct PanelHeightDraft {
    var top: Int
    var bottom: Int
    let maximumInset: Int
    let defaultTop: Int

    var heightRangeForTop: ClosedRange<Int> { 0...max(0, maximumInset - bottom) }
    var heightRangeForBottom: ClosedRange<Int> { 0...max(0, maximumInset - top) }
}

@MainActor @Observable
final class LauncherState {
    let board = TileBoard()
    let library = AppLibrary()
    let tileCatalog = TileCatalog()
    private(set) var apps: [AppItem] = []
    var options: BoardOptions {
        didSet {
            board.allowsDuplicateApps = options.allowsDuplicateApps
            if options.allowsDuplicateGroupNames != oldValue.allowsDuplicateGroupNames {
                board.allowsDuplicateGroupNames = options.allowsDuplicateGroupNames
            }
            save(options, "startile.options")
            if !options.hasSameLayoutGeometry(as: oldValue) { resizeWindow?() }
        }
    }
    var corner: HotCorner { didSet { defaults.set(corner.rawValue, forKey: "hotCorner"); configureTrigger?() } }
    var region: TriggerRegion { didSet { save(region, "triggerRegion"); configureTrigger?() } }
    var shortcutEnabled: Bool { didSet { defaults.set(shortcutEnabled, forKey: "startile.shortcut"); configureTrigger?() } }
    var shortcutInUse = false
    var showMenuBarIcon = UserDefaults.standard.bool(forKey: "startile.showMenuBarIcon") {
        didSet {
            defaults.set(showMenuBarIcon, forKey: "startile.showMenuBarIcon")
            configureMenuBar?()
        }
    }
    var searchShortcutInUse = false
    var shortcut: ShortcutBinding? {
        didSet {
            if let shortcut { save(shortcut, "startile.shortcutBinding") }
            else { defaults.removeObject(forKey: "startile.shortcutBinding") }
            configureTrigger?()
        }
    }
    var searchShortcut: ShortcutBinding? {
        didSet {
            if let searchShortcut { save(searchShortcut, "startile.searchShortcut") }
            else { defaults.removeObject(forKey: "startile.searchShortcut") }
            configureTrigger?()
        }
    }
    enum ShortcutTarget: Equatable { case panel, search }
    var recordingShortcut: ShortcutTarget? {
        didSet {
            shortcutRecordingHint = "请按下快捷键…"
            configureTrigger?()
        }
    }
    var shortcutRecordingHint = "请按下快捷键…"

    private var frostedIntensity = UserDefaults.standard.object(forKey: "startile.frostedIntensity") as? Double ?? PanelBackground.frosted.defaultIntensity {
        didSet { defaults.set(frostedIntensity, forKey: "startile.frostedIntensity") }
    }
    private var glassIntensity = UserDefaults.standard.object(forKey: "startile.glassIntensity") as? Double ?? PanelBackground.glass.defaultIntensity {
        didSet { defaults.set(glassIntensity, forKey: "startile.glassIntensity") }
    }
    var materialIntensity: Double {
        get { min(1, max(0, background == .glass ? glassIntensity : frostedIntensity)) }
        set {
            if background == .glass { glassIntensity = newValue }
            else { frostedIntensity = newValue }
        }
    }
    var animate = UserDefaults.standard.object(forKey: "startile.animate") as? Bool ?? true {
        didSet { defaults.set(animate, forKey: "startile.animate") }
    }
    var revealProgress: CGFloat = 0
    var revealScreenOffset: CGSize = .zero
    var revealInsets = EdgeOffsets()

    struct EdgeOffsets {
        var leading: CGFloat = 0
        var bottom: CGFloat = 0
    }
    var revealCorner: HotCorner = .bottomLeft
    var query = "" {
        didSet { if oldValue != query { searchSelection = nil } }
    }
    var searchSelection: String?
    var layoutUndoRevision = 0
    @ObservationIgnored var searchIsFocused = false
    var editing = false { didSet { resizeWindow?() } }
    var background = PanelBackground(rawValue: UserDefaults.standard.string(forKey: "startile.background") ?? "") ?? .frosted {
        didSet { defaults.set(background.rawValue, forKey: "startile.background") }
    }
    var screenCornerRadius = 22
    private var customCornerRadius = UserDefaults.standard.object(forKey: "startile.cornerRadius") as? Int {
        didSet { defaults.set(customCornerRadius, forKey: "startile.cornerRadius") }
    }
    var panelCornerRadius: Int {
        get { min(56, max(0, customCornerRadius ?? screenCornerRadius)) }
        set { customCornerRadius = newValue }
    }
    var usesCustomCornerRadius: Bool { customCornerRadius != nil }
    func useScreenCornerRadius() { customCornerRadius = nil }

    @ObservationIgnored var finishGroupRenameOutside: ((CGPoint?) -> Bool)?
    @ObservationIgnored var submitGroupRename: ((_ onlyIfDuplicate: Bool) -> Bool)?
    @ObservationIgnored var canPageSwipe: (() -> Bool)?
    @ObservationIgnored var openSettings: (() -> Void)?
    @ObservationIgnored var openHelp: (() -> Void)?
    @ObservationIgnored var beginHeightPreview: (() -> Void)?
    var panelHeightDraft: PanelHeightDraft?
    var settingsCategory = SettingsView.Category.appearance
    var error: String?
    private var lockedNoticePage: UUID?
    var showsLockNotice: Bool { lockedNoticePage == board.pageID && board.locked }
    var focusRequest = UUID()

    @ObservationIgnored var resizeWindow: (() -> Void)?
    @ObservationIgnored var configureTrigger: (() -> Void)?
    @ObservationIgnored var configureMenuBar: (() -> Void)?
    @ObservationIgnored var close: (() -> Void)?
    @ObservationIgnored private var lastScan = Date.distantPast
    @ObservationIgnored private var scanning = false
    @ObservationIgnored private var pendingScan: ScanReason?
    @ObservationIgnored private var installationScan: Task<Void, Never>?
    @ObservationIgnored private var installationMonitors: [DispatchSourceFileSystemObject] = []
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var folderPreviewIcons: [String: NSImage] = [:]
    @ObservationIgnored private var smallTileIcons: [String: NSImage] = [:]
    @ObservationIgnored private var tileArtwork: [String: TileIconArtwork] = [:]
    @ObservationIgnored private var unavailableTileArtwork: Set<String> = []
    private var appIconRevision = false
    @ObservationIgnored private let defaults = UserDefaults.standard

    init() {
        let d = UserDefaults.standard
        let stored = Self.load(BoardOptions.self, key: "startile.options")
        if let stored, stored.isValid {
            options = stored
        } else {
            let width = d.object(forKey: "tileSidebarWidth") as? Double ?? 236
            options = BoardOptions(sidebarVisible: d.object(forKey: "showTileSidebar") as? Bool ?? true,
                                   sidebarWidth: width.isFinite ? Int(min(340, max(160, width))) : 236)
        }
        corner = HotCorner(rawValue: d.string(forKey: "hotCorner") ?? "") ?? .bottomLeft
        region = Self.load(TriggerRegion.self, key: "triggerRegion") ?? TriggerRegion()
        shortcut = Self.load(ShortcutBinding.self, key: "startile.shortcutBinding")
        searchShortcut = Self.load(ShortcutBinding.self, key: "startile.searchShortcut")
        shortcutEnabled = d.object(forKey: "startile.shortcut") as? Bool ?? true
        board.allowsDuplicateApps = options.allowsDuplicateApps
        board.allowsDuplicateGroupNames = options.allowsDuplicateGroupNames
    }

    deinit {
        installationScan?.cancel()
        installationMonitors.forEach { $0.cancel() }
    }

    private var liveSidebarWidth: Int?
    var sidebarWidth: Int { liveSidebarWidth ?? options.sidebarWidth }

    func resizeSidebar(to width: Int, commit: Bool) {
        let width = min(340, max(160, width))
        if commit {
            liveSidebarWidth = nil
            if options.sidebarWidth != width { options.sidebarWidth = width }
            else { resizeWindow?() }
        } else if sidebarWidth != width {
            liveSidebarWidth = width
            resizeWindow?()
        }
    }

    var shownApps: [AppItem] { library.visible(apps, search: query) }

    func navigateSearch(by step: Int) -> Bool {
        guard searchIsFocused, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let results = shownApps
        guard !results.isEmpty else { return false }
        let index = results.firstIndex { $0.id == searchSelection }
        let next = index.map { min(results.count - 1, max(0, $0 + step)) } ?? (step > 0 ? 0 : results.count - 1)
        searchSelection = results[next].id
        return true
    }

    func openSearchResult() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let results = shownApps
        if let app = results.first(where: { $0.id == searchSelection }) ?? results.first { launch(app) }
    }

    func undoBoardLayout() {
        guard requireUnlocked() else { return }
        cancelPageMotion()
        if board.undoLayout() {
            layoutUndoRevision += 1
            resizeWindow?()
        }
    }

    var groups: [GroupPlacement] { board.placements(options: options) }

    @discardableResult
    func requireUnlocked() -> Bool {
        guard board.locked else { lockedNoticePage = nil; return true }
        lockedNoticePage = board.pageID
        return false
    }

    func dismissNotice() {
        lockedNoticePage = nil
        error = nil
    }

    var pageSlide: PageSlide?
    @ObservationIgnored var pageViewportWidth: CGFloat = 0
    @ObservationIgnored private var settlingPage = false
    @ObservationIgnored private var pendingPage: Int?
    @ObservationIgnored private var pageAnimationID = UUID()

    func selectPage(_ index: Int) {
        guard index != board.pageIndex, (0..<board.pageCount).contains(index) else { return }
        if settlingPage { pendingPage = index; return }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, pageViewportWidth > 0 else {
            commitPage(index)
            return
        }
        pageSlide = PageSlide(from: board.pageIndex, to: index)
        settlingPage = true
        let id = UUID()
        pageAnimationID = id
        Task { @MainActor [weak self] in
            // Mount the incoming page offscreen before animating its position.
            try? await Task.sleep(for: .milliseconds(17))
            guard let self, self.pageAnimationID == id else { return }
            self.settlePage(advance: true)
        }
    }

    func followPageSwipe(distance: CGFloat) {
        guard !settlingPage else { return }
        pageSlide = PageSlide.interactive(from: board.pageIndex, pageCount: board.pageCount,
                                          distance: distance, width: pageViewportWidth)
    }

    func endPageSwipe(cancelled: Bool) {
        guard !settlingPage, let pageSlide else { return }
        settlePage(advance: !cancelled && pageSlide.shouldAdvance)
    }

    func cancelPageMotion() {
        pageAnimationID = UUID()
        pageSlide = nil
        settlingPage = false
        pendingPage = nil
    }

    private func settlePage(advance: Bool) {
        guard let slide = pageSlide else { settlingPage = false; return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if advance { commitPage(slide.to) }
            cancelPageMotion()
            return
        }
        settlingPage = true
        let id = pageAnimationID
        withAnimation(.timingCurve(0.24, 0.78, 0.29, 1, duration: 0.25)) {
            pageSlide?.fraction = advance ? 1 : 0
        } completion: { [weak self] in
            guard let self, self.pageAnimationID == id else { return }
            if advance { self.commitPage(slide.to) }
            self.pageSlide = nil
            self.settlingPage = false
            if let pending = self.pendingPage {
                self.pendingPage = nil
                self.selectPage(pending)
            }
        }
    }

    private func commitPage(_ index: Int) {
        lockedNoticePage = nil
        board.selectPage(index)
        editing = false
        resizeWindow?()
    }

    func addFolderGroup() {
        guard requireUnlocked() else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "添加群组"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            board.addGroup(name: url.lastPathComponent, tiles: try FolderGroup.tiles(in: url))
            resizeWindow?()
        } catch { self.error = error.localizedDescription }
    }

    func addWebsite(in group: UUID) {
        guard requireUnlocked(),
              let address = TileCatalog.prompt("添加网页", placeholder: "https://example.com") else { return }
        guard let id = WebTile.id(for: address) else { error = "请输入有效的网页地址。"; return }
        if board.placeTile(id, in: group) {
            tileCatalog.fetchIcon(for: id)
            resizeWindow?()
        }
    }

    func launchWebsite(_ url: URL) {
        if NSWorkspace.shared.open(url) { close?() }
        else { error = "无法打开这个网页。" }
    }

    func icon(forLocal url: URL) -> NSImage {
        if let icon = icons[url.path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[url.path] = icon
        return icon
    }

    func launchLocal(_ url: URL) {
        if NSWorkspace.shared.open(url) { close?() }
        else { error = "无法打开 \(url.lastPathComponent)。" }
    }

    enum ScanReason { case openPanel, installation, manual }

    func watchInstallations() {
        guard installationMonitors.isEmpty else { return }
        for directory in AppScanner.installationDirectories {
            let descriptor = open(directory.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                                   eventMask: .write, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.scheduleInstallationScan() }
            }
            source.setCancelHandler { Darwin.close(descriptor) }
            installationMonitors.append(source)
            source.resume()
        }
    }

    private func scheduleInstallationScan() {
        installationScan?.cancel()
        installationScan = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(750)) }
            catch { return }
            self?.scan(.installation)
        }
    }

    func scan(_ reason: ScanReason = .openPanel) {
        if scanning {
            if reason == .manual || (reason == .installation && pendingScan == nil) { pendingScan = reason }
            return
        }
        guard reason != .openPanel || Date().timeIntervalSince(lastScan) > 8 else { return }
        scanning = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { AppScanner.scan() }.value
            scanning = false
            lastScan = Date()
            library.tick(force: true)
            if reason == .manual || apps != found {
                icons.removeAll()
                folderPreviewIcons.removeAll()
                smallTileIcons.removeAll()
                tileArtwork.removeAll()
                unavailableTileArtwork.removeAll()
                appIconRevision.toggle()
                apps = found
            }
            board.seed(from: found) { AppCategoryName.group(for: $0.category) }
            resizeWindow?()
            if let next = pendingScan {
                pendingScan = nil
                scan(next)
            }
        }
    }

    func artwork(for app: AppItem) -> TileIconArtwork? {
        _ = appIconRevision
        if let artwork = tileArtwork[app.id] { return artwork }
        guard !unavailableTileArtwork.contains(app.id) else { return nil }
        let artwork = TileIconArtwork.make(icon(for: app))
        if let artwork { tileArtwork[app.id] = artwork }
        else { unavailableTileArtwork.insert(app.id) }
        return artwork
    }

    func compactIcon(for app: AppItem) -> NSImage {
        _ = appIconRevision
        if let icon = folderPreviewIcons[app.id] { return icon }
        let preview = AppIcon.croppedForFolderPreview(icon(for: app))
        folderPreviewIcons[app.id] = preview
        return preview
    }

    func smallTileIcon(for app: AppItem) -> NSImage {
        _ = appIconRevision
        if let icon = smallTileIcons[app.id] { return icon }
        let preview = AppIcon.croppedForFolderPreview(icon(for: app), fillsTile: true)
        smallTileIcons[app.id] = preview
        return preview
    }

    func icon(for app: AppItem) -> NSImage {
        _ = appIconRevision
        if let icon = icons[app.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        icons[app.id] = icon
        return icon
    }

    func launch(_ app: AppItem) {
        if let ownID = Bundle.main.bundleIdentifier, app.bundleID == ownID {
            focusRequest = UUID()
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { [weak self] _, error in
            if let error {
                DispatchQueue.main.async { self?.error = error.localizedDescription }
            } else {
                DispatchQueue.main.async { self?.library.record(app.id); self?.close?() }
            }
        }
    }

    func export(to url: URL) {
        do { try board.exportLayout(options: options, details: tileCatalog.entries).write(to: url, options: .atomic) }
        catch { self.error = error.localizedDescription }
    }

    func load(from url: URL) {
        guard requireUnlocked() else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size <= 16_000_000 else { throw CocoaError(.fileReadTooLarge) }
            let data = try Data(contentsOf: url)
            cancelPageMotion()
            options = try board.importLayout(data) { tileCatalog.merge($0) }
            resizeWindow?()
        } catch { self.error = error.localizedDescription }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
