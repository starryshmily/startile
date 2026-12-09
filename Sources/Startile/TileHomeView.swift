import SwiftUI

struct TileHomeView: View {
    @Bindable var state: LauncherState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedGroup: UUID?
    @State private var editingName: UUID?
    @State private var nameDraft = ""
    @State private var groupNameConflict = false
    @State private var groupNameFieldFrame: CGRect = .null
    @State private var groupRenameAttempts: [UUID: Int] = [:]
    @State private var groupRenameHapticPulse = 0
    @State private var groupRenameHapticTask: Task<Void, Never>?
    private static let groupRenameBeat: TimeInterval = 0.060
    @State private var sidebarDragStart: Int?
    @State private var sidebarDividerHovered = false
    @State private var hoveredGroupMenu: UUID?
    @State private var confirmDeletePage = false
    @State private var lockedEditAttempt = 0
    @State private var selectedTiles: [TileSelection] = []
    @State private var drag = TileDragPreview()
    @State private var openedFolder: FolderSelection?
    @State private var folderProgress = 0.0
    @State private var folderClosing = false
    @State private var destinationProgress = 0.0
    @State private var closingDestination: TileDragPreview.FolderTarget?
    @State private var folderNameDraft: String?
    @FocusState private var folderNameFocused: Bool

    private struct FolderSelection {
        let id = UUID()
        let group: UUID
        let tile: String
        let source: CGRect?
        let span: TileSpan
    }
    @State private var hoveredTile: String?
    @State private var resizingFolder: FolderResizeDraft?
    @State private var tileResize: TileResizeSession?

    private struct TileResizeSession {
        let tile: TileSelection
        var frame: CGRect
        var placements: [UUID: GroupPlacement]? = nil
    }

    private struct FolderResizeDraft {
        let group: UUID
        let id: String
        let geometry: FolderResizeGeometry
        let scale: CGFloat
        var origin: CGPoint = .zero
        var frame: CGRect
        var footprint: TileResizeFootprint?
        var placements: [UUID: GroupPlacement]?

        func frame(for translation: CGSize) -> CGRect {
            positioned(geometry.frame(for: CGSize(width: translation.width / scale, height: translation.height / scale)))
        }

        func positioned(_ rect: CGRect) -> CGRect {
            rect.offsetBy(dx: origin.x, dy: origin.y)
        }

        func attracted(_ rect: CGRect) -> CGRect {
            positioned(geometry.attractedFrame(rect.offsetBy(dx: -origin.x, dy: -origin.y)))
        }

