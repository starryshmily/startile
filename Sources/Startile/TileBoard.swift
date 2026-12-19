import Foundation
import Observation

struct TileCell: Codable, Hashable {
    var x = 0
    var y = 0
}

enum TileInsertion: Equatable {
    case before(String)
    case after(String)
    case verticalBefore(String)
    case inColumn
    case lateral(String, yieldingAt: TileCell)
    case end
}

struct TileSelection: Hashable {
    let groupID: UUID?
    let id: String
    var folderID: String? = nil
}

enum TileSize: String, Codable {
    case small, medium, large, wide
    var width: Int { self == .small ? 1 : self == .wide ? 4 : 2 }
    var height: Int { self == .small ? 1 : 2 }
}

struct TileFolder: Codable, Equatable {
    var name = "新文件夹"
    var apps: [String] = []
}

struct TileSpan: Codable, Hashable {
    var columns: Int
    var rows: Int
}

struct BoardTile: Codable, Identifiable, Equatable {
    static let maximumTileSpan = 4
    var id: String
    var size: TileSize = .medium
    var position: TileCell?
    var folder: TileFolder?
    var folderSpan: TileSpan?
    var automaticGridPosition: TileCell?
    var freeGridPosition: TileCell?
    var tileSpan: TileSpan?

    private enum CodingKeys: String, CodingKey {
        case id, size, position, folder, folderSpan, freeGridPosition, tileSpan
        case automaticGridPosition = "folderGridPosition"
    }

    var customSpan: TileSpan? { folder == nil ? tileSpan : folderSpan }
    var columns: Int { customSpan?.columns ?? size.width }
    var rows: Int { customSpan?.rows ?? size.height }

    func gridSpan(columns availableColumns: Int) -> TileSpan {
        TileSpan(columns: min(columns, availableColumns),
                 rows: min(rows, folder == nil ? Self.maximumTileSpan : availableColumns))
    }
}

struct TileGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var hidesLabel: Bool?
    var width = 6
    var manual = false
    var position: TileCell?
    var origin: TileCell?
    var compactAnchor: TileCell?
    var tiles: [BoardTile] = []
    var displayName: String { hidesLabel == true ? "无标签群组" : name }
}

struct BoardPlacement<Item: Identifiable>: Identifiable {
    var item: Item
    var cell: TileCell
    var width: Int
    var height: Int
    var id: Item.ID { item.id }

    func intersects(_ cell: TileCell, width w: Int, height h: Int) -> Bool {
        self.cell.x < cell.x + w && cell.x < self.cell.x + width
            && self.cell.y < cell.y + h && cell.y < self.cell.y + height
    }
}

@MainActor @Observable
final class TileBoard {
    struct PageReference: Identifiable, Equatable {
        let id: UUID
        let index: Int
    }

    private struct Page: Codable, Identifiable, Equatable {
        var id = UUID()
        var manual = false
        var locked = false
        var disablesAppAutoAlignment: Bool?
        var autoAlignApps: Bool { !(disablesAppAutoAlignment ?? false) }
        var groups: [TileGroup] = []

        func hasSameLayout(as other: Page) -> Bool {
            id == other.id && manual == other.manual && autoAlignApps == other.autoAlignApps && groups == other.groups
        }
    }

    private struct Layout: Codable {
        var initialized = false
        var index = 0
        var pages: [Page] = [Page()]

        var manual: Bool {
            get { pages[index].manual }
            set { pages[index].manual = newValue }
        }
        var groups: [TileGroup] {
            get { pages[index].groups }
            set { pages[index].groups = newValue }
        }

        private enum CodingKeys: String, CodingKey { case initialized, index, pages, groups, manual }

