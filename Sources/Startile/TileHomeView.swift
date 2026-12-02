import SwiftUI

struct TileHomeView: View {
    @Bindable var state: LauncherState
    let resize: (Bool, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedGroup: UUID?
    @State private var editingName: UUID?
    @State private var nameDraft = ""
    @State private var sidebarDragStart: Int?
    @State private var sidebarDividerHovered = false
    @State private var hoveredGroupMenu: UUID?
    @State private var confirmDeletePage = false
    @State private var drag = TileDragPreview()
    @State private var openedFolder: FolderSelection?

    private struct FolderSelection {
        let group: UUID
        let tile: String
        let origin: CGPoint?
    }
    @State private var hoveredTile: String?
    @State private var resizingFolder: FolderResizeDraft?

    private struct FolderResizeDraft {
        let group: UUID
        let id: String
        let span: TileSpan
    }
    private let space = "Startile window"
    static let padding: CGFloat = 18
    static let sidebarDividerWidth: CGFloat = 8
    private static let dragRoom: CGFloat = 160

    var body: some View {
        VStack(spacing: 0) {
            resizeHandle(top: true)
            toolbar
            Divider()
            HStack(spacing: 0) {
                if state.options.sidebarVisible || !state.query.isEmpty {
                    sidebar.frame(width: CGFloat(state.sidebarWidth))
                    sidebarDivider
                }
                board
            }
            if state.board.pageCount > 1 { pageControls }
            resizeHandle(top: false)
        }
        .background { panelBackground }
        .overlay { folderOverlay }
        .overlay { DragPreview(preview: drag).allowsHitTesting(false).accessibilityHidden(true) }
        .clipShape(RoundedRectangle(cornerRadius: CGFloat(state.panelCornerRadius), style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: CGFloat(state.panelCornerRadius), style: .continuous).strokeBorder(.primary.opacity(0.13)).allowsHitTesting(false) }
        .coordinateSpace(.named(space))
        .modifier(CornerReveal(progress: state.revealProgress, corner: state.revealCorner, screenOffset: state.revealScreenOffset))
        .padding(.leading, state.revealInsets.leading)
        .padding(.bottom, state.revealInsets.bottom)
        .onAppear { [drag] in
            state.canPageSwipe = { [weak drag] in
                guard let drag else { return false }
                return !drag.active && drag.allowsTitleClicks
            }
            state.groupTitleAt = { [weak drag] point in
                guard let drag, drag.allowsTitleClicks, !drag.active, drag.boardFrame.contains(point) else { return nil }
                return drag.titleFrames.first { $0.value.contains(point) }?.key
            }
        }
        .onChange(of: state.board.pageID) { _, _ in editingName = nil; openedFolder = nil; resizingFolder = nil; drag.finish() }
        .onChange(of: openedFolder != nil) { _, opened in drag.allowsTitleClicks = !opened }
        .onChange(of: state.renameRequest) { _, id in
            if let id {
                state.renameRequest = nil
                renameGroup(id)
            }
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
        .onChange(of: state.focusRequest) { _, _ in searchFocused = true }
        .onChange(of: state.query) { _, _ in state.resizeWindow?() }
        .onChange(of: state.revealProgress) { _, value in
            if value == 0 {
                if let id = editingName { commitGroupName(id) }
                if sidebarDragStart != nil { finishSidebarDrag() }
                openedFolder = nil
                drag.finish()
            }
        }
        .onExitCommand {
            if editingName != nil { editingName = nil; focusedGroup = nil }
            else if openedFolder != nil { dismissFolder() }
            else if !state.query.isEmpty { state.query = "" }
            else if state.editing { state.editing = false }
            else { state.close?() }
        }
        .alert("Startile", isPresented: Binding(get: { state.error != nil || state.showsLockNotice },
                                                set: { if !$0 { state.dismissNotice() } })) {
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

    @ViewBuilder
    private var panelBackground: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(state.panelCornerRadius), style: .continuous)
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
        HStack(spacing: 9) {
            Label("Startile", systemImage: "square.grid.2x2.fill")
                .font(.headline)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索应用", text: $state.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit {
                        if !state.query.isEmpty, let first = state.shownApps.first { state.launch(first) }
                    }
            }
            .padding(7)
            .background(.primary.opacity(0.07), in: RoundedRectangle(
                cornerRadius: min(17, CGFloat(state.panelCornerRadius) * 0.62), style: .continuous))
            if state.board.locked {
                Button {
                    state.board.unlockCurrentPage(state.board.pageID)
                } label: { Image(systemName: "lock.fill") }
                    .help("解锁第 \(state.board.pageIndex + 1) 页")
                    .accessibilityLabel("解锁当前页面")
            }
            Button {
                guard state.requireUnlocked() else { return }
                state.editing.toggle()
            } label: {
                Image(systemName: state.editing ? "checkmark" : "square.and.pencil")
            }.accessibilityLabel(state.editing ? "完成编辑" : "编辑布局").help(state.editing ? "完成编辑" : "编辑布局")
            Button {
                state.openSettings?()
            } label: {
                Image(systemName: "gearshape")
            }.accessibilityLabel("设置").help("设置")
        }
        .padding(.horizontal, Self.padding).padding(.bottom, 9)
    }