        func snapped(_ rect: CGRect) -> CGRect {
            positioned(geometry.snappedFrame(rect.offsetBy(dx: -origin.x, dy: -origin.y)))
        }
    }
    private let space = "Startile window"
    static let padding: CGFloat = 18
    static let sidebarDividerWidth: CGFloat = 8
    private static let dragRoom: CGFloat = 160
    var body: some View {
        VStack(spacing: 0) {
            toolbar
            HStack(spacing: 0) {
                if state.options.sidebarVisible || !state.query.isEmpty {
                    sidebar.frame(width: CGFloat(state.sidebarWidth))
                    sidebarDivider
                }
                board
                    .overlay(alignment: .bottom) {
                        if state.board.pageCount > 1 {
                            pageControls.padding(.bottom, 8)
                        }
                    }
            }
            .scrollEdgeEffectHidden(true, for: .top)
        }
        .background { panelBackground }
        .overlay { folderOverlay }
        .overlay(alignment: .topLeading) { tileResizeConfirmation }
        .overlayPreferenceValue(FolderOutlineAnchors.self) { anchors in
            GeometryReader { area in
                ForEach(anchors.keys.sorted(), id: \.self) { key in
                    if let entry = anchors[key] {
                        folderOutline(entry, area: area)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay { DragPreview(preview: drag).allowsHitTesting(false).accessibilityHidden(true) }
        .sensoryFeedback(.levelChange, trigger: groupRenameHapticPulse)
        .clipShape(panelShape)
        .overlay { panelShape.strokeBorder(.primary.opacity(0.13)).allowsHitTesting(false) }
        .coordinateSpace(.named(space))
        .modifier(CornerReveal(progress: state.revealProgress, corner: state.revealCorner, screenOffset: state.revealScreenOffset))
        .padding(.leading, state.revealInsets.leading)
        .padding(.bottom, state.revealInsets.bottom)
        .onAppear { [drag] in
            state.canPageSwipe = { [weak drag] in
                guard let drag else { return false }
                return !drag.active && drag.allowsTitleClicks
            }
            state.finishGroupRenameOutside = { point in
                guard let id = editingName else { return true }
                if let point, groupNameFieldFrame.contains(point) { return true }
                return commitGroupName(id)
            }
            state.submitGroupRename = { onlyIfDuplicate in
                guard let id = editingName, focusedGroup == id else { return false }
                if onlyIfDuplicate, !state.board.groupNameConflicts(nameDraft, excluding: id) { return false }
                _ = commitGroupName(id)
                return true
            }
        }
        .onChange(of: state.board.pageID) { _, _ in editingName = nil; openedFolder = nil; folderNameDraft = nil; resizingFolder = nil; tileResize = nil; selectedTiles = []; drag.finish() }
        .onChange(of: state.layoutUndoRevision) { _, _ in
            editingName = nil
            focusedGroup = nil
            selectedTiles = []
            tileResize = nil
            resizingFolder = nil
            openedFolder = nil
            folderNameDraft = nil
            drag.finish()
        }
        .onChange(of: state.board.locked) { _, locked in
            if locked { resizingFolder = nil; tileResize = nil; folderNameDraft = nil; selectedTiles = []; drag.finish() }
        }
        .onChange(of: drag.showsFolderBoard) { _, showsBoard in
            guard openedFolder != nil, !folderClosing else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                folderProgress = showsBoard ? 0 : 1
            }
        }
        .onChange(of: openedFolder != nil) { _, opened in drag.allowsTitleClicks = !opened }
        .onChange(of: folderNameFocused) { _, focused in
            if !focused { commitFolderName() }
        }
        .onChange(of: focusedGroup) { previous, next in
            if next == nil, let previous, editingName == previous { commitGroupName(previous) }
        }
        .confirmationDialog("删除此页面？", isPresented: $confirmDeletePage) {
            Button("删除此页面", role: .destructive) {
                if state.requireUnlocked() {
                    state.cancelPageMotion()
                    state.board.deletePage()
                    state.resizeWindow?()
                }
            }
        } message: { Text("此页的群组和磁贴固定项会被删除。") }
        .onChange(of: state.focusRequest) { _, _ in
            if openedFolder != nil { dismissFolder() }
            if let id = editingName, !commitGroupName(id) { return }
            searchFocused = true
        }
        .onChange(of: searchFocused, initial: true) { _, focused in state.searchIsFocused = focused }
        .onChange(of: state.query) { _, _ in state.resizeWindow?() }
        .onChange(of: state.revealProgress) { _, value in
            if value == 0 {
                if let id = editingName { commitGroupName(id) }
                if sidebarDragStart != nil { finishSidebarDrag() }
                openedFolder = nil
                selectedTiles = []
                folderNameDraft = nil
                resizingFolder = nil
                tileResize = nil
                drag.finish()
            }
        }
        .onExitCommand {
            if tileResize != nil { withAnimation(insertionMotion) { tileResize = nil; resizingFolder = nil } }
            else if drag.active { drag.finish() }
            else if !selectedTiles.isEmpty { selectedTiles = [] }
            else if editingName != nil { editingName = nil; focusedGroup = nil }
            else if resizingFolder != nil { withAnimation(insertionMotion) { resizingFolder = nil } }
            else if folderNameDraft != nil { folderNameDraft = nil; folderNameFocused = false }
            else if openedFolder != nil { dismissFolder() }
            else if !state.query.isEmpty { state.query = "" }
            else if state.editing { state.editing = false }
            else { state.close?() }
        }
        .alert("Startile", isPresented: Binding(get: {
            state.error != nil || state.showsLockNotice
        }, set: { if !$0 { state.dismissNotice() } })) {
            if state.showsLockNotice {
                let page = state.board.pageID
                Button("解锁第 \(state.board.pageIndex + 1) 页") {
                    state.board.unlockCurrentPage(page)
                    state.dismissNotice()
                }
                Button("取消", role: .cancel) { state.dismissNotice() }
            } else {
                Button("好") { state.dismissNotice() }
            }
        } message: {
            Text(state.showsLockNotice ? "第 \(state.board.pageIndex + 1) 页已锁定。" : (state.error ?? ""))
        }
    }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CGFloat(state.panelCornerRadius), style: .continuous)
    }

    @ViewBuilder
    private var panelBackground: some View {
        let shape = panelShape
        let strength = state.materialIntensity
        ZStack {
            if state.background == .glass {
                Color.clear.glassEffect(.regular, in: shape)
                    .opacity(0.32 + strength * 0.68)
            } else {
                shape.fill(.regularMaterial).opacity(0.42 + strength * 0.58)
            }
            shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.06 + strength * 0.29))
        }
        .allowsHitTesting(false)
    }

    private var toolbar: some View {
        let radius = CGFloat(state.panelCornerRadius)
        let controlHeight: CGFloat = 28
        let buttonWidth: CGFloat = 40
        let edgeInset = max(6, radius - controlHeight / 2)
        let buttonShape = RoundedRectangle(cornerRadius: max(0, radius - edgeInset), style: .continuous)
        let editLabel = state.board.locked ? "此页面已锁定，请先解锁" : state.editing ? "完成编辑" : "编辑布局"
        return HStack(spacing: 9) {
            Label("Startile", systemImage: "square.grid.2x2.fill")
                .font(.headline)
                .frame(height: controlHeight)
            ToolbarLockBubble(progress: state.board.locked ? 1 : 0, buttonWidth: buttonWidth) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索应用", text: $state.query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onSubmit { state.openSearchResult() }
                }
                .padding(.horizontal, 7)
                .frame(height: controlHeight)
                .background(.primary.opacity(0.07), in: RoundedRectangle(
                    cornerRadius: min(17, radius * 0.62), style: .continuous))
            } lock: {
                Button {
                    state.board.unlockCurrentPage(state.board.pageID)
                } label: {
                    Image(systemName: "lock.fill")
                        .frame(width: buttonWidth, height: controlHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(.primary.opacity(0.08), in: buttonShape)
                .help("解锁第 \(state.board.pageIndex + 1) 页")
                .accessibilityLabel("解锁当前页面")
                .allowsHitTesting(state.board.locked)
                .accessibilityHidden(!state.board.locked)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.62, dampingFraction: 0.70), value: state.board.locked)
            Button {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                guard !state.board.locked else {
                    if !reduceMotion { lockedEditAttempt += 1 }
                    return
                }
                state.editing.toggle()
            } label: {
                Image(systemName: state.editing && !state.board.locked ? "checkmark" : "square.and.pencil")
                    .contentTransition(.symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: state.editing)
                    .keyframeAnimator(initialValue: CGFloat.zero, trigger: lockedEditAttempt) { symbol, offset in
                        symbol.offset(x: offset)
                    } keyframes: { _ in
                        LinearKeyframe(-3.5, duration: 0.035)
                        LinearKeyframe(3.5, duration: 0.055)
                        LinearKeyframe(-2.5, duration: 0.050)
                        LinearKeyframe(1.5, duration: 0.045)
                        LinearKeyframe(0, duration: 0.045)
                    }
                    .frame(width: buttonWidth, height: controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(.primary.opacity(0.08), in: buttonShape)
            .accessibilityLabel(state.editing && !state.board.locked ? "完成编辑" : "编辑布局")
            .accessibilityHint(state.board.locked ? "此页面已锁定" : "")
            .help(editLabel)
            Button {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                state.openSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .frame(width: buttonWidth, height: controlHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(.primary.opacity(0.08), in: buttonShape)
            .accessibilityLabel("设置").help("设置")
        }
        .padding(.leading, Self.padding)
        .padding([.top, .trailing], edgeInset)
        .padding(.bottom, 8)
    }

    private var pageControls: some View {
        let compact = state.board.pageCount > 14
        let spacing: CGFloat = compact ? 1 : 2
        let dotWidth: CGFloat = compact ? 13 : 18
        return HStack(spacing: spacing) {
            Button { state.selectPage(state.board.pageIndex - 1) } label: {
                Image(systemName: "chevron.left").frame(width: 24, height: 26).contentShape(Rectangle())
            }
                .disabled(state.board.pageIndex == 0).accessibilityLabel("上一页")
            HStack(spacing: spacing) {
                ForEach(0..<state.board.pageCount, id: \.self) { index in
                    Button { state.selectPage(index) } label: {
                        Circle().fill(Color.secondary.opacity(0.44))
                            .frame(width: 6, height: 6)
                            .frame(width: dotWidth, height: 26)
                            .contentShape(Rectangle())
                    }.accessibilityLabel("第 \(index + 1) 页")
                        .accessibilityAddTraits(index == state.board.pageIndex ? .isSelected : [])
                }
            }
            .overlay(alignment: .leading) {
                let motion = reduceMotion ? nil : state.pageSlide
                PageDotLiquid(from: CGFloat(motion?.from ?? state.board.pageIndex) * (dotWidth + spacing) + dotWidth / 2,
                              to: CGFloat(motion?.to ?? state.board.pageIndex) * (dotWidth + spacing) + dotWidth / 2,
                              progress: motion?.fraction ?? 0)
                    .fill(.primary)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            Button { state.selectPage(state.board.pageIndex + 1) } label: {
                Image(systemName: "chevron.right").frame(width: 24, height: 26).contentShape(Rectangle())
            }
                .disabled(state.board.pageIndex + 1 == state.board.pageCount).accessibilityLabel("下一页")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 5)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    @ViewBuilder
    private var pageMenu: some View {
        Button("新建群组", systemImage: "rectangle.badge.plus") {
            guard state.requireUnlocked() else { return }
            state.board.addGroup()
            state.resizeWindow?()
        }
        Button("将文件夹添加为群组…", systemImage: "folder.badge.plus") { state.addFolderGroup() }
        Button("添加页面", systemImage: "plus.square", action: addPageFromMenu).disabled(!state.board.canAddPage)
        if state.board.pageCount > 1 {
            Button("删除此页面…", systemImage: "trash", role: .destructive) {
                if state.requireUnlocked() { confirmDeletePage = true }
            }
        }
        Divider()
        Button("撤销布局操作", systemImage: "arrow.uturn.backward") { state.undoBoardLayout() }
            .disabled(!state.board.canUndoLayout)
        Toggle("自动排列磁贴", isOn: Binding(get: { state.board.autoAlignApps }, set: { enabled in
            guard state.requireUnlocked() else { return }
            withAnimation(insertionMotion) { state.board.setAutoAlignApps(enabled) }
            state.resizeWindow?()
        }))
        .disabled(state.board.locked)
        Button(state.board.locked ? "解锁此页面" : "锁定此页面", systemImage: state.board.locked ? "lock.open" : "lock") {
            if !state.board.locked { state.editing = false; editingName = nil; drag.finish() }
            state.board.toggleLock()
        }
        if state.board.manual && !state.board.locked {
            Button("分组紧凑排列", systemImage: "rectangle.grid.2x2") {
                withAnimation(insertionMotion) { state.board.setManual(false, placements: state.groups) }
                state.resizeWindow?()
            }
        }
        Divider()
        Button("打开 Startile 设置…", systemImage: "gearshape") { state.openSettings?() }
    }

    private func addPageFromMenu() {
        state.cancelPageMotion()
        let next = state.board.pageIndex + 1
        state.board.addPage(select: false)
        state.selectPage(next)
    }

    private var sidebarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(sidebarDividerHovered || sidebarDragStart != nil ? 0.27 : 0.11))
            .frame(width: 1)
            .frame(width: Self.sidebarDividerWidth)
            .frame(maxHeight: .infinity)
            .mask { ScrollTopGradient(isFaded: true) }
            .contentShape(Rectangle())
            .onHover { sidebarDividerHovered = $0 }
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard checkDragUnlocked() else { return }
                        if sidebarDragStart == nil { sidebarDragStart = state.sidebarWidth }
                        if let start = sidebarDragStart {
                            state.resizeSidebar(to: start + Int(value.translation.width.rounded()), commit: false)
                        }
                    }
                    .onEnded { _ in finishSidebarDrag() }
            )
            .accessibilityLabel("应用列表宽度")
            .accessibilityValue("\(state.sidebarWidth) px")
            .help("左右拖动调整应用列表宽度")
    }

    private func finishSidebarDrag() {
        guard sidebarDragStart != nil else { return }
        sidebarDragStart = nil
        state.resizeSidebar(to: state.sidebarWidth, commit: true)
    }

    private var sidebar: some View {
        ScrollViewReader { scroll in
            VerticalScroll(proximityWidth: 21, fadesTop: true) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(sidebarEntries) { entry in
                        Group {
                            switch entry {
                            case .heading(let section): sidebarSectionHeading(section)
                            case .app(let section, let app): sidebarRow(app, isSearch: section == .search)
                            case .message(_, let message):
                                Text(message).font(.callout).foregroundStyle(.secondary).padding(.leading, 7)
                            }
                        }
                        .id(entry.id)
                    }
                }
                .padding(12)
            }
            .onChange(of: state.searchSelection) { _, id in
                if let id { scroll.scrollTo(SidebarEntry.ID.app(.search, id)) }
            }
        }
    }

    private var sidebarEntries: [SidebarEntry] {
        func section(_ heading: SidebarSection, apps: [AppItem], emptyMessage: String? = nil) -> [SidebarEntry] {
            if apps.isEmpty, let emptyMessage { return [.heading(heading), .message(heading, emptyMessage)] }
            return [.heading(heading)] + apps.map { .app(heading, $0) }
        }

        if !state.query.isEmpty {
            return section(.search, apps: state.shownApps, emptyMessage: "没有匹配的应用")
        }

        var entries: [SidebarEntry] = []
        let suggested = state.library.suggested(state.apps)
        if !suggested.isEmpty { entries += section(.suggested, apps: suggested) }
        let recent = state.library.recent(state.apps)
        if !recent.isEmpty { entries += section(.recent, apps: recent) }
        entries.append(.heading(.all))
        for group in state.library.sections(state.shownApps) {
            entries += section(.letter(group.id), apps: group.apps)
        }
        if state.library.normalRevealed {
            let hidden = state.apps.filter { state.library.hidden[$0.id] == .normal }
            entries += section(.hidden, apps: hidden, emptyMessage: "没有普通隐藏的应用")
        }
        return entries
    }

    @ViewBuilder
    private func sidebarSectionHeading(_ section: SidebarSection) -> some View {
        switch section {
        case .suggested:
            actionableSidebarHeading("建议", help: "双击关闭建议，可在设置中重新开启") {
                state.library.preferences.suggestions = false
            }
        case .recent:
            actionableSidebarHeading("最近安装", help: "双击关闭最近安装，可在设置中重新开启") {
                state.library.preferences.recent = .off
            }
        case .all:
            actionableSidebarHeading("所有应用", help: "双击切换 A–Z / Z–A") {
                state.library.preferences.sort = state.library.preferences.sort == .ascending ? .descending : .ascending
            }
            .contextMenu { normalHiddenMenu }
        case .letter(let letter):
            sidebarHeading(letter)
        case .hidden:
            sidebarHeading("隐藏应用")
        case .search:
            sidebarHeading("搜索结果")
        }
    }

    private func sidebarHeading(_ title: String) -> some View {
        Text(title).font(.system(size: title.count == 1 ? 13 : 16, weight: .semibold))
            .foregroundStyle(.primary)
            .padding(.leading, 7).padding(.top, 10).padding(.bottom, 5)
            .accessibilityAddTraits(.isHeader)
    }

    private func actionableSidebarHeading(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        sidebarHeading(title)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: action)
            .accessibilityAction(named: Text(help), action)
            .help(help)
    }

    private func sidebarRow(_ app: AppItem, isSearch: Bool) -> some View {
        let item = TileSelection(groupID: nil, id: app.id)
        let selected = selectedTiles.contains(item) || (isSearch && state.searchSelection == app.id)
        return Button {
            guard !drag.active, !handleSelectionClick(item) else { return }
            state.launch(app)
        } label: {
            HStack(spacing: 8) {
                appIcon(app, size: 25)
                Text(app.name).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 7).frame(height: 33)
            .background(Color.accentColor.opacity(selected ? 0.23 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowStyle(canHighlight: { !drag.active }))
        .highPriorityGesture(tileDrag(id: app.id, from: nil, icon: state.icon(for: app)))
            .contextMenu { sidebarMenu(app) }
    }

    @ViewBuilder
    private func sidebarMenu(_ app: AppItem) -> some View {
        let currentPage = state.board.pageIndex
        let currentPageID = state.board.pageID
        let alreadyPinned = state.board.hasPinnedApp(app.id, on: currentPage)
        let pages = state.board.pageReferences.filter {
            state.options.allowsDuplicateApps || !state.board.hasPinnedApp(app.id, on: $0.index)
        }
        if !pages.isEmpty {
            Menu("固定到…") {
                let categories = Dictionary(uniqueKeysWithValues: state.apps.compactMap { item in
                    item.category.map { (item.id, $0) }
                })
                if state.board.pageCount == 1 {
                    pinDestinations(app, pageID: currentPageID, categories: categories)
                } else {
                    ForEach(pages) { page in
                        Menu("第 \(page.index + 1) 页") {
                            pinDestinations(app, pageID: page.id, categories: categories)
                        }
                        .disabled(state.board.index(forPageID: page.id).map { state.board.isPageLocked($0) } ?? true)
                    }
                }
            }
        }
        if alreadyPinned {
            Button("取消从屏幕固定", role: .destructive) {
                guard let page = state.board.index(forPageID: currentPageID),
                      page != state.board.pageIndex || state.requireUnlocked() else { return }
                withAnimation(insertionMotion) { state.board.unpinApp(app.id, on: page) }
                state.resizeWindow?()
            }
        }
        Menu("隐藏") {
            if state.library.hidden[app.id] == nil {
                Button("普通隐藏") { state.library.hide(app.id, as: .normal) }
                Button("深度隐藏") { state.library.hide(app.id, as: .deep) }
            } else {
                Button("恢复显示") {
                    state.library.revealNormal()
                    state.library.restore(app.id)
                }
                Button("转为深度隐藏") {
                    state.library.revealNormal()
                    if state.library.normalRevealed { state.library.hide(app.id, as: .deep) }
                }
            }
        }
        normalHiddenMenu
    }

    @ViewBuilder
    private func pinDestinations(_ app: AppItem, pageID: UUID, categories: [String: String]) -> some View {
        if let groups = state.board.placements(forPageID: pageID, options: state.options) {
            let destinations = AppCategoryName.pinOrder(for: app.category, in: groups,
                                                        appCategories: categories, excluding: app.id)
            ForEach(destinations) { group in
                Button(group.group.displayName) { pin(app, on: pageID, in: group.id) }
                    .disabled(group.group.tiles.count >= 250 || group.group.tiles.contains { $0.id == app.id })
            }
            if !destinations.isEmpty { Divider() }
            Button("固定到新分组") { pin(app, on: pageID) }.disabled(destinations.count >= 100)
        }
    }

    private func pin(_ app: AppItem, on pageID: UUID, in group: UUID? = nil) {
        guard let page = state.board.index(forPageID: pageID) else { return }
        if page == state.board.pageIndex, !state.requireUnlocked() { return }
        withAnimation(insertionMotion) {
            if state.board.pinApp(app.id, on: page, in: group) { state.resizeWindow?() }
        }
    }

    private var normalHiddenMenu: some View {
        Button(state.library.normalRevealed ? "收起隐藏列表" : "显示隐藏列表") {
            if state.library.normalRevealed { state.library.dismissNormal() }
            else { state.query = ""; state.library.revealNormal() }
        }
    }

    private var board: some View {
        GeometryReader { viewport in
            let current = state.board.pageIndex
            let slide = state.pageSlide
            let indices = slide.map { [$0.from, $0.to] } ?? [current]
            let references = state.board.pageReferences
            let pages = indices.compactMap { references.indices.contains($0) ? references[$0] : nil }
            ZStack(alignment: .topLeading) {
                ForEach(pages) { page in
                    boardPage(pageID: page.id, current: page.index == current, size: viewport.size)
                        .frame(width: viewport.size.width, height: viewport.size.height)
                        .offset(x: slide?.offset(for: page.index, width: viewport.size.width) ?? 0)
                        .accessibilityHidden(page.index != current)
                }
            }
            .clipped()
            .allowsHitTesting(slide == nil)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: {
            drag.boardFrame = $0
            state.pageViewportWidth = $0.width
        }
    }

    private func boardPage(pageID: UUID, current: Bool, size: CGSize) -> some View {
        let placements = state.board.placements(forPageID: pageID, options: state.options) ?? []
        let maxX = placements.map(\.frame.maxX).max() ?? 0
        let preview = current ? drag.insertionPreview : nil
        let groupPreview = current ? drag.groupPreview : nil
        let resizePlacements = current ? resizingFolder?.placements ?? tileResize?.placements : nil
        let prospective = resizePlacements ?? preview?.placements ?? groupPreview?.placements
        var maxY = placements.map { (prospective?[$0.id] ?? $0).frame.maxY }.max() ?? 0
        if current, let resize = tileResize, let group = placements.first(where: { $0.id == resize.tile.groupID }),
           let tile = group.tiles.first(where: { $0.id == resize.tile.id }) {
            maxY = max(maxY, group.frame(for: tile).minY + resize.frame.maxY)
        }
        let extra = (current && state.editing) ? Self.dragRoom : 0
        let width = max(1, size.width - Self.padding * 2)
        let fit = BoardWidthFit(viewportWidth: width, contentWidth: maxX)
        let height = max((size.height - Self.padding * 2) / fit.scale,
                         maxY + extra / fit.scale, 1)
        let apps = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.id, $0) })
        return VerticalScroll(fadesTop: true) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(width: width, height: height * fit.scale)
                    .overlay(alignment: .topLeading) {
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(.clear).contentShape(Rectangle())
                                .contextMenu { pageMenu }
                            if placements.isEmpty {
                                Text("新建分组后，可以把应用拖进来。").foregroundStyle(.secondary)
                            }
                            ForEach(placements) { group in
                                let display = prospective?[group.id] ?? group
                                groupView(group, display: display, preview: preview, apps: apps)
                                    .opacity(groupPreview?.source == group.id ? 0.13 : 1)
                                    .offset(x: display.frame.minX, y: display.frame.minY)
                                    .transaction(value: display.frame.origin) {
                                        if resizingFolder != nil { $0.animation = insertionMotion }
                                    }
                            }
                        }
                        .frame(width: fit.canvasWidth, height: height, alignment: .topLeading)
                        .scaleEffect(fit.scale, anchor: .topLeading)
                    }
                    .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(space)).origin } action: {
                        drag.pageCanvasOrigins[pageID] = $0
                        if current { drag.canvasOrigin = $0 }
                    }
            }
            .padding(Self.padding)
        }
        .onChange(of: fit.scale, initial: true) { _, scale in if current { drag.canvasScale = scale } }
        .onChange(of: current) { _, isCurrent in
            if isCurrent {
                drag.canvasScale = fit.scale
                if let origin = drag.pageCanvasOrigins[pageID] { drag.canvasOrigin = origin }
            }
        }
        .onDisappear { drag.pageCanvasOrigins[pageID] = nil }
    }

    private func groupView(_ item: GroupPlacement, display: GroupPlacement,
                           preview: TileDragPreview.InsertionPreview?, apps: [String: AppItem]) -> some View {
        let displayTiles = Dictionary(uniqueKeysWithValues: display.tiles.map { ($0.id, $0) })
        let liftedBatch = Set(drag.batch)
        let slot = drag.appMergeTarget == nil && preview?.groupID == item.id ? preview.flatMap { displayTiles[$0.tileID] } : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if editingName == item.id {
                    TextField("群组名称", text: Binding(get: { nameDraft }, set: {
                        nameDraft = $0
                        groupNameConflict = false
                    }))
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedGroup, equals: item.id)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: {
                            if editingName == item.id { groupNameFieldFrame = $0 }
                        }
                        .onSubmit { commitGroupName(item.id) }
                        .task(id: item.id) {
                            await Task.yield()
                            if editingName == item.id { focusedGroup = item.id }
                        }
                    if groupNameConflict {
                        Text("名称已存在")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                            .fixedSize()
                    }
                } else if item.group.hidesLabel != true {
                    Text(item.group.name.isEmpty ? "新分组" : item.group.name)
                        .font(.callout.weight(.semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .gesture(groupDrag(item))
                        .simultaneousGesture(TapGesture(count: 2).onEnded {
                            guard !drag.active, drag.allowsTitleClicks else { return }
                            renameGroup(item.id)
                        })
                        .accessibilityAction(named: Text("重命名")) { renameGroup(item.id) }
                        .help("双击改名，拖动调整顺序")
                } else {
                    Spacer(minLength: 0)
                }
                ZStack {
                    Rectangle().fill(.clear)
                    groupMenu(item).opacity(hoveredGroupMenu == item.id ? 1 : 0)
                }
                    .frame(width: 36, height: 30)
                    .contentShape(Rectangle())
                    .onHover { hovered in
                        if hovered { hoveredGroupMenu = item.id }
                        else if hoveredGroupMenu == item.id { hoveredGroupMenu = nil }
                    }
            }
            .frame(height: GroupPlacement.titleHeight, alignment: .center)
            ZStack(alignment: .topLeading) {
                if item.usesFreePlacement && state.editing {
                    grid(display)
                }
                if item.tiles.isEmpty {
                    Text("拖入应用").font(.caption).foregroundStyle(.secondary)
                        .padding(9).allowsHitTesting(false)
                }
                ForEach(item.tiles.filter { state.library.hidden[$0.id] == nil }) { tile in
                    let activelyResizing = (resizingFolder?.group == item.id && resizingFolder?.id == tile.id)
                        || tileResize?.tile == TileSelection(groupID: item.id, id: tile.id)
                    let position = activelyResizing ? tile : displayTiles[tile.id] ?? tile
                    let lifted = liftedBatch.contains(TileSelection(groupID: item.id, id: tile.id))
                        || (preview?.tileID == tile.id && (preview?.sourceGroup == item.id || preview?.groupID == item.id))
                    // Keep the original gesture view mounted even if the prospective layout moves its tile.
                    tileView(tile, apps: apps, in: item)
                        .opacity(lifted ? 0 : 1)
                        .zIndex(activelyResizing ? 1 : 0)
                        .transition(.scale(scale: 0.93).combined(with: .opacity))
                        .offset(x: CGFloat(position.cell.x) * item.pitch, y: CGFloat(position.cell.y) * item.pitch)
                        .transaction(value: position.cell) {
                            if resizingFolder != nil && !activelyResizing { $0.animation = insertionMotion }
                        }
                }
                let batchSlots = preview?.groupID == item.id ? display.tiles.filter { tile in
                    drag.batch.contains(where: { $0.id == tile.id })
                } : []
                ForEach(batchSlots.isEmpty ? (slot.map { [$0] } ?? []) : batchSlots) { slot in
                    let width = CGFloat(slot.width) * display.pitch - CGFloat(display.tileGap)
                    let height = CGFloat(slot.height) * display.pitch - CGFloat(display.tileGap)
                    let shape = tileShape(width: width, height: height)
                    shape.fill(Color.accentColor.opacity(0.10))
                        .overlay { shape.strokeBorder(Color.accentColor.opacity(0.42)) }
                        .frame(width: width, height: height)
                        .offset(x: CGFloat(slot.cell.x) * display.pitch, y: CGFloat(slot.cell.y) * display.pitch)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }.frame(width: display.frame.width, height: display.frame.height - GroupPlacement.titleHeight, alignment: .topLeading)
        }
        .frame(width: display.frame.width, height: display.frame.height, alignment: .topLeading)
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: groupRenameAttempts[item.id, default: 0]) { group, offset in
            group.offset(x: offset)
        } keyframes: { _ in
            CubicKeyframe(-10, duration: Self.groupRenameBeat)
            CubicKeyframe(7, duration: Self.groupRenameBeat)
            CubicKeyframe(-3, duration: Self.groupRenameBeat)
            CubicKeyframe(0, duration: Self.groupRenameBeat)
        }
    }

    private func renameGroup(_ id: UUID) {
        guard state.requireUnlocked(), let group = state.board.groups.first(where: { $0.id == id }) else { return }
        if let editingName, editingName != id, !commitGroupName(editingName) { return }
        nameDraft = group.name
        groupNameConflict = false
        groupNameFieldFrame = .null
        editingName = id
    }

    @discardableResult
    private func commitGroupName(_ id: UUID) -> Bool {
        guard editingName == id else { return true }
        do {
            try state.board.renameGroup(id, to: nameDraft)
        } catch {
            groupRenameHapticTask?.cancel()
            let start = ContinuousClock.now
            nameDraft = state.board.groups.first { $0.id == id }?.name ?? ""
            groupNameConflict = true
            focusedGroup = id
            if !reduceMotion { groupRenameAttempts[id, default: 0] += 1 }
            groupRenameHapticTask = Task { @MainActor in
                let taps: [TrackpadHaptics.Tap] = [.firm, .medium, .light]
                for (index, tap) in taps.enumerated() {
                    do { try await Task.sleep(until: start + .seconds(Self.groupRenameBeat * Double(index + 1))) }
                    catch { return }
                    guard editingName == id else { return }
                    if !TrackpadHaptics.playBuiltInTap(tap) { groupRenameHapticPulse += 1 }
                }
            }
            AccessibilityNotification.Announcement(error.localizedDescription).post()
            return false
        }
        editingName = nil
        focusedGroup = nil
        return true
    }

    private func groupMenu(_ item: GroupPlacement) -> some View {
        Menu {
            if state.board.locked {
                Button("群组设置…") { state.requireUnlocked() }
                Button("解锁此页面", systemImage: "lock.open") { state.board.toggleLock() }
            } else {
                Button("添加文件夹", systemImage: "folder.badge.plus") {
                    if let id = state.board.addFolder(in: item.id) {
                        showFolder(in: item.id, tile: id)
                        state.resizeWindow?()
                    }
                }
                Button("添加网页…", systemImage: "globe") { state.addWebsite(in: item.id) }
                Picker("组内每行格数", selection: Binding(get: { item.group.width }, set: { value in
                    state.board.updateGroup(item.id) { $0.width = value }
                    state.resizeWindow?()
                })) {
                    ForEach(2...14, id: \.self) { Text("\($0) 格").tag($0) }
                }
                Divider()
                Menu("删除", systemImage: "trash") {
                    if item.group.hidesLabel != true {
                        Button("仅标签") {
                            if editingName == item.id { editingName = nil; focusedGroup = nil }
                            state.board.removeGroupLabel(item.id)
                        }
                    }
                    Button("整个群组", role: .destructive) {
                        if editingName == item.id { editingName = nil; focusedGroup = nil }
                        withAnimation(insertionMotion) { state.board.removeGroup(item.id) }
                        state.resizeWindow?()
                    }
                }
                Button("锁定此页面", systemImage: "lock") {
                    editingName = nil; state.editing = false; drag.finish(); state.board.toggleLock()
                }
            }
            Button("打开 Startile 设置…", systemImage: "gearshape") { state.openSettings?() }
        } label: {
            Image(systemName: "line.3.horizontal")
                .frame(minWidth: 25, minHeight: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("群组菜单")
        .accessibilityLabel("群组菜单")
    }

    private func grid(_ item: GroupPlacement) -> some View {
        Canvas { context, size in
            let rows = Int((size.height + CGFloat(item.tileGap)) / item.pitch)
            for y in 0..<max(0, rows) {
                for x in 0..<item.group.width {
                    let rect = CGRect(x: CGFloat(x) * item.pitch, y: CGFloat(y) * item.pitch,
                                      width: item.tileSide, height: item.tileSide)
                    context.stroke(Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 6),
                                   with: .color(.secondary.opacity(0.25)), style: StrokeStyle(dash: [3, 3]))
                }
            }
        }.allowsHitTesting(false)
    }

    private func tileShape(width: CGFloat, height: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: state.options.tileCornerRadius(shortSide: min(width, height)), style: .circular)
    }

    private func tileView(_ tile: BoardPlacement<BoardTile>, apps: [String: AppItem], in item: GroupPlacement) -> some View {
        let selection = TileSelection(groupID: item.id, id: tile.id)
        let selected = selectedTiles.contains(selection)
        let app = apps[tile.id]
        let local = FolderGroup.url(for: tile.id)
        let website = WebTile.url(for: tile.id)
        let details = state.tileCatalog.entries[tile.id]
        let folder = tile.item.folder
        let draft = resizingFolder.flatMap { $0.id == tile.id && $0.group == item.id ? $0 : nil }
        let isSizing = tileResize?.tile == selection
        let tileFrame = item.frame(for: tile)
        let displayed = draft?.frame ?? (isSizing ? tileResize?.frame : nil) ?? CGRect(origin: .zero, size: tileFrame.size)
        let gap = CGFloat(item.tileGap)
        let span = TileSpan(columns: max(1, Int(((displayed.width + gap) / item.pitch).rounded())),
                            rows: max(1, Int(((displayed.height + gap) / item.pitch).rounded())))
        let compact = displayed.width < item.pitch || displayed.height < item.pitch
        let iconOnly = span.columns == 1 && span.rows == 1
        let showName = folder != nil ? state.options.folderTileNamesVisible
            : !iconOnly && (local != nil || website != nil || state.options.appTileNamesVisible)
        let hoverID = item.id.uuidString + tile.id
        let name = folder?.name ?? details?.name ?? app?.name ?? local?.lastPathComponent
            ?? website?.host ?? tile.id.split(separator: ".").last.map(String.init) ?? tile.id
        let tileWidth = displayed.width
        let tileHeight = displayed.height
        let size = CGSize(width: tileWidth, height: tileHeight)
        let trailingCaption = folder == nil && showName && displayed.height < item.pitch && displayed.width >= item.pitch * 2
        let captionWidth = trailingCaption ? min(tileWidth * 0.53, 110) : 0
        let captionHeight: CGFloat = showName && !trailingCaption ? (compact ? 15 : min(30, tileHeight * 0.36)) : 0
        let aspect = state.options.tileIconProportion(for: span)
        let contentLayout = trailingCaption ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: showName ? 2 : 0))
        let cornerRadius = state.options.tileCornerRadius(shortSide: min(tileWidth, tileHeight))
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
        let nativeIcon = app != nil && iconOnly
        let artwork = state.options.appIconColorEnabled && folder == nil && !nativeIcon ? app.flatMap { state.artwork(for: $0) } : nil
        let edgeToEdge = artwork?.edgeToEdge
        let iconColor = artwork?.color
        let panelTone = colorScheme == .dark ? 0.15 : 0.95
        let panelColor = AppIconColor(red: panelTone, green: panelTone, blue: panelTone)
        let needsOutline = iconColor.map { $0.distance(to: panelColor) < 0.19 } ?? false
        let prefersDarkText = edgeToEdge.map {
            if let solid = $0.solidExtension { return solid.prefersDarkText }
            if trailingCaption { return $0.edgeColors[3].prefersDarkText }
            return tileHeight >= tileWidth * 2.8 ? $0.edgeColors[1].prefersDarkText : $0.prefersDarkCaption
        } ?? iconColor?.prefersDarkText
        let foreground = prefersDarkText.map { $0 ? Color.black : Color.white } ?? .primary
        let hovered = hoveredTile == hoverID
        let sourceMorph = openedFolder?.tile == tile.id && openedFolder?.group == item.id
        let destinationMorph = (drag.destinationFolder ?? closingDestination) == .init(groupID: item.id, tileID: tile.id)
        let inFolderMorph = sourceMorph || destinationMorph
        let destination = TileDragPreview.FolderTarget(groupID: item.id, tileID: tile.id)
        let folderScale = drag.receivingFolder == destination ? 0.95
            : drag.armedFolder == destination ? 1.055 : 1.0
        let activate = {
            guard !drag.active, resizingFolder == nil, tileResize == nil else { return }
            guard !handleSelectionClick(selection) else { return }
            if folder != nil { showFolder(in: item.id, tile: tile.id) }
            else if let app, !state.editing { state.launch(app) }
            else if let local, !state.editing { state.launchLocal(local) }
            else if let website, !state.editing { state.launchWebsite(website) }
        }
        let content = contentLayout {
            if let folder {
                folderIcon(folder, apps: apps, columns: span.columns, rows: span.rows) { id in
                    guard let id else { activate(); return }
                    guard !drag.active, resizingFolder == nil, tileResize == nil,
                          !handleSelectionClick(selection) else { return }
                    if state.editing { showFolder(in: item.id, tile: tile.id) }
                    else if let app = apps[id] { state.launch(app) }
                    else if let url = FolderGroup.url(for: id) { state.launchLocal(url) }
                    else if let url = WebTile.url(for: id) { state.launchWebsite(url) }
                }
            } else if edgeToEdge != nil {
                Spacer(minLength: 0)
            } else {
                GeometryReader { geometry in
                    let side = min(geometry.size.width, geometry.size.height)
                    if let app, nativeIcon {
                        Image(nsImage: state.smallTileIcon(for: app))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: side * aspect, height: side * aspect)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else if let app, let artwork {
                        let processed = artwork.foreground != nil
                        let size = side * (processed ? sqrt(aspect) : aspect)
                        Image(nsImage: artwork.foreground ?? state.icon(for: app))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: size, height: size)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else {
                        itemIcon(tile.id, apps: apps, size: side * aspect, limit: side)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    }
                }
            }
            if showName {
                Text(name)
                    .font(.system(size: compact ? 9 : 11, weight: .medium))
                    .lineLimit(compact ? 1 : 2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, compact ? 3 : 6)
                    .frame(width: trailingCaption ? captionWidth : nil)
                    .layoutPriority(1)
                    .allowsHitTesting(folder == nil)
            }
        }
        .padding(.bottom, showName ? (compact ? 2 : 4) : 0)
        .frame(width: tileWidth, height: tileHeight)
        .foregroundStyle(foreground)
        .background {
            if let edgeToEdge {
                let fit = TileArtworkFit(size: size, proportion: aspect, captionHeight: captionHeight,
                                         trailingCaptionWidth: captionWidth)
                TileEdgeArtwork(artwork: edgeToEdge, subject: fit.frame)
            } else if let iconColor {
                shape.fill(Color(red: iconColor.red, green: iconColor.green, blue: iconColor.blue))
            } else if !nativeIcon {
                shape.fill(.primary.opacity(folder == nil && hovered ? 0.135 : 0.075))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if let artwork {
                ForEach(artwork.edgeBadges) { badge in
                    let frame = badge.frame(in: size, radius: cornerRadius)
                    Image(nsImage: badge.image)
                        .resizable()
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: nativeIcon ? 0 : cornerRadius, style: .circular))
        .overlay {
            if selected { shape.strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false) }
            if isSizing { shape.strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4, 3])).allowsHitTesting(false) }
            if needsOutline {
                shape.strokeBorder(foreground.opacity(0.22), lineWidth: 1).allowsHitTesting(false)
            } else if folder == nil && iconColor == nil && !nativeIcon {
                shape.strokeBorder(foreground.opacity(0.10)).allowsHitTesting(false)
            }
        }
        .anchorPreference(key: FolderOutlineAnchors.self, value: .bounds) { anchor in
            guard folder != nil else { return [:] }
            return [hoverID: FolderOutlineAnchor(group: item.id, tile: tile.id, radius: cornerRadius, bounds: anchor)]
        }
        return Group {
            if folder != nil {
                ZStack {
                    Button(action: activate) {
                        Color.clear.frame(width: tileWidth, height: tileHeight).contentShape(Rectangle())
                    }
                    .accessibilityLabel("打开文件夹 \(name)")
                    content
                }
            } else {
                Button(action: activate) { content.contentShape(Rectangle()) }
            }
        }
        .buttonStyle(.plain)
        .onHover { if !drag.active { hoveredTile = $0 ? hoverID : nil } }
        .highPriorityGesture(tileDrag(id: tile.id, from: item.id, size: tile.item.size,
                                      icon: itemImage(tile.id, apps: apps),
                                      canMerge: folder == nil, sourceRect: item.frame(for: tile), span: tile.item.customSpan,
                                      snapshot: folder.map { folder in
                                          { folderDragArtwork(folder, apps: apps, span: span, size: size,
                                                              radius: cornerRadius) }
                                      }))
        .overlay {
            if isSizing || folder != nil && tileResize == nil {
                folderResizeHandles(tile, group: item, sizeBadge: isSizing || draft != nil ? span : nil)
            }
        }
        .opacity(inFolderMorph ? 0 : 1)
        .allowsHitTesting(!inFolderMorph)
        .scaleEffect(reduceMotion ? 1 : folderScale)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.60), value: folderScale)
        .offset(x: displayed.minX, y: displayed.minY)
        .frame(width: tileFrame.width, height: tileFrame.height, alignment: .topLeading)
        .help(folder.map { "\($0.name) · \($0.apps.count) 个项目" } ?? name)
        .accessibilityLabel(name)
        .contextMenu {
            if state.board.locked {
                Button("磁贴设置…") { state.requireUnlocked() }
                Button("解锁此页面") { state.board.toggleLock() }
            } else {
                Button("调整磁贴尺寸…", systemImage: "arrow.up.left.and.arrow.down.right") {
                    resizingFolder = nil
                    tileResize = TileResizeSession(tile: selection, frame: CGRect(origin: .zero, size: tileFrame.size))
                }
                let movePages = state.board.pageReferences.filter { state.board.canMoveTile(tile.item, to: $0.index) }
                if !movePages.isEmpty {
                    Menu("移动到…") {
                        ForEach(movePages) { page in
                            Button("第 \(page.index + 1) 页") {
                                if let index = state.board.index(forPageID: page.id),
                                   state.board.moveTile(tile.id, from: item.id, toPage: index) {
                                    state.resizeWindow?()
                                }
                            }
                        }
                    }
                }
                Button("重命名…") {
                    if folder != nil {
                        if let text = TileCatalog.prompt("重命名文件夹", value: name, placeholder: "文件夹名称"),
                           !text.isEmpty { state.board.renameFolder(tile.id, in: item.id, to: text) }
                    } else {
                        state.tileCatalog.rename(tile.id, current: name)
                    }
                }
                if website != nil { websiteIconMenu(tile.id) }
                if folder != nil {
                    Button("打开文件夹") { showFolder(in: item.id, tile: tile.id) }
                    Button("将此文件夹添加为群组") {
                        state.board.promoteFolder(tile.id, in: item.id)
                        state.resizeWindow?()
                    }
                    Button("解散文件夹") {
                        state.board.dissolveFolder(tile.id, in: item.id)
                        state.resizeWindow?()
                    }
                } else {
                    Button("用此应用新建文件夹") {
                        if let id = state.board.addFolder(in: item.id, containing: tile.id) {
                            showFolder(in: item.id, tile: id)
                            state.resizeWindow?()
                        }
                    }
                    Button("取消固定", role: .destructive) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            state.board.updateGroup(item.id) { $0.tiles.removeAll { $0.id == tile.id } }
                        }
                        state.resizeWindow?()
                    }
                }
            }
        }
    }

    private func websiteIconMenu(_ id: String) -> some View {
        Menu("设置图标") {
            Button("使用网站图标") {
                state.tileCatalog.update(id) { $0.mode = .website }
                state.tileCatalog.fetchIcon(for: id)
            }
            Button("纯色背景与文字…") { state.tileCatalog.lettering(for: id) }
            Button("选择本地图标…") {
                do { try state.tileCatalog.selectImage(for: id) }
                catch { state.error = error.localizedDescription }
            }
        }
    }

    private func itemImage(_ id: String, apps: [String: AppItem]) -> NSImage? {
        if let app = apps[id] { return state.icon(for: app) }
        if let url = FolderGroup.url(for: id) { return state.icon(forLocal: url) }
        if WebTile.url(for: id) != nil, let details = state.tileCatalog.entries[id] {
            if details.mode == .custom { return state.tileCatalog.image(for: details.custom) }
            if details.mode == .website { return state.tileCatalog.image(for: details.favicon) }
        }
        return nil
    }

    @ViewBuilder
    private func itemIcon(_ id: String, apps: [String: AppItem], size: CGFloat, limit: CGFloat? = nil) -> some View {
        if let image = itemImage(id, apps: apps) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
        } else if let url = WebTile.url(for: id) {
            if let details = state.tileCatalog.entries[id], details.mode == .lettering {
                let size = min(size, limit ?? size)
                Text(details.caption.isEmpty ? String((url.host ?? "W").prefix(1)).uppercased() : details.caption)
                    .font(.system(size: max(5, size * 0.31), weight: .bold)).lineLimit(1).minimumScaleFactor(0.45)
                    .foregroundStyle(.white).padding(size * 0.11)
                    .frame(width: size, height: size)
                    .background(Color(nsColor: WebTile.color(from: details.color)), in: tileShape(width: size, height: size))
            } else {
                Image(systemName: "globe").font(.system(size: size * 0.55, weight: .semibold))
                    .frame(width: size, height: size).foregroundStyle(Color.accentColor)
            }
        } else {
            Image(systemName: "app.dashed").font(.system(size: size * 0.55))
                .frame(width: size, height: size).foregroundStyle(.secondary)
        }
    }

    private func folderResizeHandles(_ tile: BoardPlacement<BoardTile>, group: GroupPlacement,
                                     sizeBadge: TileSpan?) -> some View {
        GeometryReader { area in
            let grip: CGFloat = 12
            ForEach(FrameResizePosition.allCases, id: \.self) { edge in
                let axes = resizeAxes(for: edge)
                let x = axes.horizontal
                let y = axes.vertical
                Color.clear
                    .frame(width: x == 0 ? max(1, area.size.width - grip * 2) : grip,
                           height: y == 0 ? max(1, area.size.height - grip * 2) : grip)
                    .contentShape(Rectangle())
                    .position(x: area.size.width / 2 + x * (area.size.width - grip) / 2,
                              y: area.size.height / 2 + y * (area.size.height - grip) / 2)
                    .pointerStyle(.frameResize(position: edge))
                    .onHover { if $0 { hoveredTile = group.id.uuidString + tile.id } }
                    .highPriorityGesture(folderResizeGesture(tile, group: group, horizontal: x, vertical: y))
            }
        }
        .overlay(alignment: .topTrailing) {
            if let sizeBadge {
                Text("\(sizeBadge.columns) × \(sizeBadge.rows)").font(.caption2.monospacedDigit())
                    .padding(4).fixedSize().background(.regularMaterial, in: Capsule())
                    .offset(y: -19).allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var tileResizeConfirmation: some View {
        if let resize = tileResize, resizingFolder == nil, !drag.boardFrame.isEmpty,
           let group = state.groups.first(where: { $0.id == resize.tile.groupID }),
           let tile = group.tiles.first(where: { $0.id == resize.tile.id }) {
            let x = drag.boardFrame.maxX - 45
            let y = drag.boardFrame.maxY - 44
            Button {
                let gap = CGFloat(group.tileGap)
                let span = TileSpan(columns: Int(((resize.frame.width + gap) / group.pitch).rounded()),
                                    rows: Int(((resize.frame.height + gap) / group.pitch).rounded()))
                let anchor = TileCell(x: tile.cell.x + Int((resize.frame.minX / group.pitch).rounded()),
                                      y: tile.cell.y + Int((resize.frame.minY / group.pitch).rounded()))
                withAnimation(insertionMotion) {
                    if span.columns != tile.width || span.rows != tile.height || anchor != tile.cell {
                        state.board.resizeTile(tile.id, in: group.id, span: span, anchor: anchor)
                    }
                    tileResize = nil
                }
                state.resizeWindow?()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .help("保存尺寸（Esc 取消）")
            .accessibilityLabel("保存磁贴尺寸")
            .position(x: x, y: y)
        }
    }

    private func resizeAxes(for edge: FrameResizePosition) -> (horizontal: CGFloat, vertical: CGFloat) {
        switch edge {
        case .top: (0, -1)
        case .leading: (-1, 0)
        case .bottom: (0, 1)
        case .trailing: (1, 0)
        case .topLeading: (-1, -1)
        case .topTrailing: (1, -1)
        case .bottomLeading: (-1, 1)
        case .bottomTrailing: (1, 1)
        }
    }

    private func folderResizeGesture(_ tile: BoardPlacement<BoardTile>, group: GroupPlacement,
                                     horizontal: CGFloat, vertical: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
            .onChanged { value in
                guard checkDragUnlocked() else { return }
                let target = TileSelection(groupID: group.id, id: tile.id)
                guard tile.item.folder != nil || tileResize?.tile == target else { return }
                let previous = tileResize?.tile == target ? tileResize?.frame : nil
                let base = previous ?? CGRect(origin: .zero, size: group.frame(for: tile).size)
                let rowLimit = tile.item.folder == nil ? BoardTile.maximumTileSpan : group.group.width
                let geometry = FolderResizeGeometry(original: base.size, pitch: group.pitch,
                                                     gap: CGFloat(group.tileGap), limit: min(group.group.width, rowLimit),
                                                     horizontal: horizontal, vertical: vertical, rowLimit: rowLimit)
                var draft = resizingFolder ?? FolderResizeDraft(group: group.id, id: tile.id, geometry: geometry,
                                                                 scale: max(0.001, drag.canvasScale), origin: base.origin,
                                                                 frame: base)
                guard draft.id == tile.id, draft.group == group.id else { return }
                let frame = draft.frame(for: value.translation)
                draft.frame = boundedResizeFrame(reduceMotion ? frame : draft.attracted(frame), tile: tile, group: group)
                let footprint = TileResizeFootprint(frame: draft.frame.offsetBy(dx: CGFloat(tile.cell.x) * group.pitch,
                                                                                dy: CGFloat(tile.cell.y) * group.pitch),
                                                    pitch: group.pitch, gap: CGFloat(group.tileGap))
                if footprint != draft.footprint {
                    let baseline = tileResize?.placements?[group.id] ?? group
                    draft.footprint = footprint
                    let layout = state.board.previewResizeOverlap(tile.id, in: baseline, footprint: footprint, options: state.options)
                    draft.placements = Dictionary(uniqueKeysWithValues: layout.map { ($0.id, $0) })
                }
                resizingFolder = draft
            }
            .onEnded { value in
                guard let draft = resizingFolder, draft.id == tile.id, draft.group == group.id else { return }
                let frame = boundedResizeFrame(draft.snapped(draft.frame(for: value.translation)), tile: tile, group: group)
                let span = draft.geometry.span(for: frame.size)
                let anchor = TileCell(x: tile.cell.x + Int((frame.minX / group.pitch).rounded()),
                                      y: tile.cell.y + Int((frame.minY / group.pitch).rounded()))
                if tileResize?.tile == TileSelection(groupID: group.id, id: tile.id) {
                    let preview = state.board.previewResize(tile.id, in: group.id, span: span, anchor: anchor, options: state.options)
                    let settled = preview?.first(where: { $0.id == group.id })?.tiles.first { $0.id == tile.id }?.cell ?? anchor
                    let settledFrame = CGRect(x: CGFloat(settled.x - tile.cell.x) * group.pitch,
                                              y: CGFloat(settled.y - tile.cell.y) * group.pitch,
                                              width: frame.width, height: frame.height)
                    withAnimation(insertionMotion) {
                        tileResize?.frame = settledFrame
                        tileResize?.placements = preview.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }) }
                        resizingFolder = nil
                    }
                    return
                }
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.64)) {
                    if !state.board.locked, (span.columns != tile.width || span.rows != tile.height) {
                        state.board.resizeFolder(tile.id, in: group.id, span: span, anchor: anchor)
                    }
                    resizingFolder = nil
                }
                state.resizeWindow?()
            }
    }

    private func boundedResizeFrame(_ frame: CGRect, tile: BoardPlacement<BoardTile>, group: GroupPlacement) -> CGRect {
        let left = -CGFloat(tile.cell.x) * group.pitch
        let top = -CGFloat(tile.cell.y) * group.pitch
        let right = left + group.frame.width
        let x = max(left, frame.minX), y = max(top, frame.minY)
        return CGRect(x: x, y: y, width: min(right, frame.maxX) - x, height: frame.maxY - y)
    }

    private func appIcon(_ app: AppItem, size: CGFloat) -> some View {
        Image(nsImage: state.icon(for: app)).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
    }

    private func groupDrag(_ item: GroupPlacement) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(space))
            .onChanged { value in
                guard tileResize == nil, checkDragUnlocked() else { return }
                drag.begin(at: value.startLocation, sourceFrame: drag.targetFrame(item.frame), icon: nil, outline: true)
                drag.follow(value.location)
                let target = groupTarget(at: value.location, excluding: item.id)
                if !reduceMotion, drag.groupPreview?.target == target?.id,
                   let proposed = drag.groupPreview?.placements[item.id] {
                    drag.attract(to: drag.targetFrame(proposed.frame))
                } else if !reduceMotion, let target {
                    drag.attract(to: drag.targetFrame(target.frame))
                }
                if drag.groupPreview?.target == target?.id { return }
                let candidate = target.flatMap { target in
                    state.board.previewGroupOrder(item.id, over: target.id, options: state.options).map {
                        TileDragPreview.GroupPreview(source: item.id, target: target.id,
                            placements: Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }))
                    }
                }
                withAnimation(groupSwapMotion) { drag.groupPreview = candidate }
            }
            .onEnded { value in
                guard drag.active else { return }
                defer { if drag.active { withAnimation(groupSwapMotion) { drag.finish() } } }
                guard !state.board.locked, drag.boardFrame.contains(value.location) else { return }
                if let target = groupTarget(at: value.location, excluding: item.id) {
                    withAnimation(groupSwapMotion) {
                        state.board.reorderGroup(item.id, over: target.id, options: state.options)
                        drag.groupPreview = nil
                    }
                    finishGroupDrag(item.id)
                    return
                }
                let origin = CGPoint(x: max(0, item.frame.minX + value.translation.width / drag.canvasScale),
                                     y: max(0, item.frame.minY + value.translation.height / drag.canvasScale))
                let moved = withAnimation(groupSwapMotion) {
                    state.board.moveGroup(item.id, to: origin, over: drag.canvasPoint(value.location), placements: state.groups)
                }
                if moved { finishGroupDrag(item.id) }
            }
    }

    private var groupSwapMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.59)
    }

    private func finishGroupDrag(_ id: UUID) {
        let frame = state.groups.first(where: { $0.id == id }).map { drag.targetFrame($0.frame) }
        withAnimation(groupSwapMotion) {
            drag.finish(at: frame, animate: !reduceMotion, bouncing: true)
        }
        state.resizeWindow?()
    }

    private func groupTarget(at point: CGPoint, excluding source: UUID) -> GroupPlacement? {
        guard drag.boardFrame.contains(point) else { return nil }
        let canvas = drag.canvasPoint(point)
        return state.groups.first { item in
            item.id != source && item.frame.contains(canvas)
        }
    }

    private func checkDragUnlocked() -> Bool {
        if state.board.locked {
            if !state.showsLockNotice { state.requireUnlocked() }
            return false
        }
        return true
    }

    private func showFolder(in groupID: UUID, tile tileID: String) {
        let placement = state.groups.first(where: { $0.id == groupID })?
            .tiles.first(where: { $0.id == tileID })
        folderNameDraft = nil
        drag.folderGridFrame = .zero
        folderClosing = false
        folderProgress = reduceMotion ? 1 : 0
        openedFolder = FolderSelection(group: groupID, tile: tileID,
                                       source: tileInWindow(tileID, groupID: groupID),
                                       span: TileSpan(columns: placement?.width ?? 1, rows: placement?.height ?? 1))
    }

    private func dismissFolder() {
        guard let selection = openedFolder, !folderClosing else { return }
        commitFolderName()
        if reduceMotion || drag.showsFolderBoard {
            openedFolder = nil
            return
        }
        folderClosing = true
        withAnimation(.timingCurve(0.41, 0.04, 0.70, 0.30, duration: 0.25), completionCriteria: .removed) {
            folderProgress = 0
        } completion: {
            guard openedFolder?.id == selection.id else { return }
            openedFolder = nil
            folderClosing = false
        }
    }

    private func commitFolderName() {
        guard let draft = folderNameDraft else { return }
        folderNameDraft = nil
        folderNameFocused = false
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let selection = openedFolder, !name.isEmpty, state.requireUnlocked() {
            state.board.renameFolder(selection.tile, in: selection.group, to: name)
        }
    }

    private func folderOutline(_ entry: FolderOutlineAnchor, area: GeometryProxy) -> some View {
        let activeDestination = drag.destinationFolder ?? closingDestination
        let isDestination = activeDestination == .init(groupID: entry.group, tileID: entry.tile)
        let isSource = openedFolder?.group == entry.group && openedFolder?.tile == entry.tile
        let morphSource = isDestination ? tileInWindow(entry.tile, groupID: entry.group)
            : isSource ? openedFolder?.source : nil
        let progress = isDestination ? destinationProgress : isSource ? folderProgress : 0
        let folder = (isDestination || isSource)
            ? state.board.groups.first { $0.id == entry.group }?.tiles.first { $0.id == entry.tile }?.folder
            : nil
        let incoming = isDestination ? destinationIncomingIDs : []
        let ids = (folder?.apps.filter { state.library.hidden[$0] == nil && !incoming.contains($0) } ?? []) + incoming
        let layout = folderPanelLayout(ids: ids, available: area.size)
        let target = layout.frame(near: morphSource, in: area.size)
        let source = morphSource ?? ((isDestination || isSource) ? target : area[entry.bounds])
        let board = drag.boardFrame
        return FolderOutline(progress: progress, source: source, target: target,
                             viewport: board, radius: entry.radius * drag.canvasScale,
                             dimmed: openedFolder != nil || activeDestination != nil)
            .zIndex(isDestination ? 2 : isSource ? 1 : 0)
    }

    private var folderOverlay: some View {
        GeometryReader { area in
            ZStack {
                if let selection = openedFolder,
                   let folder = state.board.groups.first(where: { $0.id == selection.group })?.tiles
                    .first(where: { $0.id == selection.tile })?.folder {
                    let apps = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.id, $0) })
                    let ids = folder.apps.filter { state.library.hidden[$0] == nil }
                    let layout = folderPanelLayout(ids: ids, available: area.size)
                    let target = layout.frame(near: selection.source, in: area.size)
                    let source = selection.source ?? target
                    let routes = folderIconRoutes(ids, span: selection.span, source: source, target: target, layout: layout)
                    FolderMorphScene(progress: folderProgress, source: source, target: target,
                                     radius: folderMorphRadius(size: source.size),
                                     onBackdrop: dismissFolder, flyingIDs: Set(routes.map(\.id)),
                                     flight: { folderFlight(routes, apps: apps, progress: $0) }) {
                        collapsedFolderContents(folder, apps: apps, span: selection.span, size: source.size)
                    } expanded: {
                        VStack(spacing: FolderPanelLayout.headerGap) {
                            folderHeader(folder.name)
                            if ids.isEmpty {
                                Text("把 App 拖到文件夹磁贴，或从应用列表右键加入。")
                                    .font(.callout).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if layout.scrolls {
                                VerticalScroll(proximityWidth: 13, edgeScroll: drag.showsFolderBoard ? 0 : drag.folderScrollDirection) {
                                    folderContents(ids, apps: apps, layout: layout, selection: selection)
                                }
                                .frame(height: layout.viewportHeight)
                            } else {
                                folderContents(ids, apps: apps, layout: layout, selection: selection)
                            }
                        }
                        .padding(.horizontal, FolderPanelLayout.sidePadding)
                        .padding(.top, FolderPanelLayout.topPadding)
                        .padding(.bottom, FolderPanelLayout.bottomPadding)
                        .frame(width: layout.width, height: layout.height)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { drag.folderFrame = $0 }
                    }
                    .allowsHitTesting(!folderClosing)
                    .task(id: selection.id) {
                        guard !reduceMotion else { return }
                        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                        guard openedFolder?.id == selection.id, !folderClosing else { return }
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.79)) { folderProgress = 1 }
                    }
                }
                if let destination = drag.destinationFolder ?? closingDestination {
                    destinationOverlay(destination, available: area.size)
                }
            }
        }
    }

    private func destinationOverlay(_ destination: TileDragPreview.FolderTarget, available: CGSize) -> some View {
        let placement = state.groups.first { $0.id == destination.groupID }
        let tile = placement?.tiles.first { $0.id == destination.tileID }
        let folder = tile?.item.folder
        let incoming = destinationIncomingIDs
        let ids = folder?.apps.filter { !incoming.contains($0) && state.library.hidden[$0] == nil } ?? []
        let apps = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.id, $0) })
        let layout = folderPanelLayout(ids: ids + incoming, available: available)
        let tileFrame = tileInWindow(destination.tileID, groupID: destination.groupID)
        let target = layout.frame(near: tileFrame, in: available)
        let source = tileFrame ?? target
        let selection = FolderSelection(group: destination.groupID, tile: destination.tileID, source: source,
                                        span: TileSpan(columns: tile?.width ?? 1, rows: tile?.height ?? 1))
        let routes = folderIconRoutes(ids, span: selection.span, source: source, target: target, layout: layout)
        return FolderMorphScene(progress: reduceMotion ? 1 : destinationProgress, source: source, target: target,
                                radius: folderMorphRadius(size: source.size), onBackdrop: {}, flyingIDs: Set(routes.map(\.id)),
                                flight: { folderFlight(routes, apps: apps, progress: $0) }) {
            if let folder { collapsedFolderContents(folder, apps: apps, span: selection.span, size: source.size) }
        } expanded: {
            VStack(spacing: FolderPanelLayout.headerGap) {
                Text(folder?.name ?? "").font(.system(size: 22, weight: .semibold))
                    .lineLimit(1).frame(height: FolderPanelLayout.headerHeight)
                if layout.scrolls {
                    VerticalScroll(proximityWidth: 13, edgeScroll: drag.folderScrollDirection) {
                        folderContents(ids, apps: apps, layout: layout, selection: selection, receiving: true)
                    }.frame(height: layout.viewportHeight)
                } else {
                    folderContents(ids, apps: apps, layout: layout, selection: selection, receiving: true)
                }
            }
            .padding(.horizontal, FolderPanelLayout.sidePadding)
            .padding(.top, FolderPanelLayout.topPadding)
            .padding(.bottom, FolderPanelLayout.bottomPadding)
            .frame(width: layout.width, height: layout.height, alignment: .top)
        }
        .allowsHitTesting(false)
        .onChange(of: target) { _, frame in
            guard drag.destinationFolder == destination else { return }
            drag.destinationPanelFrame = frame
            drag.destinationColumns = layout
        }
        .task(id: destination) {
            guard drag.destinationFolder == destination else { return }
            closingDestination = nil
            drag.destinationPanelFrame = target
            drag.destinationColumns = layout
            drag.destinationItems = ids
            destinationProgress = 0
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            guard drag.destinationFolder == destination else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                destinationProgress = 1
            }
        }
    }

    private func folderIconRoutes(_ ids: [String], span: TileSpan, source: CGRect, target: CGRect,
                                  layout: FolderPanelLayout) -> [FolderIconRoute] {
        let mini = span.columns == 1 && span.rows == 1
        let columns = mini ? 3 : span.columns, rows = mini ? 3 : span.rows
        let gap: CGFloat = mini ? 1.2 : 2.6
        let titleSpace: CGFloat = state.options.folderTileNamesVisible ? (span.columns == 1 || span.rows == 1 ? 15 : 20) : 0
        let preview = CGSize(width: source.width, height: max(1, source.height - titleSpace))
        let inset = folderPreviewInset(size: preview, gap: gap)
        let cell = max(1, min((preview.width - 2 * inset - CGFloat(columns - 1) * gap) / CGFloat(columns),
                              (preview.height - 2 * inset - CGFloat(rows - 1) * gap) / CGFloat(rows)))
        let columnStep = columns > 1 ? (preview.width - 2 * inset - cell) / CGFloat(columns - 1) : 0
        let rowStep = rows > 1 ? (preview.height - 2 * inset - cell) / CGFloat(rows - 1) : 0
        let gridTop = target.minY + FolderPanelLayout.topPadding + FolderPanelLayout.headerHeight + FolderPanelLayout.headerGap
        let panelGrid = CGRect(x: target.minX + FolderPanelLayout.sidePadding, y: gridTop,
                               width: target.width - 2 * FolderPanelLayout.sidePadding, height: layout.viewportHeight)
        var routes: [FolderIconRoute] = []
        for (index, id) in ids.prefix(columns * rows).enumerated() {
            let slot = layout.slotFrame(index, in: panelGrid)
            // Offscreen destination icons belong to the scrolling grid, not the animation.
            guard slot.minY + FolderPanelLayout.iconSide <= panelGrid.maxY else { break }
            let stack = index == FolderPanelLayout.previewStackIndex(itemCount: ids.count, capacity: columns * rows)
            let start = CGPoint(x: source.minX + (columns == 1 ? preview.width / 2 : inset + cell / 2 + CGFloat(index % columns) * columnStep),
                                y: source.minY + (rows == 1 ? preview.height / 2 : inset + cell / 2 + CGFloat(index / columns) * rowStep))
            let shift = stack ? cell * 0.105 : 0
            routes.append(FolderIconRoute(id: id, source: CGPoint(x: start.x - shift, y: start.y + shift),
                                          target: CGPoint(x: slot.midX, y: slot.minY + FolderPanelLayout.iconSide / 2),
                                          sourceSize: cell * (stack ? 0.78 : 1),
                                          targetSize: FolderPanelLayout.iconSide))
        }
        return routes
    }

    private func folderFlight(_ routes: [FolderIconRoute], apps: [String: AppItem], progress: Double) -> some View {
        ForEach(routes) { route in
            folderGridIcon(route.id, apps: apps, size: route.sourceSize + (route.targetSize - route.sourceSize) * progress)
                .position(x: route.source.x + (route.target.x - route.source.x) * progress,
                          y: route.source.y + (route.target.y - route.source.y) * progress)
        }
    }

    private func folderDragArtwork(_ folder: TileFolder, apps: [String: AppItem], span: TileSpan,
                                   size: CGSize, radius: CGFloat) -> NSImage? {
        let shape = RoundedRectangle(cornerRadius: radius, style: .circular)
        let renderer = ImageRenderer(content: collapsedFolderContents(folder, apps: apps, span: span, size: size)
            .background { shape.fill(.primary.opacity(0.075)) }
            .overlay { shape.strokeBorder(.primary.opacity(0.1)) }
            .environment(\.colorScheme, colorScheme))
        renderer.scale = 2
        return renderer.nsImage
    }

    private func collapsedFolderContents(_ folder: TileFolder, apps: [String: AppItem], span: TileSpan,
                                         size: CGSize) -> some View {
        let showsName = state.options.folderTileNamesVisible
        let compact = span.columns == 1 || span.rows == 1
        return VStack(spacing: showsName ? 2 : 0) {
            folderIcon(folder, apps: apps, columns: span.columns, rows: span.rows)
            if showsName {
                Text(folder.name).font(.system(size: compact ? 9 : 11, weight: .medium))
                    .lineLimit(compact ? 1 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, compact ? 3 : 6)
                    .layoutPriority(1)
            }
        }
        .padding(.bottom, showsName ? (compact ? 2 : 4) : 0)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func folderHeader(_ name: String) -> some View {
        ZStack(alignment: .trailing) {
            Group {
                if let draft = folderNameDraft {
                    TextField("文件夹名称", text: Binding(get: { folderNameDraft ?? draft }, set: { folderNameDraft = $0 }))
                        .textFieldStyle(.plain)
                        .focused($folderNameFocused)
                        .onAppear { folderNameFocused = true }
                        .onSubmit { commitFolderName() }
                } else {
                    Text(name).lineLimit(1)
                        .onTapGesture(count: 2) { if state.requireUnlocked() { folderNameDraft = name } }
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityAction(named: Text("重命名")) {
                            if state.requireUnlocked() { folderNameDraft = name }
                        }
                        .help("双击重命名文件夹")
                }
            }
            .multilineTextAlignment(.center)
            .font(.system(size: 22, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)

            Button { dismissFolder() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭文件夹")
        }
        .frame(height: FolderPanelLayout.headerHeight)
    }

    private func folderContents(_ ids: [String], apps: [String: AppItem], layout: FolderPanelLayout,
                                selection: FolderSelection, receiving: Bool = false) -> some View {
        let contents = receiving ? destinationPreview(ids) : (drag.folderReorder?.order ?? ids)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: FolderPanelLayout.columnGap), count: layout.columns),
                  spacing: FolderPanelLayout.rowGap) {
            ForEach(contents, id: \.self) { id in
                let app = apps[id]
                let local = FolderGroup.url(for: id)
                let web = WebTile.url(for: id)
                let name = state.tileCatalog.entries[id]?.name ?? app?.name ?? local?.lastPathComponent ?? web?.host ?? id
                let item = TileSelection(groupID: selection.group, id: id, folderID: selection.tile)
                let selected = selectedTiles.contains(item)
                Button {
                    guard !drag.active, !handleSelectionClick(item) else { return }
                    if let app { state.launch(app) }
                    else if let local { state.launchLocal(local) }
                    else if let web { state.launchWebsite(web) }
                } label: {
                    VStack(spacing: 4) {
                        let side = FolderPanelLayout.iconSide
                        folderGridIcon(id, apps: apps, size: side)
                            .frame(width: side, height: side)
                        if local != nil || web != nil || state.options.folderAppNamesVisible {
                            Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: layout.rowHeight, alignment: .top)
                    .background(Color.accentColor.opacity(selected ? 0.23 : 0), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(FolderItemButtonStyle())
                .opacity(drag.batch.contains(item) || (receiving ? destinationIncomingIDs.contains(id) : drag.folderReorder?.source == id) ? 0 : 1)
                .help(name)
                .accessibilityLabel(name)
                .highPriorityGesture(tileDrag(id: id, from: selection.group, fromFolder: selection.tile,
                                              icon: itemImage(id, apps: apps), folderItems: ids, folderLayout: layout))
                .contextMenu {
                    Button("移回分组") {
                        guard state.requireUnlocked() else { return }
                        withAnimation(insertionMotion) {
                            state.board.takeOutOfFolder(id, folderID: selection.tile, in: selection.group)
                            if state.board.groups.first(where: { $0.id == selection.group })?.tiles
                                .contains(where: { $0.id == selection.tile && $0.folder != nil }) != true {
                                openedFolder = nil
                                folderNameDraft = nil
                            }
                        }
                        state.resizeWindow?()
                    }
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: {
            if receiving {
                drag.destinationGridFrame = $0
                if drag.active, drag.folderScrollDirection != 0 { _ = updateDestination(at: drag.pointer) }
            } else {
                drag.folderGridFrame = $0
                if drag.active, !drag.showsFolderBoard, drag.folderScrollDirection != 0,
                   let source = drag.folderReorder?.source {
                    if drag.batch.isEmpty {
                        withAnimation(insertionPreviewMotion) {
                            drag.reorderFolderPreview(source: source, items: ids, layout: layout, at: drag.pointer, final: true)
                        }
                    } else {
                        let lead = TileSelection(groupID: selection.group, id: source, folderID: selection.tile)
                        updateBatchDrag(at: drag.pointer, lead: lead, folderItems: ids, folderLayout: layout)
                    }
                }
            }
        }
    }

    private var destinationIncomingIDs: [String] {
        guard let item = drag.incomingItem else { return [] }
        return drag.batch.isEmpty ? [item] : drag.batch.map(\.id)
    }

    private func folderPanelLayout(ids: [String], available: CGSize) -> FolderPanelLayout {
        let showsNames = state.options.folderAppNamesVisible || ids.contains {
            FolderGroup.url(for: $0) != nil || WebTile.url(for: $0) != nil
        }
        return FolderPanelLayout(itemCount: ids.count, showsNames: showsNames, available: available)
    }

    private func destinationPreview(_ ids: [String]) -> [String] {
        var preview = ids
        preview.insert(contentsOf: destinationIncomingIDs, at: min(ids.count, drag.destinationInsertion ?? ids.count))
        return preview
    }

    private func folderIcon(_ folder: TileFolder, apps: [String: AppItem], columns: Int, rows: Int,
                            activate: ((String?) -> Void)? = nil) -> some View {
        let miniature = columns == 1 && rows == 1
        let gridColumns = miniature ? 3 : columns
        let gridRows = miniature ? 3 : rows
        let capacity = gridColumns * gridRows
        let ids = Array(folder.apps.filter { state.library.hidden[$0] == nil })
        let slots = Array(ids.prefix(capacity))
        return GeometryReader { area in
            if slots.isEmpty {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            } else {
                let gap: CGFloat = miniature ? 1.2 : 2.6
                let inset = folderPreviewInset(size: area.size, gap: gap)
                let cell = max(1, min(
                    (area.size.width - 2 * inset - CGFloat(gridColumns - 1) * gap) / CGFloat(gridColumns),
                    (area.size.height - 2 * inset - CGFloat(gridRows - 1) * gap) / CGFloat(gridRows)
                ))
                let gridWidth = max(CGFloat(gridColumns) * cell, gridColumns > 1 ? area.size.width - 2 * inset : cell)
                let gridHeight = max(CGFloat(gridRows) * cell, gridRows > 1 ? area.size.height - 2 * inset : cell)
                let xGap = gridColumns > 1 ? (gridWidth - CGFloat(gridColumns) * cell) / CGFloat(gridColumns - 1) : 0
                let yGap = gridRows > 1 ? (gridHeight - CGFloat(gridRows) * cell) / CGFloat(gridRows - 1) : 0
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: xGap), count: gridColumns), spacing: yGap) {
                    ForEach(Array(slots.enumerated()), id: \.offset) { index, id in
                        Group {
                            if index == FolderPanelLayout.previewStackIndex(itemCount: ids.count, capacity: capacity) {
                                let stack = ZStack {
                                    ForEach(Array(ids.dropFirst(index).prefix(3).enumerated()).reversed(), id: \.offset) { layer, extra in
                                        folderGridIcon(extra, apps: apps, size: cell * 0.78)
                                            .offset(x: CGFloat(layer - 1) * cell * 0.105, y: CGFloat(1 - layer) * cell * 0.105)
                                    }
                                }
                                if let activate {
                                    Button { activate(nil) } label: {
                                        stack.frame(width: cell, height: cell).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("打开文件夹 \(folder.name)")
                                } else {
                                    stack.allowsHitTesting(false)
                                }
                            } else if let activate {
                                let label = state.tileCatalog.entries[id]?.name ?? apps[id]?.name
                                    ?? FolderGroup.url(for: id)?.lastPathComponent ?? WebTile.url(for: id)?.host ?? id
                                Button { activate(id) } label: {
                                    folderGridIcon(id, apps: apps, size: cell)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(label)
                                .help(label)
                            } else {
                                folderGridIcon(id, apps: apps, size: cell)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width: cell, height: cell)
                    }
                }
                .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
                .frame(width: area.size.width, height: area.size.height)
            }
        }
    }

    private func folderPreviewInset(size: CGSize, gap: CGFloat) -> CGFloat {
        max(gap, min(size.width, size.height) * 0.055, CGFloat(state.options.tileCornerRadius) * 0.33)
    }

    private func folderMorphRadius(size: CGSize) -> CGFloat {
        let scale = max(0.001, drag.canvasScale)
        return state.options.tileCornerRadius(shortSide: min(size.width, size.height) / scale) * scale
    }

    @ViewBuilder
    private func folderGridIcon(_ id: String, apps: [String: AppItem], size: CGFloat) -> some View {
            Group {
        if let app = apps[id] {
                Image(nsImage: state.compactIcon(for: app))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                itemIcon(id, apps: apps, size: size)
            }
        }
        .modifier(FolderFlightVisibility(id: id))
    }

    private func tileInWindow(_ tileID: String, groupID: UUID) -> CGRect? {
        guard let group = state.groups.first(where: { $0.id == groupID }),
              let tile = group.tiles.first(where: { $0.id == tileID }) else { return nil }
        return drag.targetFrame(group.frame(for: tile))
    }

    private func handleSelectionClick(_ item: TileSelection) -> Bool {
        guard NSEvent.modifierFlags.contains(.command) else {
            selectedTiles = []
            return false
        }
        guard checkDragUnlocked() else { return true }
        if let index = selectedTiles.firstIndex(of: item) {
            selectedTiles.remove(at: index)
        } else {
            selectedTiles.removeAll {
                $0.id == item.id || ($0.groupID == item.groupID && ($0.folderID == item.id || item.folderID == $0.id))
            }
            selectedTiles.append(item)
        }
        return true
    }

    private func batchArtwork(_ selection: [TileSelection], leading: TileSelection) -> NSImage? {
        let apps = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.id, $0) })
        let cards = Array(([leading] + selection.filter { $0 != leading }).prefix(3))
        let renderer = ImageRenderer(content: ZStack(alignment: .topTrailing) {
            ZStack {
                ForEach(Array(cards.enumerated()).reversed(), id: \.offset) { index, item in
                    let shape = tileShape(width: 51, height: 51)
                    Group {
                        if let folder = state.board.tile(for: item)?.folder {
                            folderIcon(folder, apps: apps, columns: 1, rows: 1)
                        } else {
                            itemIcon(item.id, apps: apps, size: 42)
                        }
                    }
                    .frame(width: 51, height: 51)
                    .background(Color(nsColor: .windowBackgroundColor), in: shape)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.primary.opacity(0.13)) }
                    .rotationEffect(.degrees(index == 0 ? 0 : index == 1 ? -9 : 10))
                    .offset(x: index == 0 ? -2 : index == 1 ? -7 : 5, y: index == 0 ? 3 : -4)
                }
            }
            .frame(width: 67, height: 67)
            Text("\(selection.count)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                .background(.red, in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.85)) }
        }.environment(\.colorScheme, colorScheme))
        renderer.scale = 2
        return renderer.nsImage
    }

    private func updateBatchDrag(at point: CGPoint, lead: TileSelection, folderItems: [String], folderLayout: FolderPanelLayout?) {
        if let folderLayout, !drag.showsFolderBoard {
            let outside = !drag.folderFrame.insetBy(dx: 10, dy: 10).contains(point)
            drag.watchFolderExit(outside: outside) {
                withAnimation(insertionPreviewMotion) { drag.folderReorder = nil }
                drag.showsFolderBoard = true
                updateBatchDrag(at: drag.pointer, lead: lead, folderItems: folderItems, folderLayout: folderLayout)
            }
            if outside { drag.folderScrollDirection = 0; return }
            updateFolderEdgeScroll(at: point, panel: drag.folderFrame, layout: folderLayout)
            let moving = drag.batch.map(\.id)
            if drag.batchContainsFolder {
                drag.showsFolderBoard = true
            } else {
                let order = folderItems.filter { !moving.contains($0) }
                let index = folderLayout.nearestSlot(to: point, in: drag.folderGridFrame, count: order.count + 1) ?? order.count
                var preview = order
                preview.insert(contentsOf: moving, at: min(index, order.count))
                let frame = folderLayout.slotFrame(index, in: drag.folderGridFrame)
                if drag.folderReorder?.order != preview {
                    withAnimation(insertionPreviewMotion) {
                        drag.folderReorder = .init(source: lead.id, order: preview, point: point, destination: frame)
                    }
                }
                if !reduceMotion { drag.attract(to: frame) }
                return
            }
        }
        if updateDestination(at: point) { return }
        if let (group, target) = batchMergeTarget(at: point, lead: lead) {
            updateInsertionPreview(nil)
            let frame = drag.targetFrame(group.frame(for: target))
            drag.hoverFolder(target.item.folder == nil ? nil : .init(groupID: group.id, tileID: target.id), item: lead.id)
            drag.highlight(frame)
            if !reduceMotion { drag.attract(to: frame) }
            return
        }
        drag.hoverFolder(nil)
        drag.highlight(nil)
        guard let (group, cell, insertion) = batchPlan(at: point, lead: lead) else {
            updateInsertionPreview(nil)
            drag.attract(to: nil)
            return
        }
        let current = drag.insertionPreview
        if current?.groupID != group.id || current?.cell != cell || current?.insertion != insertion {
            let placements = state.board.previewBatch(drag.batch, in: group.id, at: cell, insertion: insertion, options: state.options)
            updateInsertionPreview(placements.map {
                .init(groupID: group.id, insertion: insertion, cell: cell, tileID: lead.id, sourceGroup: lead.groupID,
                      entryPoint: point, placements: Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }))
            })
        }
        if !reduceMotion, let display = drag.insertionPreview?.placements[group.id],
           let slot = display.tiles.first(where: { $0.id == lead.id }) {
            drag.attract(to: drag.targetFrame(display.frame(for: slot)))
        }
    }

    private func batchMergeTarget(at point: CGPoint, lead: TileSelection) -> (GroupPlacement, BoardPlacement<BoardTile>)? {
        guard !drag.batchContainsFolder,
              let (group, target) = mergeTarget(at: point, excluding: lead.id),
              !drag.batch.contains(where: { $0.id == target.id || ($0.groupID == group.id && $0.folderID == target.id) })
        else { return nil }
        return (group, target)
    }

    private func batchPlan(at point: CGPoint, lead: TileSelection)
        -> (group: GroupPlacement, cell: TileCell?, insertion: TileInsertion)? {
        guard drag.boardFrame.contains(point), let tile = state.board.tile(for: drag.batch.first ?? lead) else { return nil }
        if let footer = groupFooterDrop(at: point, size: tile.size, span: tile.customSpan,
                                        excluding: Set(drag.batch.filter { $0.folderID == nil }.map(\.id))) { return footer }
        if let (group, seam) = insertionTarget(at: point, excluding: lead.id) { return (group, nil, .before(seam)) }
        let canvas = drag.canvasPoint(point)
        guard let group = closestGroup(to: canvas) else { return nil }
        if !group.usesFreePlacement { return (group, nil, group.insertion(at: canvas, excluding: lead.id)) }
        let selected = Set(drag.batch.filter { $0.groupID == group.id && $0.folderID == nil }.map(\.id))
        let remaining = group.excludingFromDrop(selected)
        let cell = remaining.nearestSlot(to: canvas, size: tile.size, span: tile.customSpan, isFolder: tile.folder != nil)
        return (group, cell, .end)
    }

    private func finishBatchDrag(at point: CGPoint, lead: TileSelection, folderItems: [String], folderLayout: FolderPanelLayout?,
                                 fallback: CGRect?) {
        if let destination = drag.destinationFolder, drag.destinationPanelFrame.contains(point) {
            _ = updateDestination(at: point)
            let index = drag.destinationInsertion ?? drag.destinationItems.count
            let anchor = drag.destinationItems.indices.contains(index) ? drag.destinationItems[index] : nil
            let target = TileSelection(groupID: destination.groupID, id: destination.tileID)
            if state.board.placeBatchInFolder(drag.batch, in: target, insertion: anchor.map(TileInsertion.before) ?? .end) != nil {
                let slot = drag.destinationColumns?.slotFrame(index, in: drag.destinationGridFrame)
                if lead.folderID != nil { openedFolder = nil; folderNameDraft = nil }
                selectedTiles = []
                closeDestination(destination)
                drag.finish(at: slot, animate: !reduceMotion)
                state.resizeWindow?()
            } else { drag.finish() }
            return
        }
        if let groupID = lead.groupID, let folderID = lead.folderID, folderLayout != nil,
           !drag.showsFolderBoard, drag.folderFrame.insetBy(dx: 10, dy: 10).contains(point) {
            updateBatchDrag(at: point, lead: lead, folderItems: folderItems, folderLayout: folderLayout)
            if let reorder = drag.folderReorder {
                let accepted = withAnimation(insertionMotion) {
                    if drag.batch.allSatisfy({ $0.groupID == groupID && $0.folderID == folderID }) {
                        state.board.reorderFolderItems(reorder.order, folderID: folderID, in: groupID)
                        return true
                    }
                    let last = drag.batch.last.flatMap { reorder.order.firstIndex(of: $0.id) }
                    let anchor = last.flatMap { reorder.order.dropFirst($0 + 1).first }
                    return state.board.placeBatchInFolder(drag.batch, in: .init(groupID: groupID, id: folderID),
                                                        insertion: anchor.map(TileInsertion.before) ?? .end) != nil
                }
                if accepted { selectedTiles = []; state.resizeWindow?() }
                drag.finish(at: reorder.destination, animate: !reduceMotion)
                return
            }
        }
        if let (group, target) = batchMergeTarget(at: point, lead: lead) {
            let result = withAnimation(insertionMotion) {
                state.board.placeBatchInFolder(drag.batch, in: .init(groupID: group.id, id: target.id), creating: target.item.folder == nil)
            }
            if result != nil { selectedTiles = [] }
            completeDrop(result, in: group.id, fromFolder: lead.folderID, folding: true, fallback: fallback)
        } else if let (group, cell, insertion) = batchPlan(at: point, lead: lead) {
            let accepted = withAnimation(insertionMotion) {
                let accepted = state.board.placeBatch(drag.batch, in: group.id, at: cell, insertion: insertion)
                if accepted { selectedTiles = [] }
                drag.insertionPreview = nil
                return accepted
            }
            completeDrop(accepted ? lead.id : nil, in: group.id, fromFolder: lead.folderID, folding: false, fallback: fallback)
        } else {
            drag.finish(at: fallback.map(drag.targetFrame), animate: !reduceMotion)
        }
    }

    private func tileDropPlan(at pointer: CGPoint, excluding id: String, size: TileSize, span: TileSpan?, isFolder: Bool)
        -> (group: GroupPlacement, cell: TileCell?, insertion: TileInsertion)? {
        guard drag.boardFrame.contains(pointer) else { return nil }
        let center = drag.canvasPoint(drag.ghostCenter)
        let groups = state.groups
        if let (group, seam) = insertionTarget(at: pointer, excluding: id) {
            return (group, nil, .before(seam))
        }
        let candidates = groups.filter { group in
            let frame = group.frame
            return center.x >= frame.minX && center.x < frame.maxX && center.y >= frame.maxY
                && (!state.board.autoAlignApps || center.y <= frame.maxY + group.pitch)
        }
        guard let group = groups.first(where: { $0.frame.contains(center) }) ?? candidates.max(by: {
            $0.frame.maxY < $1.frame.maxY
        }) else { return nil }
        if !state.board.autoAlignApps {
            return (group, group.nearestSlot(to: center, size: size, span: span, excluding: id, isFolder: isFolder), .end)
        }
        guard center.y >= group.frame.minY + GroupPlacement.titleHeight else {
            let first = group.tiles.first { $0.id != id }
            return (group, nil, first.map { .before($0.id) } ?? .end)
        }
        if isFolder, let cell = group.freeFolderSlot(at: center, size: size, span: span, excluding: id) {
            return (group, cell, .end)
        }
        return (group, nil, group.insertion(at: center, excluding: id))
    }

    private func groupFooterDrop(at pointer: CGPoint, size: TileSize, span: TileSpan?, excluding ids: Set<String>)
        -> (group: GroupPlacement, cell: TileCell?, insertion: TileInsertion)? {
        guard drag.boardFrame.contains(pointer) else { return nil }
        let point = drag.canvasPoint(pointer)
        let groups = state.groups
        let displayed = groups.map { drag.insertionPreview?.placements[$0.id] ?? $0 }
        guard let displayedGroup = GroupPlacement.insertionGroup(at: point, in: displayed,
                                                                 gap: CGFloat(state.options.groupGap),
                                                                 allowsBottomExtension: true),
              let group = groups.first(where: { $0.id == displayedGroup.id }) else { return nil }
        let centerX = drag.canvasPoint(drag.ghostCenter).x - (displayedGroup.frame.minX - group.frame.minX)
        let cell = group.bottomInsertionCell(at: centerX, size: size, span: span, excluding: ids)
        let footerY = displayedGroup.frame.minY + GroupPlacement.titleHeight
            + max(0, CGFloat(cell.y) * group.pitch - CGFloat(group.tileGap))
        guard point.y >= footerY else { return nil }
        return (group, cell, .end)
    }

    private func footprintDrop(at pointer: CGPoint, from origin: CGRect?, source: UUID?, excluding id: String, size: TileSize,
                               span: TileSpan?, isFolder: Bool)
        -> (group: GroupPlacement, cell: TileCell?, insertion: TileInsertion)? {
        guard drag.boardFrame.contains(pointer) else { return nil }
        let center = drag.canvasPoint(drag.ghostCenter)
        let point = drag.canvasPoint(pointer)
        let groups = state.groups
        let displayed = groups.map { drag.insertionPreview?.placements[$0.id] ?? $0 }
        let owner = GroupPlacement.insertionGroup(at: point, in: displayed,
                                                  gap: CGFloat(state.options.groupGap), allowsBottomExtension: true)
        if let source, origin != nil, let group = groups.first(where: { $0.id == source }) {
            if owner?.id == source, let cell = group.columnInsertion(at: center, excluding: id) {
                return (group, cell, .inColumn)
            }
            if owner == nil || owner?.id == source,
               let insertion = group.lateralInsertion(at: point, center: center, excluding: id) {
                return (group, insertion.cell, insertion.insertion)
            }
        }
        let trailing = groups.compactMap { group -> (GroupPlacement, TileCell, TileInsertion, CGFloat)? in
            guard let placement = group.edgeInsertion(at: point, size: size, span: span, excluding: id),
                  case .after = placement.insertion else { return nil }
            return (group, placement.cell, placement.insertion, placement.distance)
        }.min { $0.3 < $1.3 }
        if let trailing { return (trailing.0, trailing.1, trailing.2) }
        guard let group = groups.first(where: { $0.frame.contains(center) }) else { return nil }
        guard let insertion = group.footprintInsertion(at: center, from: origin, size: size, span: span,
                                                      excluding: id, isFolder: isFolder) else { return nil }
        if let pointed = GroupPlacement.insertionGroup(at: point, in: displayed, gap: 0, allowsBottomExtension: false),
           pointed.id != group.id { return nil }
        return (group, insertion.cell, insertion.insertion)
    }

    private func explicitGridInsertion(at pointer: CGPoint, excluding id: String, size: TileSize, span: TileSpan?,
                                       isFolder: Bool)
        -> (group: GroupPlacement, cell: TileCell?, insertion: TileInsertion)? {
        guard drag.boardFrame.contains(pointer) else { return nil }
        let point = drag.canvasPoint(pointer)
        let groups = state.groups
        let edge = groups.compactMap { group in
            group.edgeInsertion(at: point, size: size, span: span, excluding: id).map { (group: group, placement: $0) }
        }.min { $0.placement.distance < $1.placement.distance }
        if let edge {
            return (edge.group, edge.placement.cell, edge.placement.insertion)
        }
        let center = drag.canvasPoint(drag.ghostCenter)
        if isFolder {
            guard let group = groups.first(where: { !$0.usesFreePlacement && $0.frame.contains(point) }),
                  let target = group.tiles.first(where: { $0.id != id && group.frame(for: $0).contains(point) }),
                  target.cell.x + min(span?.columns ?? size.width, group.group.width) <= group.group.width
            else { return nil }
            // Whole folders occupy the indicated grid position and reflow the
            // tile underneath, just as an explicit insert at that tile's edge.
            return (group, target.cell, .before(target.id))
        }
        let displayed = groups.map { drag.insertionPreview?.placements[$0.id] ?? $0 }
        let destination = GroupPlacement.insertionGroup(at: point, in: displayed,
                                                        gap: CGFloat(state.options.groupGap), allowsBottomExtension: true)
        let group = groups.first { $0.id == destination?.id } ?? groups.first { $0.frame.contains(center) }
        guard let group,
              let cell = group.overlappingInsertionCell(at: center, size: size, span: span, excluding: id,
                                                        canDisplaceOne: true,
                                                        allowsBottomExtension: true) else { return nil }
        return (group, cell, .end)
    }

    private func dragIsAtOrigin(pointer: CGPoint, sourceRect: CGRect?, fromFolder: String?) -> Bool {
        guard fromFolder == nil, let sourceRect else { return false }
        let center = drag.canvasPoint(drag.ghostCenter)
        let mouse = drag.canvasPoint(pointer)
        let margin = CGFloat(state.options.tileSize + state.options.tileGap) * 0.42
        return sourceRect.contains(mouse) && abs(center.x - sourceRect.midX) < margin
            && abs(center.y - sourceRect.midY) < margin
    }

    private func tileDrag(id: String, from source: UUID?, fromFolder: String? = nil, size: TileSize = .medium,
                          icon: NSImage?, canMerge: Bool = true, sourceRect: CGRect? = nil, span: TileSpan? = nil,
                          folderItems: [String] = [], folderLayout: FolderPanelLayout? = nil,
                          snapshot: (() -> NSImage?)? = nil) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
            .onChanged { value in
                guard resizingFolder == nil, tileResize == nil, checkDragUnlocked() else { return }
                let lead = TileSelection(groupID: source, id: id, folderID: fromFolder)
                if !drag.active {
                    if selectedTiles.contains(lead) {
                        let valid = selectedTiles.filter {
                            state.board.tile(for: $0) != nil && (state.library.hidden[$0.id] != .deep)
                        }
                        if valid.count > 1 {
                            drag.batch = valid
                            drag.batchContainsFolder = valid.contains { state.board.tile(for: $0)?.folder != nil }
                            let frame = CGRect(x: value.startLocation.x - 34, y: value.startLocation.y - 34, width: 68, height: 68)
                            drag.begin(at: value.startLocation, sourceFrame: frame, icon: icon,
                                       snapshot: { batchArtwork(valid, leading: lead) })
                        }
                    } else if !selectedTiles.isEmpty {
                        selectedTiles = []
                    }
                }
                if !drag.batch.isEmpty {
                    drag.follow(value.location)
                    updateBatchDrag(at: value.location, lead: lead, folderItems: folderItems, folderLayout: folderLayout)
                    return
                }
                let originalFrame = sourceRect.map(drag.targetFrame) ?? folderItems.firstIndex(of: id).flatMap {
                    folderLayout?.slotFrame($0, in: drag.folderGridFrame)
                }
                drag.begin(at: value.startLocation, sourceFrame: originalFrame, icon: icon, snapshot: snapshot)
                drag.follow(value.location)
                if fromFolder != nil, !drag.showsFolderBoard {
                    let outside = !drag.folderFrame.insetBy(dx: 10, dy: 10).contains(value.location)
                    drag.watchFolderExit(outside: outside) {
                        withAnimation(insertionPreviewMotion) { drag.folderReorder = nil }
                        drag.showsFolderBoard = true
                        if let (group, tile) = mergeTarget(at: drag.pointer, excluding: id),
                           tile.item.folder != nil, canMerge {
                            drag.hoverFolder(.init(groupID: group.id, tileID: tile.id), item: id)
                        }
                    }
                    if outside { drag.folderScrollDirection = 0; return }
                }
                if let folderLayout, !drag.showsFolderBoard {
                    updateFolderEdgeScroll(at: value.location, panel: drag.folderFrame, layout: folderLayout)
                    withAnimation(insertionPreviewMotion) {
                        drag.reorderFolderPreview(source: id, items: folderItems, layout: folderLayout, at: value.location)
                    }
                    if !reduceMotion { drag.attract(to: drag.folderReorder?.destination) }
                    return
                }
                if updateDestination(at: value.location) { return }
                if dragIsAtOrigin(pointer: value.location, sourceRect: sourceRect, fromFolder: fromFolder) {
                    updateInsertionPreview(nil)
                    drag.appMergeTarget = nil
                    drag.firstColumnMergeReach = nil
                    drag.cancelAppMergePause()
                    drag.hoverFolder(nil)
                    drag.highlight(nil)
                    return
                }
                if canMerge, let (group, tile) = mergeTarget(at: value.location, excluding: id, draggedSize: sourceRect?.size) {
                    let target = TileDragPreview.FolderTarget(groupID: group.id, tileID: tile.id)
                    if needsMergePause(target, draggedSize: sourceRect?.size), drag.appMergeTarget != target {
                        drag.waitForAppMerge(target) {
                            guard !state.board.locked,
                                  let (group, tile) = mergeTarget(at: drag.pointer, excluding: id, draggedSize: sourceRect?.size),
                                  group.id == target.groupID, tile.id == target.tileID else { return }
                            previewMerge(group: group, tile: tile, movingID: id)
                        }
                    } else {
                        drag.cancelAppMergePause()
                        previewMerge(group: group, tile: tile, movingID: id)
                        return
                    }
                } else {
                    drag.cancelAppMergePause()
                }
                drag.appMergeTarget = nil
                drag.hoverFolder(nil)
                let direct = footprintDrop(at: value.location, from: sourceRect, source: source, excluding: id, size: size,
                                           span: span, isFolder: snapshot != nil)
                let explicitInsertion = direct
                    ?? groupFooterDrop(at: value.location, size: size, span: span, excluding: [id])
                    ?? explicitGridInsertion(at: value.location, excluding: id, size: size, span: span,
                                              isFolder: snapshot != nil)
                let plan = explicitInsertion ?? (snapshot != nil || !state.board.autoAlignApps
                    ? tileDropPlan(at: value.location, excluding: id, size: size, span: span, isFolder: snapshot != nil)
                    : proposedInsertion(at: value.location, excluding: id).map { ($0.0, nil, $0.1) })
                if let (group, cell, insertion) = plan {
                    let current = drag.insertionPreview
                    if current?.groupID != group.id || current?.insertion != insertion || current?.cell != cell {
                        let placements = state.board.previewInsertion(id, from: source, fromFolder: fromFolder,
                            in: group.id, at: cell, insertion: insertion, options: state.options)
                        updateInsertionPreview(placements.map {
                            TileDragPreview.InsertionPreview(groupID: group.id, insertion: insertion, cell: cell, tileID: id,
                                sourceGroup: fromFolder == nil ? source : nil, entryPoint: value.location,
                                placements: Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }))
                        })
                    }
                    if !reduceMotion, let display = drag.insertionPreview?.placements[group.id],
                       let slot = display.tiles.first(where: { $0.id == id }) {
                        drag.attract(to: drag.targetFrame(display.frame(for: slot)))
                    }
                    drag.highlight(nil)
                } else {
                    updateInsertionPreview(nil)
                    drag.highlight(nil)
                    if !reduceMotion {
                        if let group = closestGroup(to: drag.canvasPoint(value.location)),
                           group.group.manual, group.frame.contains(drag.canvasPoint(value.location)) {
                            let cell = group.nearestSlot(to: drag.canvasPoint(drag.ghostCenter), size: size, span: span,
                                                         excluding: id, isFolder: snapshot != nil)
                            let x = min(span?.columns ?? size.width, group.group.width)
                            let y = min(span?.rows ?? size.height, snapshot != nil ? group.group.width : BoardTile.maximumTileSpan)
                            let slot = CGRect(x: group.frame.minX + CGFloat(cell.x) * group.pitch,
                                              y: group.frame.minY + GroupPlacement.titleHeight + CGFloat(cell.y) * group.pitch,
                                              width: CGFloat(x) * group.pitch - CGFloat(group.tileGap),
                                              height: CGFloat(y) * group.pitch - CGFloat(group.tileGap))
                            drag.attract(to: drag.targetFrame(slot))
                        }
                    }
                }
            }
            .onEnded { value in
                guard drag.active, !state.board.locked else { drag.finish(); return }
                drag.follow(value.location)
                if !drag.batch.isEmpty {
                    finishBatchDrag(at: value.location, lead: .init(groupID: source, id: id, folderID: fromFolder),
                                    folderItems: folderItems, folderLayout: folderLayout, fallback: sourceRect)
                    return
                }
                if let destination = drag.destinationFolder,
                   drag.destinationPanelFrame.contains(value.location) {
                    _ = updateDestination(at: value.location)
                    let position = drag.destinationInsertion ?? drag.destinationItems.count
                    let anchor = drag.destinationItems.indices.contains(position) ? drag.destinationItems[position] : nil
                    let accepted: Bool
                    if source == destination.groupID && fromFolder == destination.tileID {
                        var order = drag.destinationItems
                        order.insert(id, at: min(order.count, position))
                        state.board.reorderFolderItems(order, folderID: destination.tileID, in: destination.groupID)
                        accepted = true
                    } else {
                        accepted = state.board.putInFolder(id, from: source, fromFolder: fromFolder,
                            folderID: destination.tileID, in: destination.groupID, insertion: anchor.map(TileInsertion.before) ?? .end)
                    }
                    if accepted {
                        let slot = drag.destinationColumns?.slotFrame(position, in: drag.destinationGridFrame)
                        if fromFolder != nil { openedFolder = nil; folderNameDraft = nil }
                        closeDestination(destination)
                        drag.finish(at: slot, animate: !reduceMotion)
                        state.resizeWindow?()
                    } else { drag.finish() }
                    return
                }
                if fromFolder != nil, !drag.showsFolderBoard,
                   !drag.folderFrame.insetBy(dx: 10, dy: 10).contains(value.location) {
                    drag.showsFolderBoard = true
                }
                if let fromFolder, let source, let folderLayout, !drag.showsFolderBoard {
                    withAnimation(insertionMotion) {
                        drag.reorderFolderPreview(source: id, items: folderItems, layout: folderLayout,
                                                  at: value.location, final: true)
                        let order = drag.folderReorder?.order ?? folderItems
                        let destination = drag.folderReorder?.destination
                        if order != folderItems {
                            state.board.reorderFolderItems(order, folderID: fromFolder, in: source)
                        }
                        drag.finish(at: destination, animate: !reduceMotion)
                    }
                    return
                }
                guard drag.boardFrame.contains(value.location) else {
                    updateInsertionPreview(nil)
                    drag.finish(at: sourceRect.map(drag.targetFrame), animate: !reduceMotion)
                    return
                }

                if dragIsAtOrigin(pointer: value.location, sourceRect: sourceRect, fromFolder: fromFolder) {
                    updateInsertionPreview(nil)
                    drag.finish(at: sourceRect.map(drag.targetFrame), animate: !reduceMotion)
                    return
                }
                if canMerge, let (group, tile) = mergeTarget(at: value.location, excluding: id, draggedSize: sourceRect?.size),
                   canCommitMerge(.init(groupID: group.id, tileID: tile.id), draggedSize: sourceRect?.size) {
                    let folderID = withAnimation(reduceMotion ? nil : .easeOut(duration: 0.19)) { () -> String? in
                        drag.insertionPreview = nil
                        if tile.item.folder != nil {
                            return state.board.putInFolder(id, from: source, fromFolder: fromFolder,
                                                           folderID: tile.id, in: group.id) ? tile.id : nil
                        }
                        return state.board.mergeApps(id, from: source, fromFolder: fromFolder,
                                                     onto: tile.id, in: group.id)
                    }
                    completeDrop(folderID, in: group.id, fromFolder: fromFolder, folding: true,
                                 fallback: sourceRect)
                    return
                }
                let direct = footprintDrop(at: value.location, from: sourceRect, source: source, excluding: id, size: size,
                                           span: span, isFolder: snapshot != nil)
                let explicitInsertion = direct
                    ?? groupFooterDrop(at: value.location, size: size, span: span, excluding: [id])
                    ?? explicitGridInsertion(at: value.location, excluding: id, size: size, span: span,
                                              isFolder: snapshot != nil)
                let gridDrop = explicitInsertion ?? ((snapshot != nil || !state.board.autoAlignApps)
                    ? tileDropPlan(at: value.location, excluding: id, size: size, span: span, isFolder: snapshot != nil)
                    : nil)
                if let plan = gridDrop {
                    let placed = withAnimation(insertionMotion) {
                        let ok = state.board.placeTile(id, from: source, fromFolder: fromFolder, in: plan.group.id,
                                                       at: plan.cell, insertion: plan.insertion)
                        drag.insertionPreview = nil
                        return ok
                    }
                    completeDrop(placed ? id : nil, in: plan.group.id, fromFolder: fromFolder, folding: false, fallback: sourceRect)
                    return
                }

                if let preview = drag.insertionPreview,
                   let (group, insertion) = proposedInsertion(at: value.location, excluding: id),
                   preview.groupID == group.id, preview.insertion == insertion {
                    let placed = withAnimation(insertionMotion) {
                        let ok = state.board.placeTile(id, from: source, fromFolder: fromFolder,
                                                       in: group.id, insertion: preview.insertion)
                        drag.insertionPreview = nil
                        return ok
                    }
                    completeDrop(placed ? id : nil, in: group.id, fromFolder: fromFolder, folding: false, fallback: sourceRect)
                    return
                }
                updateInsertionPreview(nil)

                let seam = insertionTarget(at: value.location, excluding: id)
                let pointer = drag.canvasPoint(value.location)
                guard let group = seam?.0 ?? closestGroup(to: pointer) else { drag.finish(); return }
                let onHeading = group.frame.contains(pointer) && pointer.y < group.frame.minY + GroupPlacement.titleHeight
                let cell = seam == nil && group.usesFreePlacement && !onHeading
                    ? group.nearestSlot(to: drag.canvasPoint(drag.ghostCenter), size: size, span: span,
                                        excluding: id, isFolder: snapshot != nil)
                    : nil
                let insertion = seam.map { TileInsertion.before($0.1) }
                    ?? (group.usesFreePlacement || onHeading ? .end : group.insertion(at: pointer, excluding: id))
                let placed = withAnimation(insertionMotion) {
                    state.board.placeTile(id, from: source, fromFolder: fromFolder, in: group.id, at: cell, insertion: insertion)
                }
                completeDrop(placed ? id : nil, in: group.id, fromFolder: fromFolder, folding: false,
                             fallback: sourceRect)
            }
    }

    private func updateFolderEdgeScroll(at point: CGPoint, panel: CGRect, layout: FolderPanelLayout) {
        let top = panel.minY + FolderPanelLayout.topPadding + FolderPanelLayout.headerHeight + FolderPanelLayout.headerGap
        let bottom = panel.maxY - FolderPanelLayout.bottomPadding
        let direction = !layout.scrolls ? 0 : point.y < top + 15 ? -1 : point.y > bottom - 15 ? 1 : 0
        if drag.folderScrollDirection != direction { drag.folderScrollDirection = direction }
    }

    private func updateDestination(at point: CGPoint) -> Bool {
        guard let destination = drag.destinationFolder else { return false }
        let panel = drag.destinationPanelFrame
        guard !panel.isEmpty else { return true }
        if panel.contains(point) {
            drag.enteredDestination = true
            if let layout = drag.destinationColumns { updateFolderEdgeScroll(at: point, panel: panel, layout: layout) }
            let count = drag.destinationItems.count
            let index = drag.destinationColumns?.nearestSlot(to: point, in: drag.destinationGridFrame, count: count + 1) ?? count
            if !reduceMotion, let layout = drag.destinationColumns, !drag.destinationGridFrame.isEmpty {
                drag.attract(to: layout.slotFrame(index, in: drag.destinationGridFrame))
            }
            if drag.destinationInsertion != index {
                withAnimation(insertionPreviewMotion) { drag.destinationInsertion = index }
            }
            return true
        }
        if !drag.enteredDestination, let frame = tileInWindow(destination.tileID, groupID: destination.groupID),
           frame.union(panel).insetBy(dx: -16, dy: -16).contains(point) {
            return true
        }
        closeDestination(destination)
        drag.clearDestination()
        return false
    }

    private func closeDestination(_ destination: TileDragPreview.FolderTarget) {
        guard !reduceMotion else { return }
        closingDestination = destination
        withAnimation(.timingCurve(0.41, 0.04, 0.70, 0.30, duration: 0.24), completionCriteria: .removed) {
            destinationProgress = 0
        } completion: {
            if closingDestination == destination { closingDestination = nil }
        }
    }

    private func completeDrop(_ tile: String?, in groupID: UUID, fromFolder: String?, folding: Bool, fallback: CGRect?) {
        guard let tile else {
            drag.finish(at: fallback.map(drag.targetFrame), animate: !reduceMotion)
            return
        }
        if fromFolder != nil { openedFolder = nil; folderNameDraft = nil }
        drag.finish(at: tileInWindow(tile, groupID: groupID), folding: folding, animate: !reduceMotion)
        if folding && !reduceMotion { drag.receiveInFolder(.init(groupID: groupID, tileID: tile)) }
        state.resizeWindow?()
    }

    private var insertionMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.56)
    }

    private var insertionPreviewMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.37, dampingFraction: 0.60)
    }

    private func updateInsertionPreview(_ preview: TileDragPreview.InsertionPreview?) {
        if preview == nil, drag.insertionPreview == nil { return }
        withAnimation(insertionPreviewMotion) { drag.insertionPreview = preview }
    }

    private func insertionPreviewShows(_ tileID: String, in groupID: UUID, at frame: CGRect) -> Bool {
        guard let displayed = drag.insertionPreview?.placements[groupID],
              let tile = displayed.tiles.first(where: { $0.id == tileID }) else { return false }
        return displayed.frame(for: tile) == frame
    }

    private func needsMergePause(_ target: TileDragPreview.FolderTarget, draggedSize: CGSize?) -> Bool {
        guard let draggedSize, let group = state.groups.first(where: { $0.id == target.groupID }) else { return false }
        return group.requiresMergePause(for: target.tileID, draggedSize: draggedSize)
    }

    private func canCommitMerge(_ target: TileDragPreview.FolderTarget, draggedSize: CGSize?) -> Bool {
        !needsMergePause(target, draggedSize: draggedSize) || drag.appMergeTarget == target
    }

    private func previewMerge(group: GroupPlacement, tile: BoardPlacement<BoardTile>, movingID: String) {
        let target = TileDragPreview.FolderTarget(groupID: group.id, tileID: tile.id)
        drag.appMergeTarget = tile.item.folder == nil ? target : nil
        let frame = group.frame(for: tile)
        if drag.appMergeTarget == nil || !insertionPreviewShows(tile.id, in: group.id, at: frame) {
            updateInsertionPreview(nil)
        }
        drag.hoverFolder(target, item: tile.item.folder == nil ? nil : movingID)
        let targetFrame = drag.targetFrame(frame)
        drag.highlight(targetFrame)
        if !reduceMotion { drag.attract(to: targetFrame) }
    }

    private func proposedInsertion(at point: CGPoint, excluding id: String)
        -> (GroupPlacement, TileInsertion)? {
        guard drag.boardFrame.contains(point) else { return nil }
        let groups = state.groups
        let seam = insertionTarget(at: point, excluding: id)
        if let preview = drag.insertionPreview,
           hypot(preview.entryPoint.x - point.x, preview.entryPoint.y - point.y) <= max(2, 6 * drag.canvasScale),
           let group = groups.first(where: { $0.id == preview.groupID }) {
            return (group, preview.insertion)
        }
        if let (group, seam) = seam {
            return (group, .before(seam))
        }
        let canvas = drag.canvasPoint(point)
        guard let group = groups.first(where: { !$0.usesFreePlacement && $0.frame.contains(canvas) }),
              canvas.y >= group.frame.minY + GroupPlacement.titleHeight else { return nil }
        return (group, group.insertion(at: canvas, excluding: id))
    }

    private func insertionTarget(at point: CGPoint, excluding id: String)
        -> (GroupPlacement, String)? {
        guard drag.boardFrame.contains(point) else { return nil }
        let canvas = drag.canvasPoint(point)
        guard let group = state.groups.first(where: { $0.frame.contains(canvas) }),
              let seam = group.insertionSeam(at: canvas, excluding: id) else { return nil }
        return (group, seam)
    }

    private func mergeTarget(at point: CGPoint, excluding id: String, draggedSize: CGSize? = nil)
        -> (GroupPlacement, BoardPlacement<BoardTile>)? {
        guard drag.boardFrame.contains(point) else { return nil }
        let pointer = drag.canvasPoint(point)
        let groups = state.groups
        if let draggedSize {
            if let firstColumn = firstColumnMergeTarget(at: pointer, draggedSize: draggedSize, in: groups, excluding: id) {
                return firstColumn
            }
            let center = drag.canvasPoint(drag.ghostCenter)
            let footprint = CGRect(x: center.x - draggedSize.width / 2, y: center.y - draggedSize.height / 2,
                                   width: draggedSize.width, height: draggedSize.height)
            let displayed = groups.map { drag.insertionPreview?.placements[$0.id] ?? $0 }
            if let (group, tile) = GroupPlacement.appMergeTarget(
                at: pointer, footprint: footprint, in: displayed,
                beforeInsertion: drag.insertionPreview == nil ? [] : groups, excluding: id
            ),
               state.library.hidden[tile.id] == nil,
               !needsMergePause(.init(groupID: group.id, tileID: tile.id), draggedSize: draggedSize) {
                return (group, tile)
            }
        }
        let pointedGroup = groups.first { $0.frame.contains(pointer) }
        guard let group = pointedGroup, let tile = group.tileForMerge(at: pointer, excluding: id),
              draggedSize == nil || tile.item.folder != nil,
              state.library.hidden[tile.id] == nil else { return nil }
        return (group, tile)
    }

    private func firstColumnMergeTarget(at point: CGPoint, draggedSize: CGSize, in groups: [GroupPlacement],
                                        excluding id: String) -> (GroupPlacement, BoardPlacement<BoardTile>)? {
        if let tracked = drag.firstColumnMergeReach,
           tracked.frame.contains(point),
           let group = groups.first(where: { $0.id == tracked.target.groupID }),
           group.allowsFirstColumnMerge(at: point, onto: tracked.target.tileID, excluding: id),
           let tile = group.tiles.first(where: { $0.id == tracked.target.tileID }),
           state.library.hidden[tile.id] == nil {
            return (group, tile)
        }
        drag.firstColumnMergeReach = nil
        for group in groups where group.frame.contains(point) {
            let displayed = drag.insertionPreview?.placements[group.id]
            for tile in group.tiles where tile.id != id && tile.cell.x == 0 && state.library.hidden[tile.id] == nil {
                guard group.requiresMergePause(for: tile.id, draggedSize: draggedSize),
                      group.allowsFirstColumnMerge(at: point, onto: tile.id, excluding: id) else { continue }
                let reach = group.firstColumnMergeReach(for: tile, draggedSize: draggedSize, displayed: displayed)
                guard reach.contains(point) else { continue }
                drag.firstColumnMergeReach = (.init(groupID: group.id, tileID: tile.id), reach)
                return (group, tile)
            }
        }
        return nil
    }

    private func closestGroup(to point: CGPoint) -> GroupPlacement? {
        func squaredDistance(_ group: GroupPlacement) -> CGFloat {
            let frame = group.frame
            let dx = max(0, frame.minX - point.x, point.x - frame.maxX)
            let dy = max(0, frame.minY - point.y, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
        return state.groups.min { squaredDistance($0) < squaredDistance($1) }
    }
}

private struct FolderIconRoute: Identifiable {
    let id: String
    let source: CGPoint
    let target: CGPoint
    let sourceSize: CGFloat
    let targetSize: CGFloat
}

private struct FolderFlyingIDs: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

private extension EnvironmentValues {
    var folderFlyingIDs: Set<String> {
        get { self[FolderFlyingIDs.self] }
        set { self[FolderFlyingIDs.self] = newValue }
    }
}

private struct FolderFlightVisibility: ViewModifier {
    @Environment(\.folderFlyingIDs) private var flying

    let id: String

    func body(content: Content) -> some View {
        content.opacity(flying.contains(id) ? 0 : 1)
    }
}

private struct FolderMorphScene<Collapsed: View, Expanded: View, Flight: View>: View, Animatable {
    var progress: Double
    let source: CGRect
    let target: CGRect
    let radius: CGFloat
    let onBackdrop: () -> Void
    let flyingIDs: Set<String>
    @ViewBuilder let flight: (Double) -> Flight
    @ViewBuilder let collapsed: () -> Collapsed
    @ViewBuilder let expanded: () -> Expanded

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let frame = folderFrame(from: source, to: target, progress: progress)
        let openAmount = min(1, max(0, progress))
        let details = min(1, max(0, (openAmount - 0.18) / 0.58))
        let preview = 1 - details
        let flying = openAmount > 0 && openAmount < 1
        let shape = RoundedRectangle(cornerRadius: min(radius, min(frame.width, frame.height) / 2), style: .circular)
        ZStack(alignment: .topLeading) {
            Color.black.opacity(openAmount * 0.22).onTapGesture(perform: onBackdrop)
            ZStack {
                if preview > 0 { collapsed().opacity(preview) }
                expanded().opacity(details).allowsHitTesting(openAmount >= 0.95)
            }
            .environment(\.folderFlyingIDs, flying ? flyingIDs : [])
            .frame(width: frame.width, height: frame.height)
            .background {
                shape.fill(.primary.opacity(0.075))
                shape.fill(.regularMaterial).opacity(openAmount)
            }
            .clipShape(shape)
            .position(x: frame.midX, y: frame.midY)
            if flying { flight(openAmount).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }

}

private struct FolderOutlineAnchor {
    let group: UUID
    let tile: String
    let radius: CGFloat
    let bounds: Anchor<CGRect>
}

private struct FolderOutlineAnchors: PreferenceKey {
    static let defaultValue: [String: FolderOutlineAnchor] = [:]

    static func reduce(value: inout [String: FolderOutlineAnchor], nextValue: () -> [String: FolderOutlineAnchor]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

private struct FolderOutline: View, Animatable {
    var progress: Double
    let source: CGRect
    let target: CGRect
    let viewport: CGRect
    let radius: CGFloat
    let dimmed: Bool

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let frame = folderFrame(from: source, to: target, progress: progress)
        let amount = min(1, max(0, progress))
        Canvas { context, _ in
            if amount == 0 && !viewport.isEmpty {
                context.clip(to: Path(viewport.offsetBy(dx: -frame.minX, dy: -frame.minY)))
            }
            let local = CGRect(origin: .zero, size: frame.size).insetBy(dx: 0.5, dy: 0.5)
            let arc = max(0, min(radius, min(frame.width, frame.height) / 2) - 0.5)
            let path = RoundedRectangle(cornerRadius: arc, style: .circular).path(in: local)
            context.stroke(path, with: .color(.primary.opacity((dimmed ? 0.078 : 0.10) + amount * 0.052)), lineWidth: 1)
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
    }
}

private func folderFrame(from: CGRect, to: CGRect, progress: Double) -> CGRect {
    func mix(_ start: CGFloat, _ end: CGFloat) -> CGFloat { start + (end - start) * progress }
    return CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
                  width: max(1, mix(from.width, to.width)), height: max(1, mix(from.height, to.height)))
}

private struct FolderItemButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.76),
                       value: configuration.isPressed)
    }
}

