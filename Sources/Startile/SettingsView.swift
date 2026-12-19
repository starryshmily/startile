import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var state: LauncherState
    @State private var pendingImport: URL?
    @State private var showsHeightEditor = false
    @State private var loginItemStatus = SMAppService.Status.notRegistered
    private var selection: Category { state.settingsCategory }

    enum Category: String, CaseIterable {
        case appearance = "外观"
        case tiles = "磁贴与分组"
        case apps = "应用列表"
        case privacy = "隐藏应用"
        case activation = "唤起"
        case files = "布局文件"
        case about = "关于"

        var symbol: String {
            switch self {
            case .appearance: "paintbrush"
            case .tiles: "square.grid.2x2"
            case .apps: "list.bullet"
            case .privacy: "lock"
            case .activation: "cursorarrow.rays"
            case .files: "folder"
            case .about: "info.circle"
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Category.allCases, id: \.self) { category in
                Button {
                    state.settingsCategory = category
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: category.symbol)
                            .frame(width: 20)
                        Text(category.rawValue)
                            .fontWeight(selection == category ? .semibold : .regular)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .background {
                        if selection == category {
                            RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.16))
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == category ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: 160)
        .background(.bar)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(selection.rawValue)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.top, 18)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                categoryForm
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onChange(of: selection) { _, category in
            if category != .activation { state.recordingShortcut = nil }
            if category != .privacy { state.library.deepRevealed = false }
            if category != .appearance { showsHeightEditor = false }
        }
        .onChange(of: state.panelHeightDraft != nil) { _, editing in
            if !editing { showsHeightEditor = false }
        }
        .onChange(of: state.shortcutEnabled) { _, enabled in
            if !enabled, state.recordingShortcut == .panel { state.recordingShortcut = nil }
        }
        .onDisappear { state.recordingShortcut = nil }
        .frame(minWidth: 570, minHeight: 450)
        .alert("替换当前磁贴布局？", isPresented: Binding(get: { pendingImport != nil }, set: {
            if !$0 { pendingImport = nil }
        }), presenting: pendingImport) { url in
            Button("替换") { state.load(from: url) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("导入会替换当前分组、磁贴和版面设置。")
        }
        .alert("Startile", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
            Button("好") { state.error = nil }
        } message: {
            Text(state.error ?? "")
        }
    }

    private var categoryForm: some View {
        @Bindable var library = state.library
        let boardDefaults = BoardOptions()
        let libraryDefaults = AppLibrary.Preferences()
        let regionDefaults = TriggerRegion()
        return Form {
            switch selection {
            case .appearance:
                Section("背景与窗口") {
                    LabeledContent("窗口高度") {
                        Button("调整高度…") {
                            state.beginHeightPreview?()
                            showsHeightEditor = state.panelHeightDraft != nil
                        }
                        .popover(isPresented: $showsHeightEditor, arrowEdge: .trailing) {
                            heightEditor
                        }
                    }
                    setting("背景材质", $state.background, defaultValue: .frosted) {
                        Picker("背景材质", selection: $state.background) {
                            ForEach(PanelBackground.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                    slider("材质浓度", Binding(get: { Int((state.materialIntensity * 100).rounded()) },
                                              set: { state.materialIntensity = Double($0) / 100 }), 0...100, unit: "%",
                           help: "调节选中材质的浓度，数值越高，背景越不透底。两种材质分别保存。") {
                        state.materialIntensity = state.background.defaultIntensity
                    }
                    slider("窗口圆角", $state.panelCornerRadius, 0...56, fine: true,
                           help: "调节主窗口四角，搜索框会随之调整。恢复默认后随屏幕尺寸调整。",
                           reset: state.useScreenCornerRadius)
                }
            case .tiles:
                Section("分组名称") {
                    switchSetting("允许同页分组重名", $state.options.allowsDuplicateGroupNames, defaultValue: false)
                        .help("关闭时，同一页的分组名称必须不同。已有重名会自动加上数字后缀。")
                }
                Section("尺寸与间距") {
                    if state.board.locked { lockNote }
                    Group {
                        switchSetting("显示 App 名称", $state.options.appTileNamesVisible, defaultValue: boardDefaults.appTileNamesVisible)
                            .help("控制面板上 App 磁贴的名称。小 App 磁贴仅显示图标。")
                        switchSetting("显示长条磁贴名称", $state.options.stripTileNamesVisible,
                                      defaultValue: boardDefaults.stripTileNamesVisible,
                                      info: "控制 1×2、1×3、1×4 和 2×1、3×1、4×1 App 磁贴的名称。默认关闭。请先开启「显示 App 名称」再调整。",
                                      isAvailable: state.options.appTileNamesVisible)
                        switchSetting("显示文件夹内 App 名称", $state.options.folderAppNamesVisible, defaultValue: boardDefaults.folderAppNamesVisible)
                            .help("控制打开文件夹后，App 图标下方是否显示名称。")
                        switchSetting("显示文件夹名称", $state.options.folderTileNamesVisible, defaultValue: boardDefaults.folderTileNamesVisible)
                            .help("在文件夹磁贴下方显示名称。")
                        switchSetting("自动取色", $state.options.appIconColorEnabled, defaultValue: boardDefaults.appIconColorEnabled)
                            .help("将 App 图标和磁贴背景融合。")
                        slider("磁贴圆角", $state.options.tileCornerRadius, BoardOptions.tileCornerRange, fine: true,
                               help: "所有尺寸共用同一圆角半径。默认由基础磁贴大小决定，超过磁贴短边一半时自动限制。") {
                            state.options.customTileCornerRadius = nil
                        }
                        slider("磁贴大小", $state.options.tileSize, 32...76, defaultValue: boardDefaults.tileSize,
                               help: "改变基础磁贴格的尺寸，1×1 App 图标和多格磁贴会随之缩放。")
                        slider("图标占比", $state.options.iconRatio, 0...100, defaultValue: boardDefaults.iconRatio, unit: "%",
                               help: "调节多格 App 磁贴内的图标。单格磁贴和文件夹里的单格图标按各自网格显示。")
                        slider("每行分组数", $state.options.columns, 1...8, defaultValue: boardDefaults.columns, unit: "列",
                               help: "设定自动摆放时每排最多放几个群组。")
                        slider("分组间距", $state.options.groupGap, 0...100, defaultValue: boardDefaults.groupGap, fine: true,
                               help: "调节群组之间的留白。拖动分组标题可在本列上下移动，拖到另一个分组可换位。")
                        slider("磁贴间距", $state.options.tileGap, 0...32, defaultValue: boardDefaults.tileGap, fine: true,
                               help: "调节同一群组内相邻磁贴之间的空隙，所有群组共用此设置。")
                    }.disabled(state.board.locked)
                }
            case .apps:
                Section("显示与排序") {
                    switchSetting("同一页允许同一 App 出现多次", $state.options.allowsDuplicateApps,
                                  defaultValue: boardDefaults.allowsDuplicateApps)
                        .help("开启后可将同一个 App 固定到同一页的不同分组。")
                    Group {
                        switchSetting("显示左侧应用列表", $state.options.sidebarVisible, defaultValue: boardDefaults.sidebarVisible)
                        if state.options.sidebarVisible {
                            slider("应用列表宽度", $state.options.sidebarWidth, 160...340, defaultValue: boardDefaults.sidebarWidth, fine: true, help: "改变左侧应用列表的宽度，也可以拖动列表右边缘。")
                        }
                    }.disabled(state.board.locked)
                    setting("所有应用排序", $library.preferences.sort, defaultValue: libraryDefaults.sort) {
                        Picker("所有应用排序", selection: $library.preferences.sort) {
                            ForEach(AppSort.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                    setting("最近安装", $library.preferences.recent, defaultValue: libraryDefaults.recent) {
                        Picker("最近安装", selection: $library.preferences.recent) {
                            ForEach(RecentInstallMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                    switchSetting("显示使用建议", $library.preferences.suggestions, defaultValue: libraryDefaults.suggestions)
                    if state.library.preferences.suggestions {
                        slider("建议最多显示", $library.preferences.suggestionLimit, 1...20, defaultValue: libraryDefaults.suggestionLimit, unit: "个", help: "限制左侧建议区同时显示的应用数量。")
                    }
                }
            case .privacy:
                Section("密码与恢复") {
                    setting("普通隐藏列表解锁时长", $library.preferences.unlock, defaultValue: libraryDefaults.unlock) {
                        Picker("普通隐藏列表解锁时长", selection: $library.preferences.unlock) {
                            ForEach(UnlockDuration.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                    LabeledContent {
                        Button("修改密码…") { state.library.changePasswordInteractively() }
                    } label: {
                        SettingHelpLabel(title: "隐藏密码", help: "修改时先验证原密码，再输入两次新密码。")
                    }
                    LabeledContent {
                        HStack(spacing: 8) {
                            Text(state.library.hasRecovery ? "已配置" : "未配置")
                                .font(.caption).foregroundStyle(.secondary)
                            Button(state.library.hasRecovery ? "修改…" : "设置…") {
                                state.library.editRecoveryInteractively()
                            }
                        }
                    } label: {
                        SettingHelpLabel(title: "备用问题", help: "可设置三个问题，恢复密码时答对任意一题即可。")
                    }
                    LabeledContent {
                        Button("忘记密码…") { state.library.recoverInteractively() }
                    } label: {
                        SettingHelpLabel(title: "密码恢复", help: "通过备用问题验证并重设隐藏应用密码。")
                    }
                }
                Section("深度隐藏") {
                    LabeledContent {
                        if state.library.deepRevealed {
                            Button("关闭列表") { state.library.deepRevealed = false }
                        } else {
                            Button("打开列表…") { state.library.revealDeep() }
                        }
                    } label: {
                        SettingHelpLabel(title: "深度隐藏列表", help: "每次打开都需要验证密码。关闭列表或设置窗口会重新锁定。")
                    }
                    if state.library.deepRevealed {
                        let hidden = state.apps.filter { state.library.hidden[$0.id] == .deep }
                        if hidden.isEmpty { Text("没有深度隐藏的应用").foregroundStyle(.secondary) }
                        ForEach(hidden) { app in
                            LabeledContent {
                                Button("恢复显示") { state.library.restore(app.id) }
                            } label: {
                                Label { Text(app.name) } icon: {
                                    Image(nsImage: state.icon(for: app)).resizable().frame(width: 22, height: 22)
                                }
                            }
                        }
                    }
                }
            case .activation:
                Section("启动") {
                    switchSetting("登录时自动启动", loginItemEnabled, defaultValue: false)
                        .help("登录 macOS 后自动打开 Startile。")
                    if loginItemStatus == .requiresApproval {
                        LabeledContent("等待 macOS 批准") {
                            Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                        }
                    }
                }
                .onAppear(perform: refreshLoginItemStatus)
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                    refreshLoginItemStatus()
                }
                Section("菜单栏") {
                    switchSetting("在菜单栏显示图标", $state.showMenuBarIcon, defaultValue: false)
                        .help("从菜单栏快速打开面板、搜索应用、打开设置、重启或退出 Startile。")
                }
                Section("热区与快捷键") {
                    setting("触发角", $state.corner, defaultValue: .bottomLeft) {
                        Picker("触发角", selection: $state.corner) {
                            ForEach(HotCorner.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                    }
                    if state.corner != .off {
                        slider("热区宽度", $state.region.width, 1...240, defaultValue: regionDefaults.width, fine: true, help: "鼠标可唤起 Startile 的区域有多宽。以左下角为例，宽度从左侧向右量。px 指界面逻辑像素。")
                        slider("热区高度", $state.region.height, 1...240, defaultValue: regionDefaults.height, fine: true, help: "鼠标可唤起 Startile 的区域有多高。以左下角为例，高度从底边向上量。px 指界面逻辑像素。")
                        slider("横向偏移", $state.region.horizontalInset, 0...2000, defaultValue: regionDefaults.horizontalInset, fine: true, help: "将热区从所选角落朝屏幕内部水平移开。")
                        slider("纵向偏移", $state.region.verticalInset, 0...1200, defaultValue: regionDefaults.verticalInset, fine: true, help: "将热区从所选角落朝屏幕内部垂直移开。")
                    }
                    switchSetting("触发角展开与收起动画", $state.animate, defaultValue: true)
                    switchSetting("启用全局快捷键", $state.shortcutEnabled, defaultValue: true)
                    if state.shortcutEnabled {
                        LabeledContent("唤起快捷键") {
                            HStack(spacing: 8) {
                                if state.recordingShortcut == .panel {
                                    Text(state.shortcutRecordingHint)
                                        .foregroundStyle(.secondary)
                                    Button("取消") { state.recordingShortcut = nil }
                                } else {
                                    Button(state.shortcut?.display ?? "录入快捷键…") { state.recordingShortcut = .panel }
                                        .help("点击后按下要录入的组合键")
                                        .accessibilityLabel("录入快捷键")
                                    SettingResetButton(title: "唤起快捷键") { state.shortcut = nil }
                                        .disabled(state.shortcut == nil)
                                }
                            }
                        }
                        if state.shortcutInUse {
                            Text("快捷键已被其他应用占用。").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("搜索应用快捷键") {
                        HStack(spacing: 8) {
                            if state.recordingShortcut == .search {
                                Text(state.shortcutRecordingHint).foregroundStyle(.secondary)
                                Button("取消") { state.recordingShortcut = nil }
                            } else {
                                Button(state.searchShortcut?.display ?? "录入快捷键…") { state.recordingShortcut = .search }
                                    .help("从任意应用打开 Startile 并聚焦搜索框")
                                    .accessibilityLabel("录入搜索应用快捷键")
                                SettingResetButton(title: "搜索应用快捷键") { state.searchShortcut = nil }
                                    .disabled(state.searchShortcut == nil)
                            }
                        }
                    }
                    if state.searchShortcutInUse {
                        Text("搜索应用快捷键已被占用，请换一个组合。").foregroundStyle(.secondary)
                    }
                }
            case .files:
                Section("导入与导出") {
                    HStack {
                        Button("导入布局…", action: selectImport)
                        Button("导出布局…", action: selectExport)
                        Spacer()
                        Button("刷新应用列表") { state.scan(.manual) }
                    }
                }
            case .about:
                AboutView(openHelp: { state.openHelp?() })
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selection == .about {
                Text("版本 \(ReleaseInfo.version)")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(.bar)
            }
        }
        .id(selection)
    }

    private var lockNote: some View {
        Text("此页面已锁定，请先在页面菜单中解锁。").foregroundStyle(.secondary)
    }

    private var heightEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("窗口高度").font(.headline)
            if let draft = state.panelHeightDraft {
                heightSlider("顶部留白", edge: \.top, range: draft.heightRangeForTop,
                             defaultValue: min(draft.defaultTop, draft.heightRangeForTop.upperBound),
                             help: "从显示器可用区域上边缘向下移动面板顶部。")
                heightSlider("底部留白", edge: \.bottom, range: draft.heightRangeForBottom, defaultValue: 0,
                             help: "从显示器可用区域下边缘向上移动面板底部。")
            }
            HStack {
                Text("实时预览，关闭设置时保存。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { showsHeightEditor = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    @ViewBuilder
    private func heightSlider(_ title: String, edge: WritableKeyPath<PanelHeightDraft, Int>,
                              range: ClosedRange<Int>, defaultValue: Int, help: String) -> some View {
        if range.upperBound == 0 {
            LabeledContent(title, value: "0 px").help(help)
        } else {
            let value = Binding(get: { state.panelHeightDraft?[keyPath: edge] ?? 0 }, set: {
                guard let draft = state.panelHeightDraft else { return }
                let currentRange = edge == \.top ? draft.heightRangeForTop : draft.heightRangeForBottom
                state.panelHeightDraft?[keyPath: edge] = min(currentRange.upperBound, max(0, $0))
                state.resizeWindow?()
            })
            slider(title, value, range, defaultValue: defaultValue, fine: true, help: help)
        }
    }

    private var loginItemEnabled: Binding<Bool> {
        Binding(get: {
            loginItemStatus == .enabled || loginItemStatus == .requiresApproval
        }, set: { enabled in
            let service = SMAppService.mainApp
            defer { refreshLoginItemStatus() }
            let status = service.status
            guard enabled != (status == .enabled || status == .requiresApproval) else { return }
            do {
                if enabled { try service.register() }
                else { try service.unregister() }
            } catch {
                state.error = "无法更改登录时自动启动。\(error.localizedDescription)"
            }
        })
    }

    private func refreshLoginItemStatus() {
        loginItemStatus = SMAppService.mainApp.status
    }

    private func switchSetting(_ title: String, _ value: Binding<Bool>, defaultValue: Bool,
                               info: String? = nil, isAvailable: Bool = true) -> some View {
        setting(title, value, defaultValue: defaultValue, info: info, isAvailable: isAvailable) {
            Toggle(title, isOn: isAvailable ? value : .constant(false))
                .toggleStyle(GlassSettingsSwitch())
        }
    }

    private func setting<Value: Equatable, Control: View>(_ title: String, _ value: Binding<Value>, defaultValue: Value,
                                                          info: String? = nil, isAvailable: Bool = true,
                                                          @ViewBuilder control: () -> Control) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                control().labelsHidden()
                SettingResetButton(title: title) { value.wrappedValue = defaultValue }
                    .disabled(value.wrappedValue == defaultValue)
            }
            .disabled(!isAvailable)
        } label: {
            if let info { SettingHelpLabel(title: title, help: info) }
            else { Text(title) }
        }
    }

    private func slider(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, defaultValue: Int,
                        unit: String = "px", fine: Bool = false, help: String) -> some View {
        slider(title, value, range, unit: unit, fine: fine, help: help) {
            value.wrappedValue = defaultValue
        }
    }

    private func slider(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>,
                        unit: String = "px", fine: Bool = false, help: String, reset: @escaping () -> Void) -> some View {
        SettingNumber(title: title, value: value, bounds: range, unit: unit, detail: help, fineAdjustment: fine, reset: reset)
    }

    private func selectImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { pendingImport = panel.url }
    }

    private func selectExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Startile 布局.json"
        if panel.runModal() == .OK, let url = panel.url { state.export(to: url) }
    }
}