        init(initialized: Bool = false, groups: [TileGroup] = []) {
            self.initialized = initialized
            pages = [Page(groups: groups)]
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            initialized = try values.decodeIfPresent(Bool.self, forKey: .initialized) ?? false
            if let stored = try values.decodeIfPresent([Page].self, forKey: .pages), !stored.isEmpty {
                pages = stored
                index = min(stored.count - 1, max(0, try values.decodeIfPresent(Int.self, forKey: .index) ?? 0))
            } else {
                pages = [Page(manual: try values.decodeIfPresent(Bool.self, forKey: .manual) ?? false,
                              groups: try values.decodeIfPresent([TileGroup].self, forKey: .groups) ?? [])]
            }
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(initialized, forKey: .initialized)
            try values.encode(index, forKey: .index)
            try values.encode(pages, forKey: .pages)
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    private var storedLayout: Layout {
        didSet {
            if tracksUndo,
               oldValue.pages.count != layout.pages.count || !zip(oldValue.pages, layout.pages).allSatisfy({ $0.hasSameLayout(as: $1) }) {
                undoHistory.append(oldValue)
                if undoHistory.count > 32 { undoHistory.removeFirst() }
            }
            placementCache.removeAll()
            defaults.set(try? JSONEncoder().encode(layout), forKey: Self.key)
        }
    }
    private var layout: Layout {
        get { storedLayout }
        set {
            var next = newValue
            Self.removeEmptyGroupTops(in: &next, comparedTo: storedLayout)
            storedLayout = next
        }
    }
    private static let key = "startile.tileBoard"
    @ObservationIgnored private var undoHistory: [Layout] = []
    @ObservationIgnored private var tracksUndo = true
    var allowsDuplicateApps = false
    var allowsDuplicateGroupNames = false {
        didSet {
            guard !allowsDuplicateGroupNames else { return }
            var next = layout
            guard Self.disambiguateGroupNames(in: &next) else { return }
            layout = next
        }
    }
    @ObservationIgnored private var placementCache: [UUID: (options: BoardOptions, placements: [GroupPlacement])] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var stored = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Layout.self, from: $0) } ?? Layout()
        Self.migrateGroupArrangement(in: &stored)
        Self.removeEmptyGroupTops(in: &stored)
        storedLayout = stored
    }

    var manual: Bool { layout.manual }
    var groups: [TileGroup] { layout.groups }

    var pageIndex: Int { layout.index }
    var pageCount: Int { layout.pages.count }
    var pageID: UUID { layout.pages[pageIndex].id }
    var pageReferences: [PageReference] {
        layout.pages.enumerated().map { PageReference(id: $0.element.id, index: $0.offset) }
    }

    func index(forPageID id: UUID) -> Int? { layout.pages.firstIndex { $0.id == id } }
    var locked: Bool { layout.pages[pageIndex].locked }
    var canAddPage: Bool { pageCount < 20 }
    var autoAlignApps: Bool { layout.pages[pageIndex].autoAlignApps }

    func hasPinnedApp(_ id: String, on page: Int) -> Bool {
        layout.pages.indices.contains(page) && Self.containsApp(id, in: layout.pages[page].groups)
    }

    func canMoveTile(_ tile: BoardTile, to page: Int) -> Bool {
        page != pageIndex && layout.pages.indices.contains(page) && !isPageLocked(page)
            && (allowsDuplicateApps || !(tile.folder?.apps ?? [tile.id]).contains(where: { id in
                FolderGroup.url(for: id) == nil && WebTile.url(for: id) == nil && hasPinnedApp(id, on: page)
            }))
    }

    private static func containsApp(_ id: String, in groups: [TileGroup]) -> Bool {
        groups.contains { group in group.tiles.contains { $0.id == id || $0.folder?.apps.contains(id) == true } }
    }

    @discardableResult
    func pinApp(_ id: String, on page: Int, in group: UUID? = nil) -> Bool {
        guard layout.pages.indices.contains(page), !isPageLocked(page),
              allowsDuplicateApps || !hasPinnedApp(id, on: page) else { return false }
        var next = layout
        if let group {
            guard let index = next.pages[page].groups.firstIndex(where: { $0.id == group }),
                  next.pages[page].groups[index].tiles.count < 250,
                  !next.pages[page].groups[index].tiles.contains(where: { $0.id == id }) else { return false }
            next.pages[page].groups[index].tiles.append(BoardTile(id: id))
        } else {
            guard next.pages[page].groups.count < 100 else { return false }
            let name = availableGroupName("新分组", among: next.pages[page].groups)
            next.pages[page].groups.append(TileGroup(name: name, tiles: [BoardTile(id: id)]))
        }
        next.initialized = true
        layout = next
        return true
    }

    func unpinApp(_ id: String, on page: Int) {
        guard hasPinnedApp(id, on: page), !isPageLocked(page) else { return }
        var next = layout
        for index in next.pages[page].groups.indices {
            var group = next.pages[page].groups[index]
            group.tiles.removeAll { $0.id == id }
            let folders = group.tiles.filter { $0.folder?.apps.contains(id) == true }.map(\.id)
            for folder in folders { Self.removeSource(id, from: &group, folderID: folder) }
            next.pages[page].groups[index] = group
        }
        layout = next
    }
    var canUndoLayout: Bool { !locked && !undoHistory.isEmpty }

    @discardableResult
    func undoLayout() -> Bool {
        guard !locked, var previous = undoHistory.last else { return false }
        let previousByID = Dictionary(uniqueKeysWithValues: previous.pages.map { ($0.id, $0) })
        guard !layout.pages.contains(where: { page in
            page.locked && previousByID[page.id].map { !$0.hasSameLayout(as: page) } != false
        }) else { return false }
        let currentLocks = Dictionary(uniqueKeysWithValues: layout.pages.map { ($0.id, $0.locked) })
        for index in previous.pages.indices {
            if let locked = currentLocks[previous.pages[index].id] { previous.pages[index].locked = locked }
        }
        undoHistory.removeLast()
        previous.initialized = previous.initialized || layout.initialized
        if !allowsDuplicateGroupNames { Self.disambiguateGroupNames(in: &previous) }
        tracksUndo = false
        layout = previous
        tracksUndo = true
        return true
    }

    func setAutoAlignApps(_ enabled: Bool) {
        guard !locked, autoAlignApps != enabled else { return }
        var next = layout
        for index in next.groups.indices {
            if enabled {
                var group = next.groups[index]
                group.tiles = Self.tiles(in: group, autoAlignApps: false).sorted {
                    ($0.cell.y, $0.cell.x) < ($1.cell.y, $1.cell.x)
                }.map { placement in
                    var tile = placement.item
                    tile.position = nil
                    tile.freeGridPosition = nil
                    tile.automaticGridPosition = nil
                    return tile
                }
                group.manual = false
                next.groups[index] = group
            } else {
                Self.saveFreePositions(in: &next.groups[index], autoAlignApps: true)
            }
        }
        next.pages[pageIndex].disablesAppAutoAlignment = enabled ? nil : true
        layout = next
    }

    private static func migrateGroupArrangement(in layout: inout Layout) {
        for index in layout.pages.indices where layout.pages[index].groups.contains(where: \.manual) {
            let page = layout.pages[index]
            guard page.autoAlignApps else { continue }
            for groupIndex in page.groups.indices {
                saveFreePositions(in: &layout.pages[index].groups[groupIndex], autoAlignApps: true)
            }
            // Legacy manual groups retain their explicit coordinates and reserved row.
            layout.pages[index].disablesAppAutoAlignment = true
        }
    }

    private static func saveFreePositions(in group: inout TileGroup, autoAlignApps: Bool) {
        guard !group.manual, (2...14).contains(group.width) else { return }
        let placements = tiles(in: group, autoAlignApps: autoAlignApps)
        let positions = Dictionary(placements.map { ($0.id, $0.cell) }, uniquingKeysWith: { first, _ in first })
        for index in group.tiles.indices {
            let id = group.tiles[index].id
            group.tiles[index].freeGridPosition = positions[id]
        }
    }

    func toggleLock() { layout.pages[pageIndex].locked.toggle() }

    func unlockCurrentPage(_ id: UUID) {
        guard pageID == id, locked else { return }
        layout.pages[pageIndex].locked = false
    }

    func referenceWidth(options: BoardOptions) -> CGFloat {
        if pageIndex == 0 { return placements(options: options).map(\.frame.maxX).max() ?? 0 }
        let first = layout.pages[0]
        return Self.makePlacements(groups: first.groups, manual: first.manual, autoAlignApps: first.autoAlignApps, options: options)
            .map(\.frame.maxX).max() ?? 0
    }

    func selectPage(_ index: Int) {
        guard layout.pages.indices.contains(index), index != pageIndex else { return }
        layout.index = index
    }

    func addPage(select: Bool = true) {
        guard canAddPage else { return }
        var next = layout
        next.initialized = true
        next.pages.insert(Page(), at: pageIndex + 1)
        if select { next.index += 1 }
        layout = next
    }

    func deletePage() {
        guard !locked, pageCount > 1 else { return }
        var next = layout
        next.pages.remove(at: pageIndex)
        next.index = min(pageIndex, next.pages.count - 1)
        layout = next
    }

    func seed(from apps: [AppItem], category: (AppItem) -> AppCategoryName.Group) {
        guard !layout.initialized, !apps.isEmpty else { return }
        let candidates = Dictionary(grouping: apps, by: category)
        let order: [AppCategoryName.Group] = [.productivity, .creativity, .utilities, .developer, .photoVideo, .social, .reading, .entertainment, .other]
        let groups = order.compactMap { kind -> TileGroup? in
            guard let items = candidates[kind], !items.isEmpty else { return nil }
            let tiles = items.prefix(6).enumerated().map {
                BoardTile(id: $0.element.id, size: $0.offset < 3 ? .medium : .small)
            }
            return TileGroup(name: kind.title, tiles: tiles)
        }
        tracksUndo = false
        layout = Layout(initialized: true, groups: groups)
        tracksUndo = true
    }

    func addGroup(name: String = "新分组", tiles: [BoardTile] = []) {
        guard !locked, groups.count < 100 else { return }
        var next = layout
        next.initialized = true
        next.groups.append(TileGroup(name: availableGroupName(name, among: next.groups), tiles: Array(tiles.prefix(250))))
        layout = next
    }

    func removeGroup(_ id: UUID) {
        guard !locked else { return }
        layout.groups.removeAll { $0.id == id }
    }

    func removeGroupLabel(_ id: UUID) {
        updateGroup(id) { $0.hidesLabel = true }
    }

    func promoteFolder(_ folderID: String, in groupID: UUID) {
        guard !locked, groups.count < 100,
              let index = groups.firstIndex(where: { $0.id == groupID }),
              let tile = groups[index].tiles.first(where: { $0.id == folderID }), let folder = tile.folder else { return }
        var next = layout
        next.groups[index].tiles.removeAll { $0.id == folderID }
        let name = availableGroupName(folder.name, among: next.groups)
        next.groups.insert(TileGroup(name: name, tiles: folder.apps.map { BoardTile(id: $0) }), at: index + 1)
        layout = next
    }

    func isPageLocked(_ index: Int) -> Bool {
        layout.pages.indices.contains(index) && layout.pages[index].locked
    }

    @discardableResult
    func moveTile(_ id: String, from groupID: UUID, toPage index: Int) -> Bool {
        guard !locked, let source = groups.firstIndex(where: { $0.id == groupID }),
              let original = groups[source].tiles.first(where: { $0.id == id }),
              canMoveTile(original, to: index) else { return false }
        let name = groups[source].name
        var next = layout
        var moved = original
        moved.position = nil
        moved.freeGridPosition = nil
        moved.automaticGridPosition = nil
        if next.pages[index].groups.isEmpty {
            next.pages[index].groups = [TileGroup(name: name, hidesLabel: groups[source].hidesLabel, width: groups[source].width)]
        }
        let destination = next.pages[index].groups.firstIndex {
            $0.displayName == groups[source].displayName
        } ?? 0
        guard next.pages[index].groups[destination].tiles.count < 250
                || next.pages[index].groups[destination].tiles.contains(where: { $0.id == id }) else { return false }
        let width = next.pages[index].groups[destination].width
        if let span = moved.folderSpan {
            moved.folderSpan = TileSpan(columns: min(span.columns, width), rows: min(span.rows, width))
        }
        next.groups[source].tiles.removeAll { $0.id == id }
        next.pages[index].groups[destination].tiles.removeAll { $0.id == id }
        next.pages[index].groups[destination].tiles.append(moved)
        layout = next
        return true
    }

    func resizeFolder(_ id: String, in groupID: UUID, span: TileSpan, anchor: TileCell? = nil) {
        resizeTile(id, in: groupID, span: span, anchor: anchor)
    }

    func resizeTile(_ id: String, in groupID: UUID, span: TileSpan, anchor: TileCell? = nil) {
        guard let groups = resizedGroups(id, in: groupID, span: span, anchor: anchor) else { return }
        layout.groups = groups
    }

    func previewResize(_ id: String, in groupID: UUID, span: TileSpan, anchor: TileCell,
                       options: BoardOptions) -> [GroupPlacement]? {
        resizedGroups(id, in: groupID, span: span, anchor: anchor).map {
            Self.makePlacements(groups: $0, manual: manual, autoAlignApps: autoAlignApps, options: options)
        }
    }

    private func resizedGroups(_ id: String, in groupID: UUID, span: TileSpan, anchor: TileCell?) -> [TileGroup]? {
        guard !locked, let groupIndex = groups.firstIndex(where: { $0.id == groupID }) else { return nil }
        var updated = groups
        var group = updated[groupIndex]
        guard let index = group.tiles.firstIndex(where: { $0.id == id }) else { return nil }
        if !autoAlignApps { Self.saveFreePositions(in: &group, autoAlignApps: false) }
        var tile = group.tiles[index]
        let limit = tile.folder == nil ? BoardTile.maximumTileSpan : group.width
        let columns = min(group.width, limit, max(1, span.columns))
        let rows = min(limit, max(1, span.rows))
        let clampedSpan = TileSpan(columns: columns, rows: rows)
        if tile.folder == nil { tile.tileSpan = clampedSpan }
        else { tile.folderSpan = clampedSpan }
        if group.manual || !autoAlignApps,
           let position = Self.tiles(in: group, autoAlignApps: autoAlignApps).first(where: { $0.id == id })?.cell {
            let desired = anchor ?? position
            let cell = TileCell(x: min(max(0, desired.x), group.width - columns), y: min(1_000, max(0, desired.y)))
            if group.manual { tile.position = cell }
            else { tile.freeGridPosition = cell }
            group.tiles.remove(at: index)
            group.tiles.insert(tile, at: 0)
        } else {
            group.tiles[index] = tile
        }
        updated[groupIndex] = group
        return updated
    }

    func previewResizeOverlap(_ id: String, in group: GroupPlacement, footprint: TileResizeFootprint,
                              options: BoardOptions) -> [GroupPlacement] {
        guard let tile = group.tiles.first(where: { $0.id == id }) else { return placements(options: options) }
        let reserved = BoardPlacement(item: tile.item, cell: footprint.cell,
                                      width: footprint.span.columns, height: footprint.span.rows)
        let previous = Dictionary(uniqueKeysWithValues: group.tiles.map { ($0.id, $0.cell) })
        let tiles = Self.pack(group.group.tiles.filter { $0.id != id }, columns: group.group.width,
                              keepOrder: !group.usesFreePlacement, desired: { previous[$0.id] },
                              size: {
            let span = $0.gridSpan(columns: group.group.width)
            return (span.columns, span.rows)
        }, reserved: [reserved])
        return Self.makePlacements(groups: groups, manual: manual, autoAlignApps: autoAlignApps, options: options,
                                   overriddenTiles: [group.id: tiles])
    }

    func previewGroupOrder(_ source: UUID, over target: UUID, options: BoardOptions) -> [GroupPlacement]? {
        reorderedGroups(source, over: target, options: options).map {
            Self.makePlacements(groups: $0, manual: manual, autoAlignApps: autoAlignApps, options: options)
        }
    }

    @discardableResult
    func reorderGroup(_ source: UUID, over target: UUID, options: BoardOptions) -> Bool {
        guard let reordered = reorderedGroups(source, over: target, options: options) else { return false }
        layout.groups = reordered
        return true
    }

    private func reorderedGroups(_ source: UUID, over target: UUID, options: BoardOptions) -> [TileGroup]? {
        guard !locked, source != target,
              let from = groups.firstIndex(where: { $0.id == source }),
              let to = groups.firstIndex(where: { $0.id == target }) else { return nil }
        var next = groups
        if manual || groups.contains(where: { $0.compactAnchor != nil }) {
            let current = placements(options: options)
            guard let a = current.first(where: { $0.id == source }), let b = current.first(where: { $0.id == target })
            else { return nil }
            let destination = TileCell(x: Int(b.frame.minX), y: Int(b.frame.minY))
            let source = TileCell(x: Int(a.frame.minX), y: Int(a.frame.minY))
            if manual {
                next[from].origin = destination
                next[to].origin = source
            } else {
                next[from].compactAnchor = destination
                next[to].compactAnchor = source
            }
        }
        let item = next.remove(at: from)
        next.insert(item, at: to)
        return next
    }

    func setManual(_ enabled: Bool, placements: [GroupPlacement]) {
        guard !locked else { return }
        var next = layout
        Self.setGroupArrangement(enabled, in: &next, placements: placements)
        layout = next
    }

    private static func setGroupArrangement(_ enabled: Bool, in layout: inout Layout, placements: [GroupPlacement]) {
        layout.manual = enabled
        let origins = Dictionary(uniqueKeysWithValues: placements.map {
            ($0.id, TileCell(x: Int($0.frame.minX), y: Int($0.frame.minY)))
        })
        for index in layout.groups.indices {
            let origin = origins[layout.groups[index].id]
            layout.groups[index].origin = enabled ? origin : nil
            layout.groups[index].compactAnchor = enabled ? nil : origin
            layout.groups[index].position = nil
        }
    }

    func updateGroup(_ id: UUID, _ change: (inout TileGroup) -> Void) {
        guard !locked, let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&layout.groups[index])
    }

    func renameGroup(_ id: UUID, to name: String) throws {
        let name = Self.normalizedGroupName(name)
        guard !locked, !name.isEmpty, let group = groups.first(where: { $0.id == id }), group.name != name else { return }
        if groupNameConflicts(name, excluding: id) { throw GroupNameError.duplicate(name) }
        updateGroup(id) { $0.name = name }
    }

    func groupNameConflicts(_ draft: String, excluding id: UUID) -> Bool {
        let name = Self.normalizedGroupName(draft)
        guard !allowsDuplicateGroupNames, !name.isEmpty else { return false }
        let key = Self.groupNameKey(name)
        return groups.contains { $0.id != id && $0.hidesLabel != true && Self.groupNameKey($0.name) == key }
    }

    private static func normalizedGroupName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
    }

    private enum GroupNameError: LocalizedError {
        case duplicate(String)

        var errorDescription: String? {
            switch self {
            case let .duplicate(name): "当前页面已存在「\(name)」分组，请使用其他名称。"
            }
        }
    }

    private static func groupNameKey(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "新分组" : trimmed.lowercased()
    }

    private func availableGroupName(_ name: String, among groups: [TileGroup]) -> String {
        let base = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        let title = base.isEmpty ? "新分组" : base
        guard !allowsDuplicateGroupNames else { return title }
        return Self.uniqueGroupName(title, excluding: Set(groups.filter { $0.hidesLabel != true }.map { Self.groupNameKey($0.name) }))
    }

    private static func uniqueGroupName(_ name: String, excluding used: Set<String>) -> String {
        guard used.contains(groupNameKey(name)) else { return name }
        var number = 2
        while true {
            let suffix = " \(number)"
            let candidate = String(name.prefix(200 - suffix.count)) + suffix
            if !used.contains(groupNameKey(candidate)) { return candidate }
            number += 1
        }
    }

    @discardableResult
    private static func disambiguateGroupNames(in layout: inout Layout) -> Bool {
        var changed = false
        for pageIndex in layout.pages.indices {
            var seen = Set<String>()
            let groups = layout.pages[pageIndex].groups
            var reserved = Set(groups.filter { $0.hidesLabel != true }.map { groupNameKey($0.name) })
            for (index, group) in groups.enumerated() where group.hidesLabel != true {
                guard !seen.insert(groupNameKey(group.name)).inserted else { continue }
                let base = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = uniqueGroupName(base.isEmpty ? "新分组" : base, excluding: reserved)
                reserved.insert(groupNameKey(name))
                layout.pages[pageIndex].groups[index].name = name
                changed = true
            }
        }
        return changed
    }

    @discardableResult
    func moveGroup(_ id: UUID, to location: CGPoint, over pointer: CGPoint? = nil, placements: [GroupPlacement], minimumGap: Int = 0) -> Bool {
        guard !locked, let source = placements.first(where: { $0.id == id }),
              let index = groups.firstIndex(where: { $0.id == id }) else { return false }

        if !manual, let target = placements.first(where: { $0.id != id && $0.frame.contains(pointer ?? location) }),
           let destination = groups.firstIndex(where: { $0.id == target.id }) {
            var next = layout
            let moved = next.groups.remove(at: index)
            next.groups.insert(moved, at: destination)
            layout = next
            return true
        }

        let origin = TileCell(x: Int(source.frame.minX.rounded()),
                              y: min(48_000, max(0, Int(location.y.rounded()))))
        let frame = CGRect(x: CGFloat(origin.x), y: CGFloat(origin.y), width: source.frame.width, height: source.frame.height)
        let clearance = frame.insetBy(dx: 0, dy: -CGFloat(minimumGap))
        guard !placements.contains(where: { $0.id != id && $0.frame.overlaps(clearance) }) else { return false }
        var next = layout
        if !manual { Self.setGroupArrangement(true, in: &next, placements: placements) }
        next.groups[index].origin = origin
        next.groups[index].position = nil
        layout = next
        return true
    }

    @discardableResult
    func placeTile(_ id: String, from source: UUID? = nil, fromFolder: String? = nil,
                   in destination: UUID, at cell: TileCell? = nil, insertion: TileInsertion = .end) -> Bool {
        guard let next = layoutPlacingTile(id, from: source, fromFolder: fromFolder,
                                          in: destination, at: cell, insertion: insertion, autoAlignApps: autoAlignApps) else { return false }
        layout = next
        return true
    }

    func previewInsertion(_ id: String, from source: UUID?, fromFolder: String?, in destination: UUID,
                          at cell: TileCell? = nil, insertion: TileInsertion, options: BoardOptions) -> [GroupPlacement]? {
        guard let next = layoutPlacingTile(id, from: source, fromFolder: fromFolder,
                                          in: destination, at: cell, insertion: insertion, autoAlignApps: autoAlignApps) else { return nil }
        return Self.makePlacements(groups: next.groups, manual: next.manual, autoAlignApps: autoAlignApps, options: options)
    }

    func previewBatch(_ selection: [TileSelection], in destination: UUID, at cell: TileCell?,
                      insertion: TileInsertion, options: BoardOptions) -> [GroupPlacement]? {
        guard let next = layoutPlacingBatch(selection, in: destination, at: cell, insertion: insertion) else { return nil }
        return Self.makePlacements(groups: next.groups, manual: next.manual, autoAlignApps: autoAlignApps, options: options)
    }

    @discardableResult
    func placeBatch(_ selection: [TileSelection], in destination: UUID, at cell: TileCell?,
                    insertion: TileInsertion) -> Bool {
        guard let next = layoutPlacingBatch(selection, in: destination, at: cell, insertion: insertion) else { return false }
        layout = next
        return true
    }

    func tile(for selection: TileSelection) -> BoardTile? {
        guard let groupID = selection.groupID else { return BoardTile(id: selection.id) }
        guard let group = groups.first(where: { $0.id == groupID }) else { return nil }
        if let folderID = selection.folderID {
            let folder = group.tiles.first { $0.id == folderID }?.folder
            return folder?.apps.contains(selection.id) == true ? BoardTile(id: selection.id) : nil
        }
        return group.tiles.first { $0.id == selection.id }
    }

    private func lifting(_ selection: [TileSelection]) -> (Layout, [BoardTile])? {
        guard !locked, !selection.isEmpty, Set(selection.map(\.id)).count == selection.count else { return nil }
        let lifted = selection.compactMap { tile(for: $0) }
        guard lifted.count == selection.count else { return nil }
        var next = layout
        let byGroup = Dictionary(grouping: selection.compactMap { item in item.groupID.map { ($0, item) } }, by: { $0.0 })
        for index in next.groups.indices {
            guard let selections = byGroup[next.groups[index].id]?.map(\.1) else { continue }
            if !autoAlignApps { Self.saveFreePositions(in: &next.groups[index], autoAlignApps: false) }
            let tiles = Set(selections.filter { $0.folderID == nil }.map(\.id))
            let folderItems = Dictionary(grouping: selections.compactMap { item in item.folderID.map { ($0, item.id) } }, by: { $0.0 })
            let originalTiles = next.groups[index].tiles
            var pinned = Set(originalTiles.map(\.id)).subtracting(tiles)
            next.groups[index].tiles = originalTiles.compactMap { tile in
                guard !tiles.contains(tile.id) else { return nil }
                guard var folder = tile.folder, let members = folderItems[tile.id] else { return tile }
                let removed = Set(members.map(\.1))
                folder.apps.removeAll { removed.contains($0) }
                if folder.apps.count > 1 {
                    var kept = tile
                    kept.folder = folder
                    return kept
                }
                guard let last = folder.apps.first, pinned.insert(last).inserted else { return nil }
                return BoardTile(id: last, size: tile.size, position: tile.position,
                                 freeGridPosition: tile.freeGridPosition ?? tile.automaticGridPosition, tileSpan: tile.tileSpan)
            }
        }
        return (next, lifted)
    }

    private func layoutPlacingBatch(_ selection: [TileSelection], in destination: UUID, at cell: TileCell?,
                                    insertion: TileInsertion) -> Layout? {
        guard let index = groups.firstIndex(where: { $0.id == destination }),
              var (next, lifted) = lifting(selection), permitsLibraryPins(selection) else { return nil }
        let original = groups[index]
        var group = next.groups[index]
        if !autoAlignApps { Self.saveFreePositions(in: &group, autoAlignApps: false) }
        let ids = Set(lifted.map(\.id))
        group.tiles.removeAll { ids.contains($0.id) }
        guard group.tiles.count + lifted.count <= 250 else { return nil }
        for index in lifted.indices {
            lifted[index].position = nil
            lifted[index].freeGridPosition = nil
            lifted[index].automaticGridPosition = nil
            if let span = lifted[index].folderSpan {
                lifted[index].folderSpan = TileSpan(columns: min(span.columns, group.width), rows: min(span.rows, group.width))
            }
        }
        let anchor: String?
        if case .before(let id) = insertion {
            let available = Set(group.tiles.map(\.id))
            let ordered = Self.tiles(in: original, autoAlignApps: autoAlignApps).sorted {
                ($0.cell.y, $0.cell.x) < ($1.cell.y, $1.cell.x)
            }.map(\.id)
            anchor = ordered.firstIndex(of: id).flatMap { ordered[$0...].first(where: available.contains) }
        } else { anchor = nil }
        if let anchor, group.manual || !autoAlignApps {
            guard let arranged = Self.inserting(lifted, before: anchor, in: group, autoAlignApps: autoAlignApps) else { return nil }
            group.tiles = arranged
        } else if let cell {
            var occupied = Self.tiles(in: group, autoAlignApps: autoAlignApps)
            var nextSlot = max(0, cell.y) * group.width + min(group.width - 1, max(0, cell.x))
            for var tile in lifted {
                let span = tile.gridSpan(columns: group.width)
                guard let placement = Self.firstSlot(for: tile, width: span.columns, height: span.rows, startingAt: nextSlot,
                                                     columns: group.width, occupied: occupied) else { return nil }
                if group.manual { tile.position = placement.cell }
                else if !autoAlignApps { tile.freeGridPosition = placement.cell }
                else { tile.automaticGridPosition = placement.cell }
                occupied.append(placement)
                group.tiles.append(tile)
                nextSlot = placement.cell.y * group.width + placement.cell.x + 1
            }
        } else {
            let index = anchor.flatMap { id in group.tiles.firstIndex { $0.id == id } } ?? group.tiles.endIndex
            group.tiles.insert(contentsOf: lifted, at: index)
        }
        next.groups[index] = group
        return next
    }

    private static func firstSlot(for tile: BoardTile, width: Int, height: Int, startingAt initialSlot: Int,
                                  columns: Int, occupied: [BoardPlacement<BoardTile>]) -> BoardPlacement<BoardTile>? {
        guard initialSlot < columns * 1_001 else { return nil }
        for slot in initialSlot..<(columns * 1_001) {
            let cell = TileCell(x: slot % columns, y: slot / columns)
            if cell.x + width <= columns, !occupied.contains(where: { $0.intersects(cell, width: width, height: height) }) {
                return BoardPlacement(item: tile, cell: cell, width: width, height: height)
            }
        }
        return nil
    }

    @discardableResult
    func placeBatchInFolder(_ selection: [TileSelection], in destination: TileSelection,
                            insertion: TileInsertion = .end, creating: Bool = false) -> String? {
        guard !selection.isEmpty, permitsLibraryPins(selection), let index = groups.firstIndex(where: { $0.id == destination.groupID }),
              !selection.contains(destination) else { return nil }
        let internalItems = selection.filter { $0.groupID == destination.groupID && $0.folderID == destination.id }
        let otherItems = selection.filter { !internalItems.contains($0) }
        let lifted = otherItems.isEmpty ? (layout, []) : lifting(otherItems)
        guard !locked, Set(selection.map(\.id)).count == selection.count,
              let (base, tiles) = lifted, tiles.allSatisfy({ $0.folder == nil }),
              internalItems.allSatisfy({ tile(for: $0) != nil }),
              let target = base.groups[index].tiles.firstIndex(where: { $0.id == destination.id }) else { return nil }
        var next = base
        var tile = next.groups[index].tiles[target]
        if creating, tile.folder == nil {
            tile.folderSpan = tile.tileSpan
            tile.folder = TileFolder(apps: [tile.id])
            tile.id = "startile.folder." + UUID().uuidString
        }
        guard var folder = tile.folder else { return nil }
        let moving = Set(selection.map(\.id))
        let remaining = folder.apps.filter { !moving.contains($0) }
        let insertionIndex: Int
        if case let .before(anchor) = insertion, let oldIndex = folder.apps.firstIndex(of: anchor) {
            insertionIndex = folder.apps[..<oldIndex].filter { !moving.contains($0) }.count
        } else {
            insertionIndex = remaining.count
        }
        guard remaining.count + selection.count <= 250 else { return nil }
        folder.apps = remaining
        folder.apps.insert(contentsOf: selection.map(\.id), at: insertionIndex)
        tile.folder = folder
        next.groups[index].tiles[target] = tile
        layout = next
        return tile.id
    }

    private func layoutPlacingTile(_ id: String, from source: UUID?, fromFolder: String?,
                                   in destination: UUID, at cell: TileCell?, insertion: TileInsertion,
                                   autoAlignApps: Bool) -> Layout? {
        guard !locked, source != nil || permitsLibraryPin(id),
              let destinationIndex = groups.firstIndex(where: { $0.id == destination }) else { return nil }
        let sourceIndex = groups.firstIndex { $0.id == source }
        let moved = fromFolder == nil ? sourceIndex.flatMap { groups[$0].tiles.first { $0.id == id } } : nil
        guard validSource(id, groupIndex: sourceIndex, requestedGroup: source, folderID: fromFolder) else { return nil }
        var next = layout
        if !autoAlignApps {
            for index in Set([destinationIndex, sourceIndex ?? destinationIndex]) {
                Self.saveFreePositions(in: &next.groups[index], autoAlignApps: false)
            }
        }
        var group = next.groups[destinationIndex]
        let existing = group.tiles.first { $0.id == id }
        var tile = moved ?? existing ?? BoardTile(id: id)
        if let span = tile.folderSpan {
            tile.folderSpan = TileSpan(columns: min(span.columns, group.width), rows: min(span.rows, group.width))
        }
        tile.position = nil
        tile.automaticGridPosition = nil
        tile.freeGridPosition = nil
        let current = cell == nil ? [] : Self.tiles(in: group, autoAlignApps: autoAlignApps)
        if insertion == .inColumn, let cell, sourceIndex == destinationIndex,
           current.contains(where: { $0.id == id && $0.cell == cell }) { return layout }
        let occupied = current.filter { $0.id != id }
        group.tiles.removeAll { $0.id == id }
        if group.manual || !autoAlignApps, case let .before(anchor) = insertion {
            guard let reordered = Self.inserting([tile], before: anchor, in: next.groups[destinationIndex],
                                                 autoAlignApps: autoAlignApps) else { return nil }
            group.tiles = reordered
        } else {
            if let cell {
                let span = tile.gridSpan(columns: group.width)
                let width = span.columns
                let pos = TileCell(x: min(max(0, cell.x), group.width - width), y: min(1_000, max(0, cell.y)))
                let height = span.rows
                let blockers = occupied.filter { $0.intersects(pos, width: width, height: height) }
                if case let .lateral(anchor, yieldingAt) = insertion {
                    guard autoAlignApps, !group.manual, sourceIndex == destinationIndex, fromFolder == nil,
                          blockers.count == 1, let target = blockers.first, target.id == anchor, target.cell.y == pos.y,
                          yieldingAt.x >= 0, yieldingAt.x + target.width <= group.width, (0...1_000).contains(yieldingAt.y),
                          !occupied.contains(where: {
                              $0.id != anchor && $0.intersects(yieldingAt, width: target.width, height: target.height)
                          }),
                          !BoardPlacement(item: tile, cell: pos, width: width, height: height)
                              .intersects(yieldingAt, width: target.width, height: target.height)
                    else { return nil }
                    let positions = Dictionary(uniqueKeysWithValues: occupied.map { ($0.id, $0.cell) })
                    for index in group.tiles.indices {
                        let id = group.tiles[index].id
                        group.tiles[index].automaticGridPosition = id == anchor ? yieldingAt : positions[id]
                    }
                } else if insertion == .inColumn {
                    guard autoAlignApps, !group.manual, sourceIndex == destinationIndex, fromFolder == nil else { return nil }
                    let positions = Dictionary(uniqueKeysWithValues: occupied.map { ($0.id, $0.cell) })
                    let displaced = Set(blockers.map(\.id))
                    for index in group.tiles.indices {
                        let id = group.tiles[index].id
                        // Keep stationary neighbors at their existing cells as
                        // the moving tile frees and occupies space in its lane.
                        group.tiles[index].automaticGridPosition = displaced.contains(id) ? nil : positions[id]
                    }
                    var reserved = occupied.filter { !displaced.contains($0.id) }
                    reserved.append(BoardPlacement(item: tile, cell: pos, width: width, height: height))
                    for blocker in blockers.sorted(by: { ($0.cell.y, $0.cell.x) < ($1.cell.y, $1.cell.x) }) {
                        guard let index = group.tiles.firstIndex(where: { $0.id == blocker.id }), pos.y + height <= 1_000,
                              let row = ((pos.y + height)...1_000).first(where: { y in
                                  let candidate = TileCell(x: blocker.cell.x, y: y)
                                  return !reserved.contains { $0.intersects(candidate, width: blocker.width, height: blocker.height) }
                              }) else { continue }
                        var shifted = blocker
                        shifted.cell.y = row
                        group.tiles[index].automaticGridPosition = shifted.cell
                        reserved.append(shifted)
                    }
                } else if !blockers.isEmpty {
                    let leader: BoardPlacement<BoardTile>?
                    let vertical: Bool
                    let movesLeft: Bool
                    switch insertion {
                    case .before(let anchor):
                        leader = blockers.first { $0.id == anchor && $0.cell.y == pos.y && $0.cell.x >= pos.x }
                        vertical = false
                        movesLeft = false
                    case .after(let anchor):
                        leader = blockers.first { $0.id == anchor && $0.cell.y == pos.y && $0.cell.x < pos.x }
                        vertical = false
                        movesLeft = true
                    case .verticalBefore(let anchor):
                        leader = blockers.first { $0.id == anchor }
                        vertical = true
                        movesLeft = false
                    case .inColumn, .lateral, .end:
                        leader = nil
                        vertical = false
                        movesLeft = false
                    }
                    guard autoAlignApps, !group.manual,
                          leader != nil || blockers.allSatisfy({ $0.width * $0.height < width * height })
                    else { return nil }
                    // Occupants displaced by the inserted tile rejoin automatic packing.
                    var displaced = Set(blockers.map(\.id))
                    if let leader, let index = group.tiles.firstIndex(where: { $0.id == leader.id }) {
                        let shifted = vertical ? TileCell(x: leader.cell.x, y: pos.y + height)
                            : TileCell(x: movesLeft ? pos.x - leader.width : pos.x + width, y: pos.y)
                        let earlier = occupied.filter {
                            $0.id != leader.id && ($0.cell.y, $0.cell.x) < (pos.y, pos.x)
                        }
                        let slot: TileCell?
                        if shifted.x >= 0, shifted.x + leader.width <= group.width, shifted.y <= 1_000, !earlier.contains(where: {
                            $0.intersects(shifted, width: leader.width, height: leader.height)
                        }) { slot = shifted }
                        else {
                            let inserted = BoardPlacement(item: tile, cell: pos, width: width, height: height)
                            let firstRow = vertical ? shifted.y : pos.y + 1
                            slot = Self.firstSlot(for: leader.item, width: leader.width, height: leader.height,
                                                  startingAt: firstRow * group.width, columns: group.width,
                                                  occupied: earlier + [inserted])?.cell
                        }
                        if let slot {
                            group.tiles[index].automaticGridPosition = slot
                            displaced.remove(leader.id)
                            displaced.formUnion(occupied.lazy.filter {
                                $0.id != leader.id && $0.intersects(slot, width: leader.width, height: leader.height)
                            }.map(\.id))
                        }
                    }
                    for index in group.tiles.indices where displaced.contains(group.tiles[index].id) {
                        group.tiles[index].automaticGridPosition = nil
                    }
                }
                if group.manual { tile.position = pos }
                else if !autoAlignApps { tile.freeGridPosition = pos }
                else { tile.automaticGridPosition = pos }
            }
            let insertAt: Int
            if !group.manual, case let .before(anchor) = insertion {
                insertAt = group.tiles.firstIndex { $0.id == anchor } ?? group.tiles.endIndex
            } else if !group.manual, case let .after(anchor) = insertion {
                insertAt = group.tiles.firstIndex { $0.id == anchor }.map { $0 + 1 } ?? group.tiles.endIndex
            } else {
                insertAt = group.tiles.endIndex
            }
            group.tiles.insert(tile, at: insertAt)
        }
        next.groups[destinationIndex] = group
        if let sourceIndex, sourceIndex != destinationIndex || fromFolder != nil {
            Self.removeSource(id, from: &next.groups[sourceIndex], folderID: fromFolder)
        }
        return next
    }

    /// Insert among explicitly placed tiles, moving only the suffix and retaining
    /// the original coordinates of suffix tiles whenever their order still fits.
    private static func inserting(_ inserted: [BoardTile], before id: String, in group: TileGroup,
                                  autoAlignApps: Bool) -> [BoardTile]? {
        let ids = Set(inserted.map(\.id))
        let ordered = tiles(in: group, autoAlignApps: autoAlignApps).filter { !ids.contains($0.id) }.sorted { lhs, rhs in
            (lhs.cell.y, lhs.cell.x) < (rhs.cell.y, rhs.cell.x)
        }
        guard let anchor = ordered.firstIndex(where: { $0.id == id }) else { return nil }
        var placed = Array(ordered.prefix(anchor))
        let columns = group.width
        let start = ordered[anchor].cell
        var nextSlot = start.y * columns + start.x
        let displaced = ordered.dropFirst(anchor).map { ($0.item, $0.cell.y * columns + $0.cell.x) }
        for (item, originalSlot) in inserted.map({ ($0, nextSlot) }) + displaced {
            let span = item.gridSpan(columns: columns)
            guard let position = firstSlot(for: item, width: span.columns, height: span.rows, startingAt: max(nextSlot, originalSlot),
                                           columns: columns, occupied: placed) else { return nil }
            placed.append(position)
            nextSlot = position.cell.y * columns + position.cell.x + 1
        }
        return placed.map { placement in
            var item = placement.item
            if group.manual { item.position = placement.cell }
            else { item.freeGridPosition = placement.cell }
            return item
        }
    }

    @discardableResult
    func addFolder(in groupID: UUID, containing appID: String? = nil) -> String? {
        guard !locked, let index = groups.firstIndex(where: { $0.id == groupID }) else { return nil }
        let original = groups[index].tiles
        guard original.count < 250 || appID != nil else { return nil }
        let id = "startile.folder." + UUID().uuidString
        var next = layout
        var tile = BoardTile(id: id, folder: TileFolder(apps: appID.map { [$0] } ?? []))
        if let appID {
            guard let slot = original.firstIndex(where: { $0.id == appID && $0.folder == nil }) else { return nil }
            tile.size = original[slot].size
            tile.tileSpan = original[slot].tileSpan
            tile.folderSpan = tile.tileSpan
            tile.position = original[slot].position
            tile.freeGridPosition = original[slot].freeGridPosition
            next.groups[index].tiles[slot] = tile
        } else {
            next.groups[index].tiles.append(tile)
        }
        layout = next
        return id
    }

    @discardableResult
    func putInFolder(_ appID: String, from source: UUID? = nil, fromFolder: String? = nil,
                     folderID: String, in groupID: UUID, insertion: TileInsertion? = nil) -> Bool {
        guard !locked, source != nil || permitsLibraryPin(appID),
              let destination = groups.firstIndex(where: { $0.id == groupID }),
              let tileIndex = groups[destination].tiles.firstIndex(where: { $0.id == folderID }),
              var folder = groups[destination].tiles[tileIndex].folder else { return false }
        let sourceIndex = groups.firstIndex { $0.id == source }
        guard source != groupID || fromFolder != folderID,
              validSource(appID, groupIndex: sourceIndex, requestedGroup: source, folderID: fromFolder),
              sourceIndex.map({ index in !groups[index].tiles.contains { $0.id == appID && $0.folder != nil } }) ?? true
        else { return false }
        if let existing = folder.apps.firstIndex(of: appID) {
            if insertion != nil { folder.apps.remove(at: existing) }
        } else if folder.apps.count >= 250 { return false }
        if !folder.apps.contains(appID) {
            let index: Int
            if case .before(let anchor) = insertion {
                index = folder.apps.firstIndex(of: anchor) ?? folder.apps.endIndex
            } else {
                index = folder.apps.endIndex
            }
            folder.apps.insert(appID, at: index)
        }
        var next = layout
        next.groups[destination].tiles[tileIndex].folder = folder
        if let sourceIndex { Self.removeSource(appID, from: &next.groups[sourceIndex], folderID: fromFolder) }
        layout = next
        return true
    }

    @discardableResult
    func mergeApps(_ appID: String, from source: UUID? = nil, fromFolder: String? = nil,
                   onto targetID: String, in groupID: UUID) -> String? {
        guard !locked, appID != targetID, source != nil || permitsLibraryPin(appID),
              let destination = groups.firstIndex(where: { $0.id == groupID }),
              let tileIndex = groups[destination].tiles.firstIndex(where: { $0.id == targetID && $0.folder == nil })
        else { return nil }
        let sourceIndex = groups.firstIndex { $0.id == source }
        guard validSource(appID, groupIndex: sourceIndex, requestedGroup: source, folderID: fromFolder),
              sourceIndex.map({ index in !groups[index].tiles.contains { $0.id == appID && $0.folder != nil } }) ?? true
        else { return nil }

        let target = groups[destination].tiles[tileIndex]
        let folder = BoardTile(id: "startile.folder." + UUID().uuidString, size: target.size,
                               position: target.position, folder: TileFolder(apps: [targetID, appID]),
                               folderSpan: target.tileSpan, freeGridPosition: target.freeGridPosition,
                               tileSpan: target.tileSpan)
        var next = layout
        next.groups[destination].tiles[tileIndex] = folder
        if let sourceIndex { Self.removeSource(appID, from: &next.groups[sourceIndex], folderID: fromFolder) }
        layout = next
        return folder.id
    }

    private func validSource(_ id: String, groupIndex: Int?, requestedGroup: UUID?, folderID: String?) -> Bool {
        guard let groupIndex else { return requestedGroup == nil && folderID == nil }
        let tiles = groups[groupIndex].tiles
        if let folderID { return tiles.first(where: { $0.id == folderID })?.folder?.apps.contains(id) == true }
        return tiles.contains { $0.id == id }
    }

    private func permitsLibraryPins(_ selection: [TileSelection]) -> Bool {
        selection.allSatisfy { $0.groupID != nil || permitsLibraryPin($0.id) }
    }

    private func permitsLibraryPin(_ id: String) -> Bool {
        allowsDuplicateApps || FolderGroup.url(for: id) != nil || WebTile.url(for: id) != nil || !hasPinnedApp(id, on: pageIndex)
    }

    private static func removeSource(_ id: String, from group: inout TileGroup, folderID: String?) {
        if let folderID {
            guard let index = group.tiles.firstIndex(where: { $0.id == folderID }) else { return }
            guard let folder = group.tiles[index].folder else { return }
            let remaining = folder.apps.filter { $0 != id }
            if remaining.count > 1 {
                group.tiles[index].folder?.apps = remaining
            } else if let last = remaining.first, !group.tiles.contains(where: { $0.id == last }) {
                let old = group.tiles[index]
                group.tiles[index] = BoardTile(id: last, size: old.size, position: old.position,
                                              freeGridPosition: old.freeGridPosition ?? old.automaticGridPosition, tileSpan: old.tileSpan)
            } else {
                group.tiles.remove(at: index)
            }
        } else {
            group.tiles.removeAll { $0.id == id }
        }
    }

    func renameFolder(_ id: String, in groupID: UUID, to name: String) {
        updateGroup(groupID) { group in
            guard let index = group.tiles.firstIndex(where: { $0.id == id }) else { return }
            group.tiles[index].folder?.name = String(name.prefix(200))
        }
    }

    func reorderFolderItems(_ ids: [String], folderID: String, in groupID: UUID) {
        let moving = Set(ids)
        guard ids.count > 1, moving.count == ids.count else { return }
        updateGroup(groupID) { group in
            guard let index = group.tiles.firstIndex(where: { $0.id == folderID }),
                  var folder = group.tiles[index].folder,
                  folder.apps.filter({ moving.contains($0) }).count == ids.count else { return }
            var updated = ids.makeIterator()
            folder.apps = folder.apps.map { id in moving.contains(id) ? updated.next() ?? id : id }
            group.tiles[index].folder = folder
        }
    }

    func takeOutOfFolder(_ appID: String, folderID: String, in groupID: UUID) {
        placeTile(appID, from: groupID, fromFolder: folderID, in: groupID)
    }

    func dissolveFolder(_ id: String, in groupID: UUID) {
        updateGroup(groupID) { group in
            guard let index = group.tiles.firstIndex(where: { $0.id == id }),
                  let contents = group.tiles[index].folder?.apps else { return }
            let pinned = Set(group.tiles.map(\.id))
            let restored = contents.filter { !pinned.contains($0) }.map { BoardTile(id: $0) }
            guard group.tiles.count - 1 + restored.count <= 250 else { return }
            group.tiles.replaceSubrange(index...index, with: restored)
        }
    }

    func placements(options: BoardOptions) -> [GroupPlacement] {
        placements(forPage: pageIndex, options: options)
    }

    func placements(forPageID id: UUID, options: BoardOptions) -> [GroupPlacement]? {
        index(forPageID: id).map { placements(forPage: $0, options: options) }
    }

    func placements(forPage index: Int, options: BoardOptions) -> [GroupPlacement] {
        guard layout.pages.indices.contains(index) else { return [] }
        let page = layout.pages[index]
        if let cached = placementCache[page.id], options.hasSameLayoutGeometry(as: cached.options) { return cached.placements }
        let placed = Self.makePlacements(groups: page.groups, manual: page.manual, autoAlignApps: page.autoAlignApps, options: options)
        placementCache[page.id] = (options, placed)
        return placed
    }

    private static func makePlacements(groups: [TileGroup], manual: Bool, autoAlignApps: Bool, options: BoardOptions,
                                       overriddenTiles: [UUID: [BoardPlacement<BoardTile>]] = [:]) -> [GroupPlacement] {
        let sized = groups.map {
            GroupPlacement(group: $0, tileGap: options.tileGap, tileSide: CGFloat(options.tileSize),
                           autoAlignApps: autoAlignApps, tiles: overriddenTiles[$0.id])
        }
        var placed: [GroupPlacement] = []
        var pending: [GroupPlacement] = []
        for var item in sized {
            let legacy = item.group.position.map { TileCell(x: $0.x * 56, y: $0.y * 56) }
            if manual, let start = item.group.origin ?? legacy {
                item.frame.origin = CGPoint(x: CGFloat(start.x), y: CGFloat(start.y))
                if !placed.contains(where: { $0.frame.overlaps(item.frame) }) {
                    placed.append(item)
                    continue
                }
            }
            pending.append(item)
        }
        let gap = CGFloat(options.groupGap)
        if !manual {
            let anchored = pending.filter { $0.group.compactAnchor != nil }
                .sorted { ($0.group.compactAnchor?.y ?? 0) < ($1.group.compactAnchor?.y ?? 0) }
            for var item in anchored {
                let x = CGFloat(item.group.compactAnchor?.x ?? 0)
                item.frame.origin = CGPoint(x: x, y: compactY(at: x, size: item.frame.size, below: placed, gap: gap, horizontalClearance: 0))
                placed.append(item)
            }
            pending.removeAll { $0.group.compactAnchor != nil }
        }
        let baseline = (placed.map(\.frame.maxY).max() ?? -gap) + gap
        var x: CGFloat = 0
        var manualRowY = baseline
        var manualRowHeight: CGFloat = 0
        for (index, var item) in pending.enumerated() {
            if index % options.columns == 0 {
                x = 0
                if index > 0 && manual { manualRowY += manualRowHeight + gap }
                manualRowHeight = 0
            }
            var y = baseline
            let right = x + item.frame.width
            if manual {
                y = manualRowY
                manualRowHeight = max(manualRowHeight, item.frame.height)
            } else {
                y = compactY(at: x, size: item.frame.size, below: placed, gap: gap, horizontalClearance: gap)
            }
            item.frame.origin = CGPoint(x: x, y: y)
            placed.append(item)
            x = right + gap
        }
        guard !manual, groups.contains(where: { $0.compactAnchor != nil }) else { return placed }
        let placements = Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0) })
        return groups.compactMap { placements[$0.id] }
    }

    private static func compactY(at x: CGFloat, size: CGSize, below placed: [GroupPlacement],
                                 gap: CGFloat, horizontalClearance: CGFloat) -> CGFloat {
        let blockers = placed.map(\.frame)
            .filter { x < $0.maxX + horizontalClearance && $0.minX < x + size.width + horizontalClearance }
            .sorted { $0.minY < $1.minY }
        var y: CGFloat = 0
        for blocker in blockers {
            if y + size.height + gap <= blocker.minY { break }
            y = max(y, blocker.maxY + gap)
        }
        return y
    }

    private struct Backup: Codable {
        var version = 4
        var layout: Layout
        var appearance: BoardOptions
        var details: [String: TileDetails]?
    }

    func exportLayout(options: BoardOptions, details: [String: TileDetails]? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Backup(layout: layout, appearance: options, details: details))
    }

    func importLayout(_ data: Data, onDetails: ([String: TileDetails]) -> Void = { _ in }) throws -> BoardOptions {
        guard data.count <= 16_000_000 else { throw ImportError.invalid }
        let backup = try JSONDecoder().decode(Backup.self, from: data)
        let pages = backup.layout.pages
        let groups = pages.flatMap(\.groups)
        guard !locked, (1...4).contains(backup.version), backup.appearance.isValid, pages.count <= 20,
              backup.details.map({ $0.count <= 1_500 && $0.allSatisfy { Self.validAppID($0.key) && $0.value.isValid } }) ?? true,
              Set(pages.map(\.id)).count == pages.count, pages.allSatisfy({ $0.groups.count <= 100 }),
              Set(groups.map(\.id)).count == groups.count,
              groups.reduce(0, { $0 + $1.tiles.count }) <= 1_500,
              groups.allSatisfy({ group in
                  (2...14).contains(group.width) && group.name.count <= 200
                      && group.tiles.count <= 250 && Set(group.tiles.map(\.id)).count == group.tiles.count
                      && Self.valid(group.origin, x: 12_000, y: 48_000)
                      && Self.valid(group.compactAnchor, x: 12_000, y: 48_000)
                      && Self.valid(group.position, x: 214, y: 857)
                      && group.tiles.allSatisfy { tile in
                          Self.validAppID(tile.id) && Self.valid(tile.position, x: 14, y: 1_000)
                              && Self.valid(tile.automaticGridPosition, x: 14, y: 1_000)
                              && Self.valid(tile.freeGridPosition, x: 14, y: 1_000)
                              && (tile.folderSpan.map { (1...14).contains($0.columns) && (1...14).contains($0.rows) && tile.folder != nil } ?? true)
                              && (tile.tileSpan.map {
                                  (1...BoardTile.maximumTileSpan).contains($0.columns)
                                      && (1...BoardTile.maximumTileSpan).contains($0.rows)
                              } ?? true)
                              && (tile.folder.map { folder in
                                  tile.id.hasPrefix("startile.folder.") && folder.name.count <= 200
                                      && folder.apps.count <= 250 && Set(folder.apps).count == folder.apps.count
                                      && folder.apps.allSatisfy(Self.validAppID)
                              } ?? true)
                      }
              }) else { throw ImportError.invalid }
        var next = backup.layout
        Self.migrateGroupArrangement(in: &next)
        if !backup.appearance.allowsDuplicateGroupNames { Self.disambiguateGroupNames(in: &next) }
        next.initialized = true
        undoHistory.removeAll()
        tracksUndo = false
        layout = next
        tracksUndo = true
        if let details = backup.details { onDetails(details) }
        return backup.appearance
    }

    private static func validAppID(_ id: String) -> Bool { !id.isEmpty && id.count <= 2_048 }

    private static func valid(_ cell: TileCell?, x: Int, y: Int) -> Bool {
        cell.map { (0...x).contains($0.x) && (0...y).contains($0.y) } ?? true
    }

    private enum ImportError: LocalizedError {
        case invalid
        var errorDescription: String? { "布局文件包含超出范围的设置，或文件版本不受支持。" }
    }

    private static func removeEmptyGroupTops(in layout: inout Layout, comparedTo previous: Layout? = nil) {
        let oldPages = Dictionary((previous?.pages ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for pageIndex in layout.pages.indices {
            let page = layout.pages[pageIndex]
            let old = oldPages[page.id]
            if old?.autoAlignApps == page.autoAlignApps, old?.groups == page.groups { continue }
            let oldGroups = Dictionary((old?.groups ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for groupIndex in page.groups.indices {
                let group = page.groups[groupIndex]
                if old?.autoAlignApps == page.autoAlignApps, oldGroups[group.id] == group { continue }
                let offset = packedTiles(in: group, autoAlignApps: page.autoAlignApps).map(\.cell.y).min() ?? 0
                guard offset > 0 else { continue }
                for tileIndex in group.tiles.indices {
                    var tile = group.tiles[tileIndex]
                    tile.position = movingUp(tile.position, by: offset)
                    tile.automaticGridPosition = movingUp(tile.automaticGridPosition, by: offset)
                    tile.freeGridPosition = movingUp(tile.freeGridPosition, by: offset)
                    layout.pages[pageIndex].groups[groupIndex].tiles[tileIndex] = tile
                }
            }
        }
    }

    private static func movingUp(_ cell: TileCell?, by offset: Int) -> TileCell? {
        cell.map { TileCell(x: $0.x, y: max(0, $0.y - offset)) }
    }

    static func tiles(in group: TileGroup, autoAlignApps: Bool = true) -> [BoardPlacement<BoardTile>] {
        let placements = packedTiles(in: group, autoAlignApps: autoAlignApps)
        let offset = placements.map(\.cell.y).min() ?? 0
        guard offset > 0 else { return placements }
        return placements.map {
            var tile = $0
            tile.cell.y -= offset
            return tile
        }
    }

    private static func packedTiles(in group: TileGroup, autoAlignApps: Bool) -> [BoardPlacement<BoardTile>] {
        let compact = autoAlignApps && !group.manual
        let items: [BoardTile]
        if compact {
            let sized: [(tile: BoardTile, area: Int)] = group.tiles.map { tile in
                let span = tile.gridSpan(columns: group.width)
                return (tile, span.columns * span.rows)
            }
            // Swift's stable sort retains the existing order among equal-area tiles.
            items = sized.sorted { $0.area > $1.area }.map(\.tile)
        } else { items = group.tiles }
        return pack(items, columns: group.width, keepOrder: !group.manual && !compact, desired: { tile in
            if group.manual { return tile.position }
            return autoAlignApps ? tile.automaticGridPosition : tile.freeGridPosition ?? tile.automaticGridPosition
        }, size: {
            let span = $0.gridSpan(columns: group.width)
            return (span.columns, span.rows)
        })
    }

    /// Reserve valid explicit positions before filling unassigned or overlapping cells.
    private static func pack<Item: Identifiable>(_ items: [Item], columns: Int, keepOrder: Bool,
                                                 desired: (Item) -> TileCell?,
                                                 size: (Item) -> (Int, Int),
                                                 reserved: [BoardPlacement<Item>] = []) -> [BoardPlacement<Item>] {
        var result = reserved
        var overflow: [Item] = []
        for item in items {
            let (width, height) = size(item)
            if let cell = desired(item), cell.x >= 0, cell.y >= 0, cell.x + width <= columns,
               !result.contains(where: { $0.intersects(cell, width: width, height: height) }) {
                result.append(BoardPlacement(item: item, cell: cell, width: width, height: height))
            } else {
                overflow.append(item)
            }
        }
        var nextSlot = 0
        var nextBySpan: [TileSpan: Int] = [:]
        for item in overflow {
            let (width, height) = size(item)
            let span = TileSpan(columns: width, rows: height)
            var slot = keepOrder ? nextSlot : nextBySpan[span, default: 0]
            while true {
                let cell = TileCell(x: slot % columns, y: slot / columns)
                if cell.x + width <= columns, !result.contains(where: { $0.intersects(cell, width: width, height: height) }) {
                    result.append(BoardPlacement(item: item, cell: cell, width: width, height: height))
                    nextSlot = slot + 1
                    if !keepOrder { nextBySpan[span] = nextSlot }
                    break
                }
                slot += 1
            }
        }
        return result
    }
}

struct BoardOptions: Codable, Equatable {
    static let tileCornerRange = 0...56
    var columns = 3
    var groupGap = 24
    var tileGap = 8
    var sidebarVisible = true
    var sidebarWidth = 236
    var savedAllowsDuplicateApps: Bool? = nil
    var savedAllowsDuplicateGroupNames: Bool? = nil
    var allowsDuplicateGroupNames: Bool {
        get { savedAllowsDuplicateGroupNames ?? false }
        set { savedAllowsDuplicateGroupNames = newValue ? true : nil }
    }
    var allowsDuplicateApps: Bool {
        get { savedAllowsDuplicateApps ?? false }
        set { savedAllowsDuplicateApps = newValue ? true : nil }
    }

    var savedTileSize: Int? = nil
    var savedIconRatio: Int? = nil
    var usesAppIconColor: Bool? = nil
    var customTileCornerRadius: Int? = nil
    var hidesAppTileNames: Bool? = nil
    var showsStripTileNames: Bool? = nil
    var showsFolderTileNames: Bool? = nil
    var savedFolderAppNamesVisible: Bool? = nil
    var appTileNamesVisible: Bool {
        get { !(hidesAppTileNames ?? false) }
        set {
            if savedFolderAppNamesVisible == nil { savedFolderAppNamesVisible = appTileNamesVisible }
            hidesAppTileNames = newValue ? nil : true
        }
    }

    var stripTileNamesVisible: Bool {
        get { showsStripTileNames ?? false }
        set { showsStripTileNames = newValue ? true : nil }
    }

    func showsAppTileName(for span: TileSpan) -> Bool {
        guard appTileNamesVisible, span.columns > 1 || span.rows > 1 else { return false }
        return min(span.columns, span.rows) > 1 || stripTileNamesVisible
    }

    var folderAppNamesVisible: Bool {
        get { savedFolderAppNamesVisible ?? appTileNamesVisible }
        set { savedFolderAppNamesVisible = newValue }
    }

    var folderTileNamesVisible: Bool {
        get { showsFolderTileNames ?? false }
        set { showsFolderTileNames = newValue ? true : nil }
    }

    var tileSize: Int {
        get { savedTileSize ?? 42 }
        set { savedTileSize = newValue }
    }
    var iconRatio: Int {
        get { (savedIconRatio ?? 90) - 50 }
        set { savedIconRatio = newValue + 50 }
    }

    var iconScale: CGFloat { CGFloat(savedIconRatio ?? 90) / 100 }

    var contentIconProportion: CGFloat { 0.5 + 0.5 * pow(CGFloat(iconRatio) / 100, 0.35) }

    func tileIconProportion(for span: TileSpan) -> CGFloat {
        if span.columns == 1, span.rows == 1 { return 1 }
        return contentIconProportion
    }

    func hasSameLayoutGeometry(as other: Self) -> Bool {
        columns == other.columns && groupGap == other.groupGap && tileGap == other.tileGap
            && tileSize == other.tileSize && sidebarVisible == other.sidebarVisible && sidebarWidth == other.sidebarWidth
    }

    var appIconColorEnabled: Bool {
        get { usesAppIconColor ?? false }
        set { usesAppIconColor = newValue ? true : nil }
    }

    var tileCornerRadius: Int {
        get { customTileCornerRadius ?? Int((CGFloat(tileSize) / 3).rounded()) }
        set { customTileCornerRadius = newValue }
    }

    func tileCornerRadius(shortSide: CGFloat) -> CGFloat {
        min(shortSide / 2, CGFloat(tileCornerRadius))
    }

    var isValid: Bool {
        (1...8).contains(columns) && (0...100).contains(groupGap)
            && (0...32).contains(tileGap) && (160...340).contains(sidebarWidth)
            && (32...76).contains(tileSize) && (0...100).contains(iconRatio)
            && (customTileCornerRadius.map { Self.tileCornerRange.contains($0) } ?? true)
    }
}

struct GroupPlacement: Identifiable {
    static let defaultTileSide: CGFloat = 42
    static let titleHeight: CGFloat = 36

    let group: TileGroup
    let tileGap: Int
    let tileSide: CGFloat
    let autoAlignApps: Bool
    private(set) var tiles: [BoardPlacement<BoardTile>]
    var frame: CGRect
    var id: UUID { group.id }
    var pitch: CGFloat { tileSide + CGFloat(tileGap) }
    var usesFreePlacement: Bool { group.manual || !autoAlignApps }

    func excludingFromDrop(_ ids: Set<String>) -> Self {
        var result = self
        result.tiles.removeAll { ids.contains($0.id) }
        return result
    }

    func frame(for tile: BoardPlacement<BoardTile>) -> CGRect {
        CGRect(x: frame.minX + CGFloat(tile.cell.x) * pitch,
               y: frame.minY + Self.titleHeight + CGFloat(tile.cell.y) * pitch,
               width: CGFloat(tile.width) * pitch - CGFloat(tileGap),
               height: CGFloat(tile.height) * pitch - CGFloat(tileGap))
    }

    func insertionSeam(at point: CGPoint, excluding id: String) -> String? {
        let row = tiles.filter { tile in
            let rect = frame(for: tile)
            return tile.id != id && rect.minY <= point.y && point.y < rect.maxY
        }.sorted { $0.cell.x < $1.cell.x }
        for (left, right) in zip(row, row.dropFirst()) where left.cell.x + left.width == right.cell.x {
            let a = frame(for: left)
            let b = frame(for: right)
            let x = (a.maxX + b.minX) / 2
            // A few points on either edge also count, including when tile spacing is zero.
            let tolerance = max(6, CGFloat(tileGap) / 2 + 3)
            guard abs(point.x - x) <= tolerance else { continue }
            return right.id
        }
        return nil
    }

    func leadingInsertion(at point: CGPoint, excluding id: String) -> BoardPlacement<BoardTile>? {
        let gutter = max(12, min(22, pitch * 0.36))
        guard !usesFreePlacement, point.y >= frame.minY + Self.titleHeight, point.y < frame.maxY,
              point.x >= frame.minX - gutter, point.x < frame.maxX else { return nil }
        let leading = tiles.filter { tile in
            let rect = frame(for: tile)
            return tile.id != id && rect.minY <= point.y && point.y < rect.maxY
        }.min { $0.cell.x < $1.cell.x }
        guard let leading else { return nil }
        let edge = frame(for: leading).minX
        let inward = max(6, min(14, tileSide * 0.21))
        guard point.x <= edge + inward else { return nil }
        return leading
    }

    func edgeInsertion(at point: CGPoint, size: TileSize, span: TileSpan?, excluding id: String)
        -> (cell: TileCell, insertion: TileInsertion, distance: CGFloat)? {
        let tolerance = max(9, min(16, CGFloat(tileGap) / 2 + 7))
        guard !usesFreePlacement, point.y >= frame.minY + Self.titleHeight, point.y < frame.maxY,
              point.x >= frame.minX - 22, point.x <= frame.maxX + 22 else { return nil }
        let width = min(span?.columns ?? size.width, group.width)
        if let leading = leadingInsertion(at: point, excluding: id) {
            let x = max(0, leading.cell.x - width + 1)
            if x + width <= group.width {
                return (TileCell(x: x, y: leading.cell.y), .before(leading.id), abs(point.x - frame(for: leading).minX))
            }
        }
        let row = tiles.filter {
            let rect = frame(for: $0)
            return $0.id != id && rect.minY <= point.y && point.y < rect.maxY
        }.sorted { $0.cell.x < $1.cell.x }
        for (left, right) in zip(row, row.dropFirst()) where left.cell.x + left.width == right.cell.x {
            let edge = (frame(for: left).maxX + frame(for: right).minX) / 2
            let distance = abs(point.x - edge)
            if distance <= tolerance, right.cell.x + width <= group.width {
                return (right.cell, .before(right.id), distance)
            }
        }
        guard let last = row.last else { return nil }
        let edge = frame(for: last).maxX
        guard point.x >= edge - tolerance, point.x <= edge + 22 else { return nil }
        let x = last.cell.x + last.width
        if x + width <= group.width {
            return (TileCell(x: x, y: last.cell.y), .end, abs(point.x - edge))
        }
        let start = group.width - width
        let shifted = TileCell(x: start - last.width, y: last.cell.y)
        if shifted.x >= 0, !tiles.contains(where: {
            $0.id != id && $0.id != last.id && $0.intersects(shifted, width: last.width, height: last.height)
        }) {
            return (TileCell(x: start, y: last.cell.y), .after(last.id), abs(point.x - edge))
        }
        let nextRow = row.map { $0.cell.y + $0.height }.max() ?? 0
        let cell = TileCell(y: min(nextRow, 1_000))
        let next = tiles.first { $0.id != id && $0.cell == cell }
        return (cell, next.map { .before($0.id) } ?? .end, abs(point.x - edge))
    }

    static func insertionGroup(at point: CGPoint, in groups: [Self], gap: CGFloat, allowsBottomExtension: Bool) -> Self? {
        if let body = groups.first(where: {
            $0.frame.contains(point) && point.y >= $0.frame.minY + Self.titleHeight
        }) { return body }
        guard allowsBottomExtension else { return nil }
        // A drag can extend the group just above the pointer while it
        // is in the gap or the next title. Crossing into the next grid
        // selects that group explicitly.
        return groups.filter {
            point.x >= $0.frame.minX && point.x < $0.frame.maxX && point.y >= $0.frame.maxY
                && point.y - $0.frame.maxY <= max($0.pitch, gap + Self.titleHeight)
        }.max { $0.frame.maxY < $1.frame.maxY }
    }

    func bottomInsertionCell(at centerX: CGFloat, size: TileSize, span: TileSpan?, excluding ids: Set<String>) -> TileCell {
        let width = min(span?.columns ?? size.width, group.width)
        let proposed = (centerX - frame.minX + CGFloat(tileGap) / 2) / pitch - CGFloat(width) / 2
        let row = tiles.filter { !ids.contains($0.id) }.map { $0.cell.y + $0.height }.max() ?? 0
        return TileCell(x: min(group.width - width, max(0, Int(proposed.rounded()))), y: min(row, 1_000))
    }

    func insertion(at point: CGPoint, excluding id: String) -> TileInsertion {
        guard point.y >= frame.minY + Self.titleHeight else { return .end }
        let remaining = tiles.filter { $0.id != id }.sorted { ($0.cell.y, $0.cell.x) < ($1.cell.y, $1.cell.x) }
        let frames = remaining.map { frame(for: $0) }

        func before(_ index: Int) -> TileInsertion {
            remaining.indices.contains(index) ? .before(remaining[index].id) : .end
        }

        if let hit = frames.firstIndex(where: { $0.contains(point) }) {
            return before(point.x < frames[hit].midX ? hit : hit + 1)
        }

        let row = frames.indices.filter { frames[$0].minY <= point.y && point.y < frames[$0].maxY }
        let right = row.filter { frames[$0].minX >= point.x }.min { frames[$0].minX < frames[$1].minX }
        if let right { return before(right) }
        if let last = row.max() { return before(last + 1) }
        return before(frames.firstIndex { $0.minY >= point.y } ?? remaining.endIndex)
    }

    func freeFolderSlot(at point: CGPoint, size: TileSize, span: TileSpan?, excluding id: String) -> TileCell? {
        let width = min(span?.columns ?? size.width, group.width)
        let height = min(span?.rows ?? size.height, group.width)
        let x = (point.x - frame.minX + CGFloat(tileGap) / 2) / pitch - CGFloat(width) / 2
        let y = (point.y - frame.minY - Self.titleHeight + CGFloat(tileGap) / 2) / pitch - CGFloat(height) / 2
        let cell = TileCell(x: min(group.width - width, max(0, Int(x.rounded()))),
                            y: min(1_000, max(0, Int(y.rounded()))))
        return tiles.contains { $0.id != id && $0.intersects(cell, width: width, height: height) } ? nil : cell
    }

    func nearestSlot(to point: CGPoint, size: TileSize, span: TileSpan? = nil, excluding id: String? = nil,
                     isFolder: Bool = false) -> TileCell {
        let width = min(span?.columns ?? size.width, group.width)
        let height = min(span?.rows ?? size.height, isFolder ? group.width : BoardTile.maximumTileSpan)
        let maxX = group.width - width
        let existingRows = tiles.map { $0.cell.y + $0.height }.max() ?? 0
        let occupied = usesFreePlacement ? tiles.filter { $0.id != id } : []
        let contentX = (point.x - frame.minX + CGFloat(tileGap) / 2) / pitch - CGFloat(width) / 2
        let contentY = (point.y - frame.minY - Self.titleHeight + CGFloat(tileGap) / 2) / pitch - CGFloat(height) / 2
        let maxRow = min(1_000, max(existingRows, autoAlignApps ? 0 : Int(contentY.rounded()) + 1))
        var nearest = TileCell(x: min(maxX, max(0, Int(contentX.rounded()))),
                               y: min(maxRow, max(0, Int(contentY.rounded()))))
        if !occupied.contains(where: { $0.intersects(nearest, width: width, height: height) }) { return nearest }
        var distance = CGFloat.infinity
        for y in 0...maxRow {
            for x in 0...maxX {
                let cell = TileCell(x: x, y: y)
                let dx = CGFloat(x) - contentX
                let dy = CGFloat(y) - contentY
                let candidate = dx * dx + dy * dy
                if candidate < distance && !occupied.contains(where: { $0.intersects(cell, width: width, height: height) }) {
                    distance = candidate
                    nearest = cell
                }
            }
        }
        return nearest
    }

    func overlappingInsertionCell(at center: CGPoint, size: TileSize, span: TileSpan?, excluding id: String,
                                  canDisplaceOne: Bool, allowsBottomExtension: Bool = false) -> TileCell? {
        guard !usesFreePlacement,
              allowsBottomExtension || (frame.contains(center) && center.y >= frame.minY + Self.titleHeight)
        else { return nil }
        let dimensions = BoardTile(id: id, size: size, tileSpan: span).gridSpan(columns: group.width)
        let area = dimensions.columns * dimensions.rows
        guard area > 1 else { return nil }
        let remaining = tiles.filter { $0.id != id }
        var cell = nearestSlot(to: center, size: size, span: span, excluding: id)
        if allowsBottomExtension {
            cell.y = min(cell.y, remaining.map { $0.cell.y + $0.height }.max() ?? 0)
        }
        let blockers = remaining.filter { $0.intersects(cell, width: dimensions.columns, height: dimensions.rows) }
        let fitsOpenRow = allowsBottomExtension && cell.y > 0 && blockers.isEmpty
        guard fitsOpenRow || blockers.count >= (canDisplaceOne ? 1 : 2),
              blockers.allSatisfy({ $0.width * $0.height < area }) else { return nil }
        return cell
    }

    func emptyInsertionCell(at center: CGPoint, size: TileSize, span: TileSpan?, excluding id: String,
                            isFolder: Bool) -> TileCell? {
        guard !usesFreePlacement, frame.contains(center), center.y >= frame.minY + Self.titleHeight else { return nil }
        let width = min(span?.columns ?? size.width, group.width)
        let height = min(span?.rows ?? size.height, isFolder ? group.width : BoardTile.maximumTileSpan)
        let cell = nearestSlot(to: center, size: size, span: span, excluding: id, isFolder: isFolder)
        let rect = CGRect(x: frame.minX + CGFloat(cell.x) * pitch,
                          y: frame.minY + Self.titleHeight + CGFloat(cell.y) * pitch,
                          width: CGFloat(width) * pitch - CGFloat(tileGap),
                          height: CGFloat(height) * pitch - CGFloat(tileGap))
        // Leave the grid seams available for insertion and reserve an empty
        // footprint when the dragged tile is clearly centered over it.
        guard abs(center.x - rect.midX) <= pitch * 0.32,
              abs(center.y - rect.midY) <= pitch * 0.32,
              !tiles.contains(where: { $0.id != id && $0.intersects(cell, width: width, height: height) })
        else { return nil }
        return cell
    }

    func footprintInsertion(at center: CGPoint, from origin: CGRect? = nil, size: TileSize, span: TileSpan?,
                            excluding id: String, isFolder: Bool)
        -> (cell: TileCell, insertion: TileInsertion)? {
        guard !usesFreePlacement, frame.contains(center), center.y >= frame.minY + Self.titleHeight else { return nil }
        if let cell = emptyInsertionCell(at: center, size: size, span: span, excluding: id, isFolder: isFolder) {
            return (cell, .end)
        }
        let width = min(span?.columns ?? size.width, group.width)
        let height = min(span?.rows ?? size.height, isFolder ? group.width : BoardTile.maximumTileSpan)
        let cell = nearestSlot(to: center, size: size, span: span, excluding: id, isFolder: isFolder)
        let blockers = tiles.filter { $0.id != id && $0.intersects(cell, width: width, height: height) }
        guard !blockers.isEmpty else { return nil }
        if blockers.count > 1, blockers.allSatisfy({ $0.width * $0.height < width * height }) {
            return (cell, .end)
        }
        let movedVertically = origin.map {
            let dx = abs(center.x - $0.midX), dy = abs(center.y - $0.midY)
            return dy >= pitch * 0.5 && dx <= pitch * 0.45
        } ?? false
        let anchor = blockers.filter {
            let contained = cell.x >= $0.cell.x && cell.x + width <= $0.cell.x + $0.width
                && cell.y >= $0.cell.y && cell.y + height <= $0.cell.y + $0.height
            if !isFolder, $0.item.folder != nil, contained { return false }
            let crossesRowEdge = cell.y != $0.cell.y
                && (cell.y < $0.cell.y || cell.y + height > $0.cell.y + $0.height)
            return movedVertically || crossesRowEdge
        }.min { ($0.cell.y, $0.cell.x) < ($1.cell.y, $1.cell.x) }
        return anchor.map { (cell, .verticalBefore($0.id)) }
    }

    func columnInsertion(at center: CGPoint, excluding id: String) -> TileCell? {
        guard !usesFreePlacement, let source = tiles.first(where: { $0.id == id }),
              center.y >= frame.minY + Self.titleHeight else { return nil }
        let origin = frame(for: source)
        guard abs(center.x - origin.midX) <= pitch * 0.55, abs(center.y - origin.midY) >= pitch * 0.42
        else { return nil }
        let y = source.cell.y + Int(((center.y - origin.midY) / pitch).rounded())
        let bottom = tiles.map { $0.cell.y + $0.height }.max() ?? 0
        let target = TileCell(x: source.cell.x, y: min(1_000, bottom, max(0, y)))
        if source.item.folder == nil, tiles.contains(where: {
            $0.id != id && $0.item.folder != nil && target.x >= $0.cell.x && target.y >= $0.cell.y
                && target.x + source.width <= $0.cell.x + $0.width
                && target.y + source.height <= $0.cell.y + $0.height
        }) { return nil }
        return target
    }

    func lateralInsertion(at point: CGPoint, center: CGPoint, excluding id: String)
        -> (cell: TileCell, insertion: TileInsertion)? {
        guard !usesFreePlacement, let source = tiles.first(where: { $0.id == id }) else { return nil }
        let target = tiles.first { tile in
            guard tile.id != id, tile.cell.y == source.cell.y else { return false }
            let bounds = frame(for: tile)
            return bounds.contains(point) || (bounds.maxX == frame.maxX && point.x >= bounds.maxX
                && point.x <= bounds.maxX + min(12, pitch * 0.24) && point.y >= bounds.minY && point.y < bounds.maxY)
        }
        guard let target, source.cell.x != target.cell.x,
              source.item.folder != nil || target.item.folder == nil else { return nil }
        let origin = frame(for: source)
        let aimedFrame = CGRect(x: center.x - origin.width / 2, y: center.y - origin.height / 2,
                                width: origin.width, height: origin.height)
        guard abs(center.y - origin.midY) <= pitch * 0.45,
              abs(center.x - origin.midX) >= pitch * 0.55,
              aimedFrame.overlaps(frame(for: target)) else { return nil }

        let movesRight = target.cell.x > source.cell.x
        let cell = TileCell(x: min(target.cell.x, group.width - source.width), y: target.cell.y)
        guard movesRight ? cell.x > source.cell.x : cell.x < source.cell.x else { return nil }
        let incoming = BoardPlacement(item: source.item, cell: cell, width: source.width, height: source.height)
        let otherTiles = tiles.filter { $0.id != id && $0.id != target.id }
        guard !otherTiles.contains(where: { $0.intersects(cell, width: source.width, height: source.height) }) else { return nil }
        let candidates = (0...(group.width - target.width)).sorted { abs($0 - source.cell.x) < abs($1 - source.cell.x) }
        let occupied = otherTiles + [incoming]
        let lastRow = min(1_000, occupied.map { $0.cell.y + $0.height }.max() ?? cell.y)
        guard lastRow >= cell.y else { return nil }
        for row in cell.y...lastRow {
            for x in candidates where row > cell.y || (movesRight ? x < cell.x : x >= cell.x + source.width) {
                let destination = TileCell(x: x, y: row)
                guard !occupied.contains(where: { $0.intersects(destination, width: target.width, height: target.height) }) else { continue }
                return (cell, .lateral(target.id, yieldingAt: destination))
            }
        }
        return nil
    }

    func tileForMerge(at point: CGPoint, excluding id: String) -> BoardPlacement<BoardTile>? {
        guard insertionSeam(at: point, excluding: id) == nil else { return nil }
        return tiles.first { tile in
            guard tile.id != id else { return false }
            let bounds = frame(for: tile)
            // Existing folders accept drops nearer their edges. Insertion seams still take precedence.
            let margin: CGFloat = tile.item.folder == nil ? 0.16 : 0.06
            return bounds.insetBy(dx: bounds.width * margin, dy: bounds.height * margin).contains(point)
        }
    }

    func requiresMergePause(for id: String, draggedSize: CGSize) -> Bool {
        guard let target = tiles.first(where: { $0.id == id && $0.cell.x == 0 && $0.item.folder == nil }) else { return false }
        let bounds = frame(for: target)
        return draggedSize.width > bounds.width || draggedSize.height > bounds.height
    }

    func firstColumnMergeReach(for tile: BoardPlacement<BoardTile>, draggedSize: CGSize,
                               displayed: GroupPlacement?) -> CGRect {
        let original = frame(for: tile)
        let displayedBounds = displayed.flatMap { group in
            group.tiles.first { $0.id == tile.id }.map { group.frame(for: $0) }
        }
        let previewRight = displayedBounds.map { min($0.maxX, original.maxX + draggedSize.width) } ?? original.maxX
        let left = original.minX + original.width * 0.12
        let right = max(original.maxX, previewRight) + original.width * 0.24
        // Keep the horizontal path of the yielding tile reachable while the grid animates.
        return CGRect(x: left, y: original.minY - original.height * 0.22,
                      width: right - left, height: original.height * 1.44)
    }

    func allowsFirstColumnMerge(at point: CGPoint, onto id: String, excluding movingID: String) -> Bool {
        guard insertionSeam(at: point, excluding: movingID) == nil else { return false }
        return tileForMerge(at: point, excluding: movingID).map { $0.id == id } ?? true
    }

    static func appMergeTarget(at point: CGPoint, footprint: CGRect, in groups: [Self],
                               beforeInsertion original: [Self] = [], excluding id: String)
        -> (Self, BoardPlacement<BoardTile>)? {
        for placements in [groups, original] where !placements.isEmpty {
            let pointedGroup = placements.first { $0.frame.contains(point) }
            guard pointedGroup?.insertionSeam(at: point, excluding: id) == nil else { return nil }
            if let group = pointedGroup, let tile = group.tileForMerge(at: point, excluding: id) {
                return tile.item.folder == nil ? (group, tile) : nil
            }
            if let covered = coveredAppMergeTarget(footprint, in: placements, excluding: id) {
                return covered
            }
        }
        return displacedAppMergeTarget(at: point, footprint: footprint, in: original, displayed: groups, excluding: id)
    }

    private static func displacedAppMergeTarget(at point: CGPoint, footprint: CGRect, in original: [Self],
                                                displayed: [Self], excluding id: String)
        -> (Self, BoardPlacement<BoardTile>)? {
        for group in original where group.frame.intersects(footprint) {
            guard let preview = displayed.first(where: { $0.id == group.id }) else { continue }
            for tile in group.tiles where tile.id != id && tile.item.folder == nil {
                let bounds = group.frame(for: tile)
                guard footprint.width > bounds.width || footprint.height > bounds.height else { continue }
                // Leave the approach from the group's leading edge available for insertion.
                let reach = CGRect(x: bounds.minX + bounds.width * 0.12, y: bounds.minY - bounds.height * 0.12,
                                   width: bounds.width * 1.12, height: bounds.height * 1.24)
                let overlap = bounds.intersection(footprint)
                guard reach.contains(point), overlap.width >= bounds.width * 0.55,
                      overlap.height >= bounds.height * 0.65,
                      let shifted = preview.tiles.first(where: { $0.id == tile.id }),
                      preview.frame(for: shifted) != bounds else { continue }
                return (group, tile)
            }
        }
        return nil
    }

    private static func coveredAppMergeTarget(_ footprint: CGRect, in groups: [Self], excluding id: String)
        -> (Self, BoardPlacement<BoardTile>)? {
        let center = CGPoint(x: footprint.midX, y: footprint.midY)
        let candidates = groups.filter { $0.frame.intersects(footprint) }.flatMap { group in
            group.tiles.compactMap { tile -> (Self, BoardPlacement<BoardTile>, CGFloat)? in
                guard tile.id != id, tile.item.folder == nil else { return nil }
                let bounds = group.frame(for: tile)
                guard footprint.width > bounds.width || footprint.height > bounds.height else { return nil }
                let x = abs(center.x - bounds.midX) / bounds.width
                let y = abs(center.y - bounds.midY) / bounds.height
                let overlap = bounds.intersection(footprint)
                // A larger tile can cover a small icon even when its center sits below the icon's row.
                guard x <= 0.40, y <= 0.72, overlap.width >= bounds.width * 0.70,
                      overlap.height >= bounds.height * 0.65 else { return nil }
                return (group, tile, x * x + y * y)
            }
        }
        return candidates.min { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }

    @MainActor
    init(group: TileGroup, tileGap: Int, tileSide: CGFloat = Self.defaultTileSide, autoAlignApps: Bool = true,
         tiles: [BoardPlacement<BoardTile>]? = nil) {
        self.group = group
        self.tileGap = tileGap
        self.tileSide = tileSide
        self.autoAlignApps = autoAlignApps
        self.tiles = tiles ?? TileBoard.tiles(in: group, autoAlignApps: autoAlignApps)
        let rows = max(1, self.tiles.map { $0.cell.y + $0.height }.max() ?? 0) + (group.manual ? 1 : 0)
        let pitch = tileSide + CGFloat(tileGap)
        frame = CGRect(x: 0, y: 0, width: CGFloat(group.width) * pitch - CGFloat(tileGap),
                       height: Self.titleHeight + CGFloat(rows) * pitch - CGFloat(tileGap))
    }
}

private extension CGRect {
    func overlaps(_ other: CGRect) -> Bool {
        let overlap = intersection(other)
        return !overlap.isNull && overlap.width > 0 && overlap.height > 0
    }
}


struct BoardWidthFit {
    let scale: CGFloat
    let canvasWidth: CGFloat

    init(viewportWidth: CGFloat, contentWidth: CGFloat) {
        let width = max(1, viewportWidth)
        canvasWidth = max(width, contentWidth)
        scale = width / canvasWidth
    }

    func canvasOffset(_ offset: CGFloat) -> CGFloat { offset / scale }
}

struct TileResizeFootprint: Equatable {
    let cell: TileCell
    let span: TileSpan

    init(frame: CGRect, pitch: CGFloat, gap: CGFloat) {
        // The gaps do not belong to either adjacent tile.
        let x = Int(floor((frame.minX + gap) / pitch))
        let y = Int(floor((frame.minY + gap) / pitch))
        cell = TileCell(x: x, y: y)
        span = TileSpan(columns: max(1, Int(ceil(frame.maxX / pitch)) - x),
                        rows: max(1, Int(ceil(frame.maxY / pitch)) - y))
    }
}

struct FolderResizeGeometry {
    let original: CGSize
    let pitch: CGFloat
    let gap: CGFloat
    let limit: Int
    // Negative directions move the leading or top edge, positive the trailing or bottom edge.
    let horizontal: CGFloat
    let vertical: CGFloat
    var rowLimit: Int? = nil

    func frame(for translation: CGSize) -> CGRect {
        let minimum = pitch - gap
        let width = min(CGFloat(limit) * pitch - gap, max(minimum, original.width + horizontal * translation.width))
        let height = min(CGFloat(rowLimit ?? limit) * pitch - gap, max(minimum, original.height + vertical * translation.height))
        return CGRect(x: horizontal < 0 ? original.width - width : 0,
                      y: vertical < 0 ? original.height - height : 0,
                      width: width, height: height)
    }

    func attractedFrame(_ frame: CGRect) -> CGRect {
        let span = span(for: frame.size)
        func pull(_ length: CGFloat, cells: Int, direction: CGFloat) -> CGFloat {
            guard direction != 0 else { return length }
            let delta = CGFloat(cells) * pitch - gap - length
            return length + delta * max(0, 1 - abs(delta) / (pitch * 0.30)) * 0.35
        }
        let width = pull(frame.width, cells: span.columns, direction: horizontal)
        let height = pull(frame.height, cells: span.rows, direction: vertical)
        return CGRect(x: horizontal < 0 ? original.width - width : frame.minX,
                      y: vertical < 0 ? original.height - height : frame.minY, width: width, height: height)
    }

    func span(for size: CGSize) -> TileSpan {
        TileSpan(columns: Int(((size.width + gap) / pitch).rounded()),
                 rows: Int(((size.height + gap) / pitch).rounded()))
    }

    func snappedFrame(_ frame: CGRect) -> CGRect {
        let span = span(for: frame.size)
        let width = CGFloat(span.columns) * pitch - gap
        let height = CGFloat(span.rows) * pitch - gap
        return CGRect(x: horizontal < 0 ? original.width - width : 0,
                      y: vertical < 0 ? original.height - height : 0, width: width, height: height)
    }
}

struct TileArtworkFit {
    let frame: CGRect

    init(size: CGSize, proportion: CGFloat, captionHeight: CGFloat = 0, trailingCaptionWidth: CGFloat = 0) {
        let width = max(0, size.width - trailingCaptionWidth)
        let height = max(0, size.height - captionHeight)
        let side = min(width, height) * min(1, max(0, proportion))
        frame = CGRect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side)
    }
}