struct FolderPanelLayout {
    static func previewStackIndex(itemCount: Int, capacity: Int) -> Int? {
        capacity > 0 && itemCount > capacity ? capacity - 1 : nil
    }
    static let sidePadding: CGFloat = 17
    static let topPadding: CGFloat = 15
    static let bottomPadding: CGFloat = 15
    static let headerHeight: CGFloat = 33
    static let headerGap: CGFloat = 12
    static let columnGap: CGFloat = 8
    static let rowGap: CGFloat = 8
    static let iconSide: CGFloat = 53
    private static let windowInset = CGSize(width: 12, height: 14)

    let columns: Int
    let width: CGFloat
    let height: CGFloat
    let rowHeight: CGFloat
    let viewportHeight: CGFloat
    let scrolls: Bool

    func frame(near source: CGRect?, in available: CGSize) -> CGRect {
        func clampedOrigin(_ preferred: CGFloat, length: CGFloat, limit: CGFloat, inset: CGFloat) -> CGFloat {
            let margin = min(inset, max(0, (limit - length) / 2))
            return min(max(margin, preferred), max(margin, limit - length - margin))
        }

        let preferredX = (source?.midX ?? available.width / 2) - width / 2
        let preferredY = source.map { $0.maxY - height } ?? (available.height - height) / 2
        return CGRect(
            x: clampedOrigin(preferredX, length: width, limit: available.width, inset: Self.windowInset.width),
            y: clampedOrigin(preferredY, length: height, limit: available.height, inset: Self.windowInset.height),
            width: width, height: height
        )
    }