    private var pageControls: some View {
        HStack(spacing: 12) {
            Button { state.selectPage(state.board.pageIndex - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(state.board.pageIndex == 0).accessibilityLabel("上一页")
            ForEach(0..<state.board.pageCount, id: \.self) { index in
                Button { state.selectPage(index) } label: {
                    Circle().fill(index == state.board.pageIndex ? Color.primary : Color.secondary.opacity(0.44))
                        .frame(width: index == state.board.pageIndex ? 9 : 6,
                               height: index == state.board.pageIndex ? 9 : 6)
                        .frame(width: 20, height: 24)
                        .contentShape(Rectangle())
                }.accessibilityLabel("第 \(index + 1) 页")
                    .accessibilityAddTraits(index == state.board.pageIndex ? .isSelected : [])
            }
            Button { state.selectPage(state.board.pageIndex + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(state.board.pageIndex + 1 == state.board.pageCount).accessibilityLabel("下一页")
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .semibold))
        .padding(.top, 4)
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
        Button(state.board.locked ? "解锁此页面" : "锁定此页面", systemImage: state.board.locked ? "lock.open" : "lock") {
            if !state.board.locked { state.editing = false; editingName = nil; drag.finish() }
            state.board.toggleLock()
        }
        if state.board.manual && !state.board.locked {
            Button("紧凑排列分组", systemImage: "rectangle.grid.2x2") {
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

    private func resizeHandle(top: Bool) -> some View {
        Capsule()
            .fill(.secondary.opacity(0.45))
            .frame(width: 31, height: 3)
            .frame(maxWidth: .infinity)
            .frame(height: 12)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { _ in if checkDragUnlocked() { resize(top, false) } }
                .onEnded { _ in if !state.board.locked { resize(top, true) } })
            .help(top ? "拖动调整窗口上边缘" : "拖动调整窗口下边缘")
    }

    private var sidebarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(sidebarDividerHovered || sidebarDragStart != nil ? 0.27 : 0.11))
            .frame(width: 1)
            .frame(width: Self.sidebarDividerWidth)
            .frame(maxHeight: .infinity)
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
        VerticalScroll(proximityWidth: 21) {
            LazyVStack(alignment: .leading, spacing: 3) {
                ForEach(sidebarEntries) { entry in
                    switch entry {
                    case .heading(let section): sidebarSectionHeading(section)
                    case .app(_, let app): sidebarRow(app)
                    case .message(_, let message):
                        Text(message).font(.callout).foregroundStyle(.secondary).padding(.leading, 7)
                    }
                }
            }
            .padding(12)
        }
        .background(.primary.opacity(0.035))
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

    private func sidebarRow(_ app: AppItem) -> some View {
        Button { if !drag.active { state.launch(app) } } label: {
            HStack(spacing: 8) {
                appIcon(app, size: 25)
                Text(app.name).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 7).frame(height: 33)
            .background(.primary.opacity(hoveredTile == app.id ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if !drag.active { hoveredTile = $0 ? app.id : nil } }
        .highPriorityGesture(tileDrag(id: app.id, from: nil, icon: state.icon(for: app)))
            .contextMenu { sidebarMenu(app) }
    }

    @ViewBuilder
    private func sidebarMenu(_ app: AppItem) -> some View {
        Menu("固定到…") {
            ForEach(state.groups) { group in
                Button(group.group.name) {
                    guard state.requireUnlocked() else { return }
                    state.board.placeTile(app.id, in: group.id)
                    state.resizeWindow?()
                }.disabled(group.group.tiles.contains { $0.id == app.id })
                ForEach(group.group.tiles.filter { $0.folder != nil }) { tile in
                    if let folder = tile.folder {
                        Button("\(group.group.name) / \(folder.name)") {
                            if state.requireUnlocked() { state.board.putInFolder(app.id, folderID: tile.id, in: group.id) }
                        }.disabled(folder.apps.contains(app.id))
                    }
                }
            }
        }.disabled(state.groups.isEmpty)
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
            ZStack(alignment: .topLeading) {
                ForEach(indices, id: \.self) { index in
                    boardPage(index: index, current: index == current, size: viewport.size)
                        .id(state.board.id(forPage: index))
                        .frame(width: viewport.size.width, height: viewport.size.height)
                        .offset(x: slide?.offset(for: index, width: viewport.size.width) ?? 0)
                        .accessibilityHidden(index != current)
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

    private func boardPage(index: Int, current: Bool, size: CGSize) -> some View {
        let pageID = state.board.id(forPage: index)
        let placements = state.board.placements(forPage: index, options: state.options)
        let maxX = placements.map(\.frame.maxX).max() ?? 0
        let preview = current ? drag.insertionPreview : nil
        let groupPreview = current ? drag.groupPreview : nil
        let prospective = preview?.placements ?? groupPreview?.placements
        let maxY = placements.map { (prospective?[$0.id] ?? $0).frame.maxY }.max() ?? 0
        let extra = (current && state.editing) ? Self.dragRoom : 0
        let width = max(1, size.width - Self.padding * 2)
        let fit = BoardWidthFit(viewportWidth: width, contentWidth: maxX)
        let height = max((size.height - Self.padding * 2) / fit.scale,
                         maxY + extra / fit.scale, 1)
        let apps = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.id, $0) })
        return VerticalScroll {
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
        let slot = preview?.groupID == item.id ? preview.flatMap { displayTiles[$0.tileID] } : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if editingName == item.id {
                    TextField("群组名称", text: $nameDraft)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedGroup, equals: item.id)
                        .onSubmit { commitGroupName(item.id) }
                        .task(id: item.id) {
                            await Task.yield()
                            if editingName == item.id { focusedGroup = item.id }
                        }
                } else {
                    Text(item.group.name.isEmpty ? "新分组" : item.group.name)
                        .font(.callout.weight(.semibold)).lineLimit(1)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                        .gesture(groupDrag(item))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: {
                            drag.titleFrames[item.id] = $0
                        }
                        .onDisappear { drag.titleFrames[item.id] = nil }
                        .accessibilityAction(named: Text("重命名")) { renameGroup(item.id) }
                        .help("双击改名，拖动调整顺序")
                }
                Spacer(minLength: 0)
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
                if item.group.manual && (state.editing) {
                    grid(display)
                }
                if item.tiles.isEmpty {
                    Text("拖入应用").font(.caption).foregroundStyle(.secondary)
                        .padding(9).allowsHitTesting(false)
                }
                ForEach(item.tiles.filter { state.library.hidden[$0.id] == nil }) { tile in
                    let position = displayTiles[tile.id] ?? tile
                    let lifted = preview?.tileID == tile.id && (preview?.sourceGroup == item.id || preview?.groupID == item.id)
                    // Keep the original gesture view mounted even if the prospective layout moves its tile.
                    tileView(tile, apps: apps, in: item)
                        .opacity(lifted ? 0 : 1)
                        .transition(.scale(scale: 0.93).combined(with: .opacity))
                        .offset(x: CGFloat(position.cell.x) * item.pitch, y: CGFloat(position.cell.y) * item.pitch)
                }
                if let slot {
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
    }

    private func renameGroup(_ id: UUID) {
        guard state.requireUnlocked(), let group = state.board.groups.first(where: { $0.id == id }) else { return }
        if let editingName, editingName != id { commitGroupName(editingName) }
        nameDraft = group.name
        editingName = id
    }

    private func commitGroupName(_ id: UUID) {
        guard editingName == id else { return }
        let name = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        editingName = nil
        focusedGroup = nil
        if !name.isEmpty { state.board.updateGroup(id) { $0.name = name } }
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
                Button(item.group.manual ? "关闭手动摆放磁贴" : "开启手动摆放磁贴") {
                    state.board.setManual(!item.group.manual, group: item.group)
                    state.resizeWindow?()
                }
                Divider()
                Menu("删除", systemImage: "trash") {
                    Button("此群组", role: .destructive) {
                        state.board.removeGroup(item.id); state.resizeWindow?()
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
        RoundedRectangle(cornerRadius: state.options.tileCornerRadius(shortSide: min(width, height)), style: .continuous)
    }

    private func tileGradient(_ color: AppIconColor) -> LinearGradient {
        let base = Color(red: color.red, green: color.green, blue: color.blue)
        let top = Color(red: color.red * 0.88 + 0.12, green: color.green * 0.88 + 0.12, blue: color.blue * 0.88 + 0.12)
        let bottom = color.prefersDarkText
            ? base
            : Color(red: color.red * 0.78, green: color.green * 0.78, blue: color.blue * 0.78)
        return LinearGradient(stops: [.init(color: top, location: 0), .init(color: base, location: 0.56),
                                      .init(color: bottom, location: 1)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func blendedTileIcon(_ icon: NSImage, size: CGFloat) -> some View {
        Image(nsImage: icon)
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .mask {
                RadialGradient(stops: [.init(color: .white, location: 0.55),
                                       .init(color: .white.opacity(0.82), location: 0.70),
                                       .init(color: .clear, location: 1)],
                               center: .center, startRadius: 0, endRadius: size / 2)
            }
    }

    private func tileView(_ tile: BoardPlacement<BoardTile>, apps: [String: AppItem], in item: GroupPlacement) -> some View {
        let app = apps[tile.id]
        let local = FolderGroup.url(for: tile.id)
        let website = WebTile.url(for: tile.id)
        let details = state.tileCatalog.entries[tile.id]
        let folder = tile.item.folder
        let compact = folder == nil ? tile.item.size == .small : tile.width == 1 || tile.height == 1
        let showName = folder != nil ? state.options.folderTileNamesVisible
            : !compact && (local != nil || website != nil || state.options.appTileNamesVisible)
        let hoverID = item.id.uuidString + tile.id
        let name = folder?.name ?? details?.name ?? app?.name ?? local?.lastPathComponent
            ?? website?.host ?? tile.id.split(separator: ".").last.map(String.init) ?? tile.id
        let tileWidth = CGFloat(tile.width) * item.pitch - CGFloat(item.tileGap)
        let tileHeight = CGFloat(tile.height) * item.pitch - CGFloat(item.tileGap)
        let shape = tileShape(width: tileWidth, height: tileHeight)
        let artwork = state.options.appIconColorEnabled && folder == nil ? app.flatMap { state.artwork(for: $0) } : nil
        let iconColor = artwork?.color
        let foreground = iconColor.map { $0.prefersDarkText ? Color.black : Color.white } ?? .primary
        let hovered = hoveredTile == hoverID
        return Button {
            guard !drag.active else { return }
            if folder != nil { showFolder(in: item.id, tile: tile.id) }
            else if let app, !state.editing { state.launch(app) }
            else if let local, !state.editing { state.launchLocal(local) }
            else if let website, !state.editing { state.launchWebsite(website) }
        } label: {
            VStack(spacing: showName ? 2 : 0) {
                if let folder {
                    folderIcon(folder, apps: apps, columns: tile.width, rows: tile.height)
                } else {
                    GeometryReader { geometry in
                        let side = min(geometry.size.width, geometry.size.height)
                        let scale = state.options.iconScale * (tile.item.size == .large || compact ? 0.98 : 0.93)
                        if let app, let artwork {
                            let size = min(side * 1.30, side * scale * 1.30)
                            Group {
                                if let foreground = artwork.foreground {
                                    Image(nsImage: foreground).resizable().frame(width: size, height: size)
                                } else {
                                    blendedTileIcon(state.icon(for: app), size: size)
                                }
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                        } else {
                            itemIcon(tile.id, apps: apps, size: side * scale, limit: side)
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
                        .layoutPriority(1)
                }
            }
            .padding(.bottom, showName ? (compact ? 2 : 4) : 0)
            .frame(width: tileWidth, height: tileHeight)
            .foregroundStyle(foreground)
            .background {
                if let iconColor {
                    shape.fill(tileGradient(iconColor))
                } else {
                    shape.fill(.primary.opacity(hovered ? 0.135 : 0.075))
                }
            }
            .clipShape(shape)
            .overlay {
                if iconColor == nil || hovered {
                    shape.strokeBorder(foreground.opacity(iconColor == nil ? 0.10 : 0.18)).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if !drag.active { hoveredTile = $0 ? hoverID : nil } }
        .highPriorityGesture(tileDrag(id: tile.id, from: item.id, size: tile.item.size,
                                      icon: itemImage(tile.id, apps: apps) ?? NSImage(
                                        systemSymbolName: folder == nil ? "app.dashed" : "folder.fill", accessibilityDescription: nil),
                                      canMerge: folder == nil, sourceRect: item.frame(for: tile), span: tile.item.folderSpan))
        .overlay(alignment: .topLeading) {
            if let draft = resizingFolder, draft.id == tile.id, draft.group == item.id {
                let width = CGFloat(draft.span.columns) * item.pitch - CGFloat(item.tileGap)
                let height = CGFloat(draft.span.rows) * item.pitch - CGFloat(item.tileGap)
                tileShape(width: width, height: height)
                    .strokeBorder(Color.accentColor.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: width, height: height)
                    .fixedSize()
                    .offset(x: CGFloat(min(0, item.group.width - tile.cell.x - draft.span.columns)) * item.pitch)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if folder != nil { folderResizeHandle(tile, group: item, hovered: hoveredTile == hoverID) }
        }
        .help(folder.map { "\($0.name) · \($0.apps.count) 个项目" } ?? name)
        .accessibilityLabel(name)
        .contextMenu {
            if state.board.locked {
                Button("磁贴设置…") { state.requireUnlocked() }
                Button("解锁此页面") { state.board.toggleLock() }
            } else {
                if folder == nil {
                Picker("磁贴尺寸", selection: Binding(get: { tile.item.size }, set: { size in
                    state.board.updateGroup(item.id) { group in
                        if let index = group.tiles.firstIndex(where: { $0.id == tile.id }) { group.tiles[index].size = size }
                    }
                    state.resizeWindow?()
                })) {
                    ForEach(TileSize.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                }
                if state.board.pageCount > 1 {
                    Menu("移动到…") {
                        ForEach(0..<state.board.pageCount, id: \.self) { page in
                            if page != state.board.pageIndex {
                                Button("第 \(page + 1) 页") {
                                    if state.board.moveTile(tile.id, from: item.id, toPage: page) {
                                        state.resizeWindow?()
                                    }
                                }.disabled(state.board.isPageLocked(page))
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
                        state.board.updateGroup(item.id) { $0.tiles.removeAll { $0.id == tile.id } }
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
                    .background(Color(nsColor: WebTile.color(from: details.color)), in: RoundedRectangle(cornerRadius: size * 0.21))
            } else {
                Image(systemName: "globe").font(.system(size: size * 0.55, weight: .semibold))
                    .frame(width: size, height: size).foregroundStyle(Color.accentColor)
            }
        } else {
            Image(systemName: "app.dashed").font(.system(size: size * 0.55))
                .frame(width: size, height: size).foregroundStyle(.secondary)
        }
    }

    private func folderResizeHandle(_ tile: BoardPlacement<BoardTile>, group: GroupPlacement, hovered: Bool) -> some View {
        let draft = resizingFolder.flatMap { $0.id == tile.id && $0.group == group.id ? $0.span : nil }
        return Image(systemName: "arrow.down.right")
            .font(.system(size: 8, weight: .semibold))
            .frame(width: 18, height: 18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
            .opacity(hovered || draft != nil ? 1 : 0.01)
            .padding(2)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: .bottomTrailing))
            .onHover { if $0 { hoveredTile = group.id.uuidString + tile.id } }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                .onChanged { value in
                    guard checkDragUnlocked() else { return }
                    let scale = max(0.001, drag.canvasScale * group.pitch)
                    let columns = max(1, min(group.group.width, tile.width + Int((value.translation.width / scale).rounded())))
                    let rows = max(1, min(group.group.width, tile.height + Int((value.translation.height / scale).rounded())))
                    let span = TileSpan(columns: columns, rows: rows)
                    if draft != span { resizingFolder = FolderResizeDraft(group: group.id, id: tile.id, span: span) }
                }
                .onEnded { _ in
                    guard let draft = resizingFolder, draft.id == tile.id, draft.group == group.id else { return }
                    resizingFolder = nil
                    withAnimation(insertionMotion) { state.board.resizeFolder(tile.id, in: group.id, span: draft.span) }
                    state.resizeWindow?()
                })
            .overlay(alignment: .topLeading) {
                if let draft {
                    Text("\(draft.columns) × \(draft.rows)").font(.caption2.monospacedDigit())
                        .padding(3).fixedSize().background(.regularMaterial, in: Capsule())
                        .offset(y: -21).allowsHitTesting(false)
                }
            }
            .help("拖动文件夹边缘改变尺寸")
    }

    private func appIcon(_ app: AppItem, size: CGFloat) -> some View {
        Image(nsImage: state.icon(for: app)).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
    }

    private func groupDrag(_ item: GroupPlacement) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(space))
            .onChanged { value in
                guard checkDragUnlocked() else { return }
                drag.begin(at: value.startLocation, sourceFrame: drag.targetFrame(item.frame), icon: nil, outline: true)
                drag.follow(value.location)
                let target = groupTarget(at: value.location, excluding: item.id)
                if drag.groupPreview?.target == target?.id { return }
                let candidate = target.flatMap { target in
                    state.board.previewGroupOrder(item.id, over: target.id, options: state.options).map {
                        TileDragPreview.GroupPreview(source: item.id, target: target.id,
                            placements: Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }))
                    }
                }
                withAnimation(insertionMotion) { drag.groupPreview = candidate }
            }
            .onEnded { value in
                guard drag.active else { return }
                defer { withAnimation(insertionMotion) { drag.finish() } }
                guard !state.board.locked, drag.boardFrame.contains(value.location) else { return }
                if let target = groupTarget(at: value.location, excluding: item.id) {
                    withAnimation(insertionMotion) {
                        state.board.reorderGroup(item.id, over: target.id, options: state.options)
                        drag.groupPreview = nil
                    }
                    state.resizeWindow?()
                    return
                }
                let origin = CGPoint(x: max(0, item.frame.minX + value.translation.width / drag.canvasScale),
                                     y: max(0, item.frame.minY + value.translation.height / drag.canvasScale))
                if state.board.moveGroup(item.id, to: origin, over: drag.canvasPoint(value.location), placements: state.groups) {
                    state.resizeWindow?()
                }
            }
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
        let origin = tileInWindow(tileID, groupID: groupID).map { CGPoint(x: $0.midX, y: $0.midY) }
        withAnimation(reduceMotion ? nil : .timingCurve(0.18, 0.74, 0.28, 1, duration: 0.27)) {
            openedFolder = FolderSelection(group: groupID, tile: tileID, origin: origin)
        }
    }

    private func dismissFolder() {
        withAnimation(reduceMotion ? nil : .timingCurve(0.44, 0.01, 0.75, 0.32, duration: 0.21)) {
            openedFolder = nil
        }
    }

    private var folderOverlay: some View {
        GeometryReader { area in
            ZStack {
                if let selection = openedFolder,
                   let folder = state.board.groups.first(where: { $0.id == selection.group })?.tiles
                    .first(where: { $0.id == selection.tile })?.folder {
                    let width = max(1, min(440, area.size.width - 32))
                    let height = max(1, min(302, area.size.height - 36))
                    let apps = Dictionary(uniqueKeysWithValues: state.apps.map { ($0.id, $0) })
                    let visibleApps = folder.apps.filter { state.library.hidden[$0] == nil }
                    let origin = selection.origin ?? CGPoint(x: area.size.width / 2, y: area.size.height / 2)
                    let anchor = UnitPoint(x: 0.5 + (origin.x - area.size.width / 2) / width,
                                           y: 0.5 + (origin.y - area.size.height / 2) / height)
                    Color.black.opacity(0.22).modifier(FolderDragVisibility(preview: drag, fadedOpacity: 0))
                        .onTapGesture { dismissFolder() }
                        .transition(.opacity)
                    VStack(spacing: 12) {
                        HStack {
                            Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                            TextField("文件夹名称", text: Binding(get: { folder.name }, set: {
                                if state.requireUnlocked() { state.board.renameFolder(selection.tile, in: selection.group, to: $0) }
                            }))
                            .textFieldStyle(.plain).font(.headline)
                            Button { dismissFolder() } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).accessibilityLabel("关闭文件夹")
                        }
                        Divider()
                        if visibleApps.isEmpty {
                            Spacer()
                            Text("把应用拖到文件夹磁贴，或在应用列表里右键加入。")
                                .font(.callout).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Spacer()
                        } else {
                            VerticalScroll {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                                    ForEach(visibleApps, id: \.self) { id in
                                        let app = apps[id]
                                        let local = FolderGroup.url(for: id)
                                        let web = WebTile.url(for: id)
                                        let name = state.tileCatalog.entries[id]?.name ?? app?.name ?? local?.lastPathComponent ?? web?.host ?? id
                                        Button {
                                            guard !drag.active else { return }
                                            if let app { state.launch(app) }
                                            else if let local { state.launchLocal(local) }
                                            else if let web { state.launchWebsite(web) }
                                        } label: {
                                            VStack(spacing: 4) {
                                                itemIcon(id, apps: apps, size: 49 * state.options.iconScale, limit: 49)
                                                    .frame(width: 49, height: 49).clipped()
                                                if local != nil || web != nil || state.options.appTileNamesVisible {
                                                    Text(name).font(.caption).lineLimit(1)
                                                }
                                            }
                                            .frame(maxWidth: .infinity).frame(height: 66)
                                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                                        }
                                        .buttonStyle(.plain)
                                        .help(name)
                                        .accessibilityLabel(name)
                                        .highPriorityGesture(tileDrag(id: id, from: selection.group, fromFolder: selection.tile,
                                                                      icon: itemImage(id, apps: apps)))
                                        .contextMenu {
                                            Button("移回分组") {
                                                guard state.requireUnlocked() else { return }
                                                state.board.takeOutOfFolder(id, folderID: selection.tile, in: selection.group)
                                                state.resizeWindow?()
                                            }
                                        }
                                    }
                                }.padding(.trailing, 10)
                            }
                            .frame(maxHeight: 214)
                        }
                    }
                    .padding(16)
                    .frame(width: width, height: height)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.15)).allowsHitTesting(false) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { drag.folderFrame = $0 }
                    .modifier(FolderDragVisibility(preview: drag, fadedOpacity: 0.12))
                    .transition(.scale(scale: 0.07, anchor: anchor).combined(with: .opacity))
                }
            }
        }
    }

    private func folderIcon(_ folder: TileFolder, apps: [String: AppItem], columns: Int, rows: Int) -> some View {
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
            } else {
                let gap: CGFloat = miniature ? 1.5 : 3
                let cell = max(2, min((area.size.width - CGFloat(gridColumns + 1) * gap) / CGFloat(gridColumns),
                                      (area.size.height - CGFloat(gridRows + 1) * gap) / CGFloat(gridRows)))
                let icon = max(2, cell * (miniature ? 0.98 : 0.96) * state.options.iconScale)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: gap), count: gridColumns), spacing: gap) {
                    ForEach(Array(slots.enumerated()), id: \.offset) { index, id in
                        if !miniature, index == capacity - 1, ids.count > capacity {
                            ZStack {
                                ForEach(Array(ids.dropFirst(index).prefix(3).enumerated()).reversed(), id: \.offset) { layer, extra in
                                    itemIcon(extra, apps: apps, size: icon * 0.84, limit: cell)
                                        .offset(x: CGFloat(layer - 1) * icon * 0.105, y: CGFloat(1 - layer) * icon * 0.105)
                                }
                            }
                            .frame(width: cell, height: cell).clipped()
                        } else {
                            itemIcon(id, apps: apps, size: icon, limit: cell).frame(width: cell, height: cell).clipped()
                        }
                    }
                }
                .padding(gap)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .allowsHitTesting(false)
    }

    private func tileInWindow(_ tileID: String, groupID: UUID) -> CGRect? {
        guard let group = state.groups.first(where: { $0.id == groupID }),
              let tile = group.tiles.first(where: { $0.id == tileID }) else { return nil }
        return drag.targetFrame(group.frame(for: tile))
    }

    private func tileDrag(id: String, from source: UUID?, fromFolder: String? = nil, size: TileSize = .medium,
                          icon: NSImage?, canMerge: Bool = true, sourceRect: CGRect? = nil, span: TileSpan? = nil) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
            .onChanged { value in
                guard checkDragUnlocked() else { return }
                drag.begin(at: value.startLocation, sourceFrame: sourceRect.map(drag.targetFrame), icon: icon)
                drag.follow(value.location)
                if fromFolder != nil, !drag.showsFolderBoard,
                   !drag.folderFrame.insetBy(dx: 12, dy: 12).contains(value.location) {
                    drag.showsFolderBoard = true
                }
                if fromFolder != nil, !drag.showsFolderBoard {
                    updateInsertionPreview(nil)
                    drag.highlight(nil)
                    return
                }
                if let (group, insertion) = proposedInsertion(at: value.location, excluding: id, canMerge: canMerge) {
                    let current = drag.insertionPreview
                    if current?.groupID != group.id || current?.insertion != insertion {
                        let placements = state.board.previewInsertion(id, from: source, fromFolder: fromFolder,
                            in: group.id, insertion: insertion, options: state.options)
                        updateInsertionPreview(placements.map {
                            TileDragPreview.InsertionPreview(groupID: group.id, insertion: insertion, tileID: id,
                                sourceGroup: fromFolder == nil ? source : nil, entryPoint: value.location,
                                placements: Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }))
                        })
                    }
                    drag.highlight(nil)
                } else {
                    updateInsertionPreview(nil)
                    let target = canMerge ? mergeTarget(at: value.location, excluding: id) : nil
                    drag.highlight(target.map { drag.targetFrame($0.0.frame(for: $0.1)) })
                }
            }
            .onEnded { value in
                guard drag.active, !state.board.locked else { drag.finish(); return }
                drag.follow(value.location)
                if fromFolder != nil, !drag.showsFolderBoard {
                    drag.finish()
                    return
                }
                guard drag.boardFrame.contains(value.location) else {
                    updateInsertionPreview(nil)
                    drag.finish(at: sourceRect.map(drag.targetFrame), animate: !reduceMotion)
                    return
                }

                if let preview = drag.insertionPreview,
                   let (group, insertion) = proposedInsertion(at: value.location, excluding: id, canMerge: canMerge),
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
                if seam == nil, canMerge, let (group, tile) = mergeTarget(at: value.location, excluding: id) {
                    let folderID = withAnimation(reduceMotion ? nil : .easeOut(duration: 0.19)) { () -> String? in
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

                let pointer = drag.canvasPoint(value.location)
                guard let group = seam?.0 ?? closestGroup(to: pointer) else { drag.finish(); return }
                let onHeading = group.frame.contains(pointer) && pointer.y < group.frame.minY + GroupPlacement.titleHeight
                let cell = seam == nil && group.group.manual && !onHeading
                    ? group.nearestSlot(to: drag.canvasPoint(drag.ghostCenter), size: size, span: span, excluding: id)
                    : nil
                let insertion = seam.map { TileInsertion.before($0.1) }
                    ?? (group.group.manual || onHeading ? .end : group.insertion(at: pointer, excluding: id))
                let placed = withAnimation(insertionMotion) {
                    state.board.placeTile(id, from: source, fromFolder: fromFolder, in: group.id, at: cell, insertion: insertion)
                }
                completeDrop(placed ? id : nil, in: group.id, fromFolder: fromFolder, folding: false,
                             fallback: sourceRect)
            }
    }

    private func completeDrop(_ tile: String?, in groupID: UUID, fromFolder: String?, folding: Bool, fallback: CGRect?) {
        guard let tile else {
            drag.finish(at: fallback.map(drag.targetFrame), animate: !reduceMotion)
            return
        }
        if fromFolder != nil { dismissFolder() }
        drag.finish(at: tileInWindow(tile, groupID: groupID), folding: folding, animate: !reduceMotion)
        state.resizeWindow?()
    }

    private var insertionMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.56)
    }

    private func updateInsertionPreview(_ preview: TileDragPreview.InsertionPreview?) {
        if preview == nil, drag.insertionPreview == nil { return }
        withAnimation(insertionMotion) { drag.insertionPreview = preview }
    }

    private func proposedInsertion(at point: CGPoint, excluding id: String, canMerge: Bool)
        -> (GroupPlacement, TileInsertion)? {
        guard drag.boardFrame.contains(point) else { return nil }
        let groups = state.groups
        if let preview = drag.insertionPreview,
           hypot(preview.entryPoint.x - point.x, preview.entryPoint.y - point.y) <= max(2, 6 * drag.canvasScale),
           let group = groups.first(where: { $0.id == preview.groupID }) {
            return (group, preview.insertion)
        }
        if let (group, seam) = insertionTarget(at: point, excluding: id) {
            return (group, .before(seam))
        }
        let canvas = drag.canvasPoint(point)
        guard let group = groups.first(where: { !$0.group.manual && $0.frame.contains(canvas) }),
              canvas.y >= group.frame.minY + GroupPlacement.titleHeight,
              !canMerge || mergeTarget(at: point, excluding: id) == nil else { return nil }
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

    private func mergeTarget(at point: CGPoint, excluding id: String) -> (GroupPlacement, BoardPlacement<BoardTile>)? {
        guard drag.boardFrame.contains(point) else { return nil }
        let canvasPoint = drag.canvasPoint(point)
        guard let group = state.groups.first(where: { $0.frame.contains(canvasPoint) }),
              let tile = group.tileForMerge(at: canvasPoint), tile.id != id,
              state.library.hidden[tile.id] == nil else { return nil }
        return (group, tile)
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

private struct FolderDragVisibility: ViewModifier {
    let preview: TileDragPreview
    let fadedOpacity: Double

    func body(content: Content) -> some View {
        content.opacity(preview.showsFolderBoard ? fadedOpacity : 1)
    }
}


private enum SidebarSection: Hashable {
    case suggested, recent, all, letter(String), hidden, search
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
