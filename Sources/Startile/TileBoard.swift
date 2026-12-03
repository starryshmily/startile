import Foundation
import Observation

struct TileCell: Codable, Hashable {
    var x = 0
    var y = 0
}

enum TileInsertion: Equatable {
    case before(String)
    case end
}

struct TileSelection: Hashable {
    let groupID: UUID?
    let id: String
    var folderID: String? = nil
}

enum TileSize: String, Codable, CaseIterable {
    case small, medium, large, wide
    var width: Int { self == .small ? 1 : self == .wide ? 4 : 2 }
    var height: Int { self == .small ? 1 : 2 }
    var title: String {
        switch self {
        case .small: "小磁贴"
        case .medium: "中磁贴"
        case .large: "大磁贴（2 × 2）"
        case .wide: "宽磁贴"
        }
    }
}

struct TileFolder: Codable, Equatable {
    var name = "新文件夹"
    var apps: [String] = []
}

struct TileSpan: Codable, Equatable {
    var columns: Int
    var rows: Int
}

struct BoardTile: Codable, Identifiable, Equatable {
    var id: String
    var size: TileSize = .medium
    var position: TileCell?
    var folder: TileFolder?
    var folderSpan: TileSpan?
    var folderGridPosition: TileCell?
    var freeGridPosition: TileCell?

    var columns: Int { folder != nil ? folderSpan?.columns ?? size.width : size.width }
    var rows: Int { folder != nil ? folderSpan?.rows ?? size.height : size.height }
}