    func slotFrame(_ index: Int, in grid: CGRect) -> CGRect {
        let width = max(1, (grid.width - CGFloat(columns - 1) * Self.columnGap) / CGFloat(columns))
        return CGRect(x: grid.minX + CGFloat(index % columns) * (width + Self.columnGap),
                      y: grid.minY + CGFloat(index / columns) * (rowHeight + Self.rowGap),
                      width: width, height: rowHeight)
    }

    func nearestSlot(to point: CGPoint, in grid: CGRect, count: Int) -> Int? {
        guard !grid.isEmpty else { return nil }
        return (0..<count).min { a, b in
            func distance(_ index: Int) -> CGFloat {
                let frame = slotFrame(index, in: grid)
                let x = frame.midX - point.x, y = frame.midY - point.y
                return x * x + y * y
            }
            return distance(a) < distance(b)
        }
    }

    init(itemCount: Int, showsNames: Bool, available: CGSize) {
        columns = max(1, min(3, itemCount))
        let gridWidth = CGFloat(columns) * 74 + CGFloat(columns - 1) * Self.columnGap
        let naturalWidth = itemCount == 0 ? 235 : max(174, gridWidth + 2 * Self.sidePadding)
        width = max(1, min(naturalWidth, available.width - 2 * Self.windowInset.width))
        rowHeight = Self.iconSide + (showsNames ? 18 : 0)
        let rows = (itemCount + columns - 1) / columns
        let fullHeight = itemCount == 0 ? 52 : CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * Self.rowGap
        let chrome = Self.headerHeight + Self.headerGap + Self.topPadding + Self.bottomPadding
        let limit = max(1, min(350, available.height - 2 * Self.windowInset.height - chrome))
        scrolls = itemCount > 0 && fullHeight > limit
        if scrolls {
            let halfIcon = Self.iconSide / 2
            let pitch = rowHeight + Self.rowGap
            let fullRows = max(0, floor((limit - halfIcon) / pitch))
            viewportHeight = min(limit, fullRows * pitch + halfIcon)
        } else {
            viewportHeight = min(fullHeight, limit)
        }
        height = chrome + viewportHeight
    }
}