struct TileGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var hidesLabel: Bool?
    var width = 6
    var manual = false
    var position: TileCell?
    var origin: TileCell?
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
    private var layout: Layout {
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
    private static let key = "startile.tileBoard"
    @ObservationIgnored private var undoHistory: [Layout] = []
    @ObservationIgnored private var tracksUndo = true
    @ObservationIgnored private var placementCache: [UUID: (options: BoardOptions, placements: [GroupPlacement])] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var stored = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Layout.self, from: $0) } ?? Layout()
        Self.migrateGroupArrangement(in: &stored)
        layout = stored
    }

    var manual: Bool { layout.manual }
    var groups: [TileGroup] { layout.groups }

    var pageIndex: Int { layout.index }
    var pageCount: Int { layout.pages.count }
    var pageID: UUID { layout.pages[pageIndex].id }
    var locked: Bool { layout.pages[pageIndex].locked }
    var canAddPage: Bool { pageCount < 20 }
    var autoAlignApps: Bool { layout.pages[pageIndex].autoAlignApps }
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
                    tile.folderGridPosition = nil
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
        next.groups.append(TileGroup(name: String(name.prefix(200)), tiles: Array(tiles.prefix(250))))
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
        next.groups.insert(TileGroup(name: folder.name, tiles: folder.apps.map { BoardTile(id: $0) }), at: index + 1)
        layout = next
    }

    func isPageLocked(_ index: Int) -> Bool {
        layout.pages.indices.contains(index) && layout.pages[index].locked
    }

    @discardableResult
    func moveTile(_ id: String, from groupID: UUID, toPage index: Int) -> Bool {
        guard !locked, index != pageIndex, layout.pages.indices.contains(index), !isPageLocked(index),
              let source = groups.firstIndex(where: { $0.id == groupID }),
              let original = groups[source].tiles.first(where: { $0.id == id }) else { return false }
        let name = groups[source].name
        var next = layout
        var moved = original
        moved.position = nil
        moved.freeGridPosition = nil
        moved.folderGridPosition = nil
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
        let autoAlignApps = self.autoAlignApps
        updateGroup(groupID) { group in
            guard let index = group.tiles.firstIndex(where: { $0.id == id && $0.folder != nil }) else { return }
            var folder = group.tiles[index]
            let columns = min(group.width, max(1, span.columns))
            let rows = min(group.width, max(1, span.rows))
            folder.folderSpan = TileSpan(columns: columns, rows: rows)
            if group.manual || !autoAlignApps,
               let position = Self.tiles(in: group, autoAlignApps: autoAlignApps).first(where: { $0.id == id })?.cell {
                let desired = anchor ?? position
                let cell = TileCell(x: min(max(0, desired.x), group.width - columns), y: max(0, desired.y))
                if group.manual { folder.position = cell }
                else { folder.freeGridPosition = cell }
                group.tiles.remove(at: index)
                group.tiles.insert(folder, at: 0)
            } else {
                group.tiles[index] = folder
            }
        }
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
        if manual {
            let current = placements(options: options)
            guard let a = current.first(where: { $0.id == source }), let b = current.first(where: { $0.id == target }) else { return nil }
            next[from].origin = TileCell(x: Int(b.frame.minX), y: Int(b.frame.minY))
            next[to].origin = TileCell(x: Int(a.frame.minX), y: Int(a.frame.minY))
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
        guard enabled else { return }
        let origins = Dictionary(uniqueKeysWithValues: placements.map {
            ($0.id, TileCell(x: Int($0.frame.minX), y: Int($0.frame.minY)))
        })
        for index in layout.groups.indices {
            layout.groups[index].origin = origins[layout.groups[index].id]
            layout.groups[index].position = nil
        }
    }

    func updateGroup(_ id: UUID, _ change: (inout TileGroup) -> Void) {
        guard !locked, let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&layout.groups[index])
    }

    @discardableResult
    func moveGroup(_ id: UUID, to location: CGPoint, over pointer: CGPoint? = nil, placements: [GroupPlacement]) -> Bool {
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

        let origin = TileCell(x: min(12_000, max(0, Int(location.x.rounded()))),
                              y: min(48_000, max(0, Int(location.y.rounded()))))
        let frame = CGRect(x: CGFloat(origin.x), y: CGFloat(origin.y), width: source.frame.width, height: source.frame.height)
        guard !placements.contains(where: { $0.id != id && $0.frame.overlaps(frame) }) else { return false }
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
                                 freeGridPosition: tile.freeGridPosition ?? tile.folderGridPosition)
            }
        }
        return (next, lifted)
    }

    private func layoutPlacingBatch(_ selection: [TileSelection], in destination: UUID, at cell: TileCell?,
                                    insertion: TileInsertion) -> Layout? {
        guard let index = groups.firstIndex(where: { $0.id == destination }),
              var (next, lifted) = lifting(selection) else { return nil }
        let original = groups[index]
        var group = next.groups[index]
        if !autoAlignApps { Self.saveFreePositions(in: &group, autoAlignApps: false) }
        let ids = Set(lifted.map(\.id))
        group.tiles.removeAll { ids.contains($0.id) }
        guard group.tiles.count + lifted.count <= 250 else { return nil }
        for index in lifted.indices {
            lifted[index].position = nil
            lifted[index].freeGridPosition = nil
            lifted[index].folderGridPosition = nil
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
        } else if let cell, group.manual || !autoAlignApps {
            var occupied = Self.tiles(in: group, autoAlignApps: autoAlignApps)
            var nextSlot = max(0, cell.y) * group.width + min(group.width - 1, max(0, cell.x))
            for var tile in lifted {
                let width = min(group.width, tile.columns), height = min(group.width, tile.rows)
                guard let placement = Self.firstSlot(for: tile, width: width, height: height, startingAt: nextSlot,
                                                     columns: group.width, occupied: occupied) else { return nil }
                if group.manual { tile.position = placement.cell }
                else { tile.freeGridPosition = placement.cell }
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
        guard !selection.isEmpty, let index = groups.firstIndex(where: { $0.id == destination.groupID }),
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
        guard !locked, let destinationIndex = groups.firstIndex(where: { $0.id == destination }) else { return nil }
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
        tile.folderGridPosition = nil
        tile.freeGridPosition = nil
        let occupied = cell == nil ? [] : Self.tiles(in: group, autoAlignApps: autoAlignApps).filter { $0.id != id }
        group.tiles.removeAll { $0.id == id }
        if group.manual || !autoAlignApps, case let .before(anchor) = insertion {
            guard let reordered = Self.inserting([tile], before: anchor, in: next.groups[destinationIndex],
                                                 autoAlignApps: autoAlignApps) else { return nil }
            group.tiles = reordered
        } else {
            if let cell, group.manual || !autoAlignApps || tile.folder != nil {
                let width = min(tile.columns, group.width)
                let pos = TileCell(x: min(max(0, cell.x), group.width - width), y: min(1_000, max(0, cell.y)))
                let height = min(tile.rows, group.width)
                guard !occupied.contains(where: { $0.intersects(pos, width: width, height: height) }) else { return nil }
                if group.manual { tile.position = pos }
                else if !autoAlignApps { tile.freeGridPosition = pos }
                else { tile.folderGridPosition = pos }
            }
            let insertAt: Int
            if !group.manual, case let .before(anchor) = insertion {
                insertAt = group.tiles.firstIndex { $0.id == anchor } ?? group.tiles.endIndex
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
            let width = min(columns, item.columns)
            let height = min(item.rows, columns)
            guard let position = firstSlot(for: item, width: width, height: height, startingAt: max(nextSlot, originalSlot),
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
        guard !locked, let destination = groups.firstIndex(where: { $0.id == groupID }),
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
        guard !locked, appID != targetID,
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
                               freeGridPosition: target.freeGridPosition)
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
                                              freeGridPosition: old.freeGridPosition ?? old.folderGridPosition)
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

    func id(forPage index: Int) -> UUID { layout.pages[index].id }

    func placements(forPage index: Int, options: BoardOptions) -> [GroupPlacement] {
        let page = layout.pages[index]
        if let cached = placementCache[page.id], cached.options == options { return cached.placements }
        let placed = Self.makePlacements(groups: page.groups, manual: page.manual, autoAlignApps: page.autoAlignApps, options: options)
        placementCache[page.id] = (options, placed)
        return placed
    }

    private static func makePlacements(groups: [TileGroup], manual: Bool, autoAlignApps: Bool, options: BoardOptions) -> [GroupPlacement] {
        let sized = groups.map { GroupPlacement(group: $0, tileGap: options.tileGap, tileSide: CGFloat(options.tileSize), autoAlignApps: autoAlignApps) }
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
        var x: CGFloat = 0
        var y = (placed.map(\.frame.maxY).max() ?? -CGFloat(options.groupGap)) + CGFloat(options.groupGap)
        var rowHeight: CGFloat = 0
        for (index, var item) in pending.enumerated() {
            if index > 0, index % options.columns == 0 {
                x = 0
                y += rowHeight + CGFloat(options.groupGap)
                rowHeight = 0
            }
            item.frame.origin = CGPoint(x: x, y: y)
            placed.append(item)
            x += item.frame.width + CGFloat(options.groupGap)
            rowHeight = max(rowHeight, item.frame.height)
        }
        return placed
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
                      && Self.valid(group.position, x: 214, y: 857)
                      && group.tiles.allSatisfy { tile in
                          Self.validAppID(tile.id) && Self.valid(tile.position, x: 14, y: 1_000)
                              && Self.valid(tile.folderGridPosition, x: 14, y: 1_000)
                              && Self.valid(tile.freeGridPosition, x: 14, y: 1_000)
                              && (tile.folderGridPosition == nil || tile.folder != nil)
                              && (tile.folderSpan.map { (1...14).contains($0.columns) && (1...14).contains($0.rows) && tile.folder != nil } ?? true)
                              && (tile.folder.map { folder in
                                  tile.id.hasPrefix("startile.folder.") && folder.name.count <= 200
                                      && folder.apps.count <= 250 && Set(folder.apps).count == folder.apps.count
                                      && folder.apps.allSatisfy(Self.validAppID)
                              } ?? true)
                      }
              }) else { throw ImportError.invalid }
        var next = backup.layout
        Self.migrateGroupArrangement(in: &next)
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

    static func tiles(in group: TileGroup, autoAlignApps: Bool = true) -> [BoardPlacement<BoardTile>] {
        pack(group.tiles, columns: group.width, keepOrder: !group.manual, desired: { tile in
            if group.manual { return tile.position }
            return autoAlignApps ? tile.folderGridPosition : tile.freeGridPosition ?? tile.folderGridPosition
        }, size: { (min($0.columns, group.width), min($0.rows, group.width)) })
    }

    /// Reserve valid explicit positions before filling unassigned or overlapping cells.
    private static func pack<Item: Identifiable>(_ items: [Item], columns: Int, keepOrder: Bool,
                                                 desired: (Item) -> TileCell?,
                                                 size: (Item) -> (Int, Int)) -> [BoardPlacement<Item>] {
        var result: [BoardPlacement<Item>] = []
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
        for item in overflow {
            let (width, height) = size(item)
            var slot = keepOrder ? nextSlot : 0
            while true {
                let cell = TileCell(x: slot % columns, y: slot / columns)
                if cell.x + width <= columns, !result.contains(where: { $0.intersects(cell, width: width, height: height) }) {
                    result.append(BoardPlacement(item: item, cell: cell, width: width, height: height))
                    nextSlot = slot + 1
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

    var savedTileSize: Int? = nil
    var savedIconRatio: Int? = nil
    var usesAppIconColor: Bool? = nil
    var customTileCornerRadius: Int? = nil
    var hidesAppTileNames: Bool? = nil
    var showsFolderTileNames: Bool? = nil
    var appTileNamesVisible: Bool {
        get { !(hidesAppTileNames ?? false) }
        set { hidesAppTileNames = newValue ? nil : true }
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
    var appIconColorEnabled: Bool {
        get { usesAppIconColor ?? false }
        set { usesAppIconColor = newValue ? true : nil }
    }

    var tileCornerRadius: Int {
        get { customTileCornerRadius ?? Int((CGFloat(tileSize) * 0.22).rounded()) }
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

    func insertion(at point: CGPoint, excluding id: String) -> TileInsertion {
        guard point.y >= frame.minY + Self.titleHeight else { return .end }
        let remaining = tiles.filter { $0.id != id }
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

    func nearestSlot(to point: CGPoint, size: TileSize, span: TileSpan? = nil, excluding id: String? = nil) -> TileCell {
        let width = min(span?.columns ?? size.width, group.width)
        let height = min(span?.rows ?? size.height, group.width)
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

    func tileForMerge(at point: CGPoint) -> BoardPlacement<BoardTile>? {
        tiles.first { tile in
            let bounds = frame(for: tile)
            // Existing folders accept drops nearer their edges. Insertion seams still take precedence.
            let margin: CGFloat = tile.item.folder == nil ? 0.16 : 0.06
            return bounds.insetBy(dx: bounds.width * margin, dy: bounds.height * margin).contains(point)
        }
    }

    @MainActor
    init(group: TileGroup, tileGap: Int, tileSide: CGFloat = Self.defaultTileSide, autoAlignApps: Bool = true) {
        self.group = group
        self.tileGap = tileGap
        self.tileSide = tileSide
        self.autoAlignApps = autoAlignApps
        tiles = TileBoard.tiles(in: group, autoAlignApps: autoAlignApps)
        let rows = max(1, tiles.map { $0.cell.y + $0.height }.max() ?? 0) + (group.manual ? 1 : 0)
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

struct FolderResizeGeometry {
    let original: CGSize
    let pitch: CGFloat
    let gap: CGFloat
    let limit: Int
    // Negative directions move the leading or top edge, positive the trailing or bottom edge.
    let horizontal: CGFloat
    let vertical: CGFloat

    func frame(for translation: CGSize) -> CGRect {
        let minimum = pitch - gap
        let maximum = CGFloat(limit) * pitch - gap
        let width = min(maximum, max(minimum, original.width + horizontal * translation.width))
        let height = min(maximum, max(minimum, original.height + vertical * translation.height))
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
}