private struct ToolbarLockBubble<Search: View, Lock: View>: View, Animatable {
    var progress: CGFloat
    let buttonWidth: CGFloat
    @ViewBuilder let search: () -> Search
    @ViewBuilder let lock: () -> Lock

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let amount = min(1, max(0, progress))
        let stretch = 4 * amount * (1 - amount)
        let scale = 0.3 + 0.7 * max(0, progress)
        let xScale = scale + stretch * 0.24
        let lockOffset = -buttonWidth * 0.55 * pow(1 - amount, 1.2)
        let separation = (buttonWidth + 9) * amount
        search()
            .padding(.trailing, separation)
            .overlay(alignment: .trailing) {
                ZStack(alignment: .trailing) {
                    connection(amount: amount, separation: separation, lockOffset: lockOffset, scale: xScale)
                    lock()
                        .scaleEffect(x: xScale, y: scale - stretch * 0.14)
                        .offset(x: lockOffset)
                        .opacity(Double(min(1, amount * amount * 1.8)))
                }
            }
    }

    private func connection(amount: CGFloat, separation: CGFloat, lockOffset: CGFloat, scale: CGFloat) -> some View {
        let width = buttonWidth + 12
        let left = width - separation - 1.5
        let right = width + lockOffset - buttonWidth / 2 * (1 + scale) + 1.5
        let length = max(0, right - left)
        let pinch = min(1, max(0, (0.99 - amount) / 0.15))
        let halfHeight = 7 * pinch
        let middle = CGFloat(10)
        return Path { path in
            guard length > 0, pinch > 0, amount > 0.5 else { return }
            path.move(to: CGPoint(x: left, y: middle - halfHeight))
            path.addQuadCurve(to: CGPoint(x: right, y: middle - halfHeight),
                              control: CGPoint(x: left + length / 2, y: middle + halfHeight * 0.20))
            path.addLine(to: CGPoint(x: right, y: middle + halfHeight))
            path.addQuadCurve(to: CGPoint(x: left, y: middle + halfHeight),
                              control: CGPoint(x: left + length / 2, y: middle - halfHeight * 0.20))
            path.closeSubpath()
        }
        .fill(.primary.opacity(0.08))
        .frame(width: width, height: middle * 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TileEdgeArtwork: View {
    let artwork: TileIconArtwork.EdgeArtwork
    let subject: CGRect

    var body: some View {
        Canvas(opaque: true) { context, size in
            if let plate = artwork.solidExtension {
                let tint = Color(red: plate.red, green: plate.green, blue: plate.blue)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(tint))
                context.draw(Image(nsImage: artwork.image), in: subject)
                return
            }
            let left = subject.minX, right = subject.maxX
            let top = subject.minY, bottom = subject.maxY
            let outside = [
                CGRect(x: left, y: 0, width: subject.width, height: top),
                CGRect(x: left, y: bottom, width: subject.width, height: size.height - bottom),
                CGRect(x: 0, y: top, width: left, height: subject.height),
                CGRect(x: right, y: top, width: size.width - right, height: subject.height),
                CGRect(x: 0, y: 0, width: left, height: top),
                CGRect(x: right, y: 0, width: size.width - right, height: top),
                CGRect(x: 0, y: bottom, width: left, height: size.height - bottom),
                CGRect(x: right, y: bottom, width: size.width - right, height: size.height - bottom)
            ]
            for (strip, rect) in zip(artwork.slices, outside) where rect.width > 0 && rect.height > 0 {
                context.draw(Image(nsImage: strip), in: rect.insetBy(dx: -0.5, dy: -0.5))
            }
            let fade = min(14, subject.width * 0.24)
            blendEdge(context, color: artwork.edgeColors[0], rect: CGRect(x: 0, y: 0, width: size.width, height: top),
                      from: CGPoint(x: 0, y: top), to: CGPoint(x: 0, y: top - fade))
            blendEdge(context, color: artwork.edgeColors[1],
                      rect: CGRect(x: 0, y: bottom, width: size.width, height: size.height - bottom),
                      from: CGPoint(x: 0, y: bottom), to: CGPoint(x: 0, y: bottom + fade))
            blendEdge(context, color: artwork.edgeColors[2], rect: outside[2],
                      from: CGPoint(x: left, y: 0), to: CGPoint(x: left - fade, y: 0))
            blendEdge(context, color: artwork.edgeColors[3], rect: outside[3],
                      from: CGPoint(x: right, y: 0), to: CGPoint(x: right + fade, y: 0))
            context.draw(Image(nsImage: artwork.image), in: subject)
        }
        .accessibilityHidden(true)
    }

    private func blendEdge(_ context: GraphicsContext, color: AppIconColor, rect: CGRect, from: CGPoint, to: CGPoint) {
        guard rect.width > 0, rect.height > 0, from != to else { return }
        let tint = Color(red: color.red, green: color.green, blue: color.blue)
        let horizontal = from.y == to.y
        let length = horizontal ? rect.width : rect.height
        let end = CGPoint(x: horizontal ? (to.x < from.x ? rect.minX : rect.maxX) : from.x,
                          y: horizontal ? from.y : (to.y < from.y ? rect.minY : rect.maxY))
        let transition = min(1, hypot(to.x - from.x, to.y - from.y) / length)
        let gradient = Gradient(stops: [.init(color: .clear, location: 0),
                                        .init(color: tint, location: transition),
                                        .init(color: tint, location: 1)])
        context.fill(Path(rect), with: .linearGradient(gradient, startPoint: from, endPoint: end))
    }
}

private struct PageDotLiquid: Shape {
    var from: CGFloat
    var to: CGFloat
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let t = min(1, max(0, progress))
        let pull = sin(.pi * t)
        let direction: CGFloat = to >= from ? 1 : -1
        let stretch = min(abs(to - from) * 0.35, 12) * pull
        let center = from + (to - from) * t
        let tail = center - direction * stretch * 0.84
        let head = center + direction * stretch * 0.54
        let height = 9 - 2.1 * pull
        return Path(roundedRect: CGRect(x: min(tail, head) - 4.5, y: rect.midY - height / 2,
                                        width: abs(head - tail) + 9, height: height),
                    cornerRadius: height / 2)
    }
}

private enum SidebarSection: Hashable {
    case suggested, recent, all, letter(String), hidden, search
}

private struct SidebarRowStyle: ButtonStyle {
    var canHighlight: () -> Bool

    func makeBody(configuration: Configuration) -> some View {
        Highlight(label: configuration.label, canHighlight: canHighlight)
    }

    private struct Highlight: View {
        let label: Configuration.Label
        let canHighlight: () -> Bool
        @State private var hovered = false

        var body: some View {
            label
                .background(.primary.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
                .onHover { hovered = $0 && canHighlight() }
        }
    }
}

private enum SidebarEntry: Identifiable {
    case heading(SidebarSection)
    case app(SidebarSection, AppItem)
    case message(SidebarSection, String)

    enum ID: Hashable {
        case heading(SidebarSection)
        case app(SidebarSection, String)
        case message(SidebarSection)
    }

    var id: ID {
        switch self {
        case .heading(let section): .heading(section)
        case .app(let section, let app): .app(section, app.id)
        case .message(let section, _): .message(section)
        }
    }
}
