import Foundation
import Testing
@testable import Startile

@MainActor
struct TileBoardTests {
    @Test func groupNamesAreUniquePerPageUnlessAllowed() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(name: "Design")
        board.addGroup(name: "设计")
        let group = board.groups[1].id
        #expect(throws: (any Error).self) { try board.renameGroup(group, to: "  design  ") }
        #expect(board.groups[1].name == "设计")
        board.addGroup(name: "Design 2")

        board.allowsDuplicateGroupNames = true
        try board.renameGroup(group, to: "Design")
        #expect(board.groups.map(\.name) == ["Design", "Design", "Design 2"])
        board.allowsDuplicateGroupNames = false
        #expect(board.groups.map(\.name) == ["Design", "Design 3", "Design 2"])
        #expect(board.undoLayout())
        #expect(Set(board.groups.map(\.name)).count == board.groups.count)

        board.addPage()
        board.addGroup(name: "其他")
        try board.renameGroup(board.groups[0].id, to: "Design")
        board.addGroup(name: "Design")
        #expect(board.groups.map(\.name) == ["Design", "Design 2"])
    }

    @Test func batchPreviewMatchesCommitAndUndoRestoresBothGroups() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let folder = BoardTile(id: "startile.folder.batch", folder: TileFolder(apps: ["inside-a", "inside-b"]),
                               folderSpan: TileSpan(columns: 3, rows: 2))
        board.addGroup(name: "源", tiles: [BoardTile(id: "app", size: .small), folder])
        board.addGroup(name: "目标", tiles: [BoardTile(id: "anchor", size: .small)])
        let source = board.groups[0].id, destination = board.groups[1].id
        let selection = [TileSelection(groupID: source, id: "app"), TileSelection(groupID: source, id: folder.id)]
        let options = BoardOptions()
        let original = board.groups
        let preview = try #require(board.previewBatch(selection, in: destination, at: nil,
                                                       insertion: .before("anchor"), options: options))
        #expect(board.groups == original)
        #expect(board.placeBatch(selection, in: destination, at: nil, insertion: .before("anchor")))
        #expect(board.groups[0].tiles.isEmpty)
        #expect(board.groups[1].tiles.map(\.id) == ["app", folder.id, "anchor"])
        #expect(board.groups[1].tiles[1].folderSpan == folder.folderSpan)
        #expect(board.placements(options: options).map { $0.tiles.map(\.cell) } == preview.map { $0.tiles.map(\.cell) })
        #expect(board.undoLayout())
        #expect(board.groups == original)
    }

    @Test func batchFreeDropKeepsOtherTilesInPlaceAndCanUndoFolderMoves() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let oldFolder = BoardTile(id: "startile.folder.source", folder: TileFolder(apps: ["one", "two", "remaining"]))
        let newFolder = BoardTile(id: "startile.folder.target", folder: TileFolder(apps: ["a", "anchor"]))
        board.addGroup(tiles: [oldFolder, newFolder, BoardTile(id: "stay", size: .small)])
        board.setAutoAlignApps(false)
        let group = board.groups[0].id
        let selection = ["one", "two"].map { TileSelection(groupID: group, id: $0, folderID: oldFolder.id) }
        let target = TileSelection(groupID: group, id: newFolder.id)
        let original = board.groups
        #expect(board.placeBatchInFolder(selection, in: target, insertion: .before("anchor")) == newFolder.id)
        #expect(board.tile(for: target)?.folder?.apps == ["a", "one", "two", "anchor"])
        #expect(board.groups[0].tiles.contains { $0.id == "remaining" && $0.folder == nil })
        #expect(board.undoLayout())
        #expect(board.groups == original)
        let stayCell = board.placements(options: BoardOptions())[0].tiles.first { $0.id == "stay" }?.cell
        #expect(board.placeBatch(selection, in: group, at: TileCell(x: 1, y: 4), insertion: .end))
        let tiles = board.placements(options: BoardOptions())[0].tiles
        #expect(tiles.first { $0.id == "one" }?.cell == TileCell(x: 1, y: 4))
        #expect(tiles.first { $0.id == "stay" }?.cell == stayCell)
        board.toggleLock()
        #expect(!board.undoLayout())
        board.toggleLock()
        #expect(board.undoLayout())
        #expect(board.groups == original)
    }

    @Test func movingAdjacentGroupsChangesAutomaticOrder() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        board.addGroup()
        let first = board.groups[0].id
        let second = board.groups[1].id

        let options = BoardOptions()
        let before = board.placements(options: options)
        #expect(board.moveGroup(first, to: try #require(before.last?.frame.origin), placements: before))
        #expect(board.groups.map(\.id) == [second, first])
        #expect(board.placements(options: options).last?.frame.origin == before.last?.frame.origin)
    }

    @Test func manualPositionsPersistAndOverlappingDropsDoNotRemoveSource() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        board.addGroup()
        let source = board.groups[0].id
        let destination = board.groups[1].id
        #expect(board.placeTile("one", in: source))
        #expect(board.placeTile("two", in: destination))
        board.setAutoAlignApps(false)

        #expect(!board.placeTile("one", from: source, in: destination, at: TileCell()))
        #expect(board.groups[0].tiles.map(\.id) == ["one"])
        let tileCell = TileCell(x: 3, y: 2)
        #expect(board.placeTile("one", from: source, in: destination, at: tileCell))
        #expect(board.groups[0].tiles.isEmpty)

        let options = BoardOptions()
        board.setManual(true, placements: board.placements(options: options))
        let groupPoint = CGPoint(x: 41, y: 239)
        let placements = board.placements(options: options)
        let originalX = try #require(placements.last?.frame.minX)
        #expect(board.moveGroup(destination, to: groupPoint, placements: placements))
        let restored = TileBoard(defaults: defaults)
        #expect(restored.placements(options: options).last?.frame.origin == CGPoint(x: originalX, y: groupPoint.y))
        #expect(restored.placements(options: options).last?.tiles.first { $0.id == "one" }?.cell == tileCell)

        restored.setAutoAlignApps(true)
        #expect(TileBoard.tiles(in: restored.groups[1]).first { $0.id == "one" }?.cell == TileCell(x: 2))
    }

    @Test func previousManualGroupsKeepTheirLayoutUntilPageAutoArrangementIsEnabled() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manualID = UUID()
        let autoID = UUID()
        let legacy = """
        {"initialized":true,"pages":[{"id":"\(UUID())","manual":false,"locked":false,"groups":[
          {"id":"\(manualID)","name":"手动组","width":4,"manual":true,"tiles":[
            {"id":"manual-tile","size":"small","position":{"x":3,"y":2}}]},
          {"id":"\(autoID)","name":"自动组","width":4,"manual":false,"tiles":[
            {"id":"first","size":"small"},{"id":"second","size":"small"}]}
        ]}]}
        """
        defaults.set(Data(legacy.utf8), forKey: "startile.tileBoard")
        let board = TileBoard(defaults: defaults)
        let options = BoardOptions()
        #expect(!board.autoAlignApps)
        #expect(board.placements(options: options)[0].tiles.first?.cell == TileCell(x: 3))
        #expect(board.placements(options: options)[1].tiles.last?.cell == TileCell(x: 1))
        #expect(board.placeTile("first", from: autoID, in: autoID, insertion: .before("second")))
        #expect(board.placements(options: options)[1].tiles.first?.cell == TileCell(x: 1))
        board.setAutoAlignApps(true)
        #expect(board.placements(options: options).allSatisfy { !$0.usesFreePlacement })
        #expect(board.placements(options: options)[0].tiles.first?.cell == TileCell())
        #expect(TileBoard(defaults: defaults).autoAlignApps)
    }

    @Test func deletingOnlyGroupLabelPreservesTileFramesAndStillAllowsMovingTiles() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(name: "工具", tiles: [BoardTile(id: "one"), BoardTile(id: "two")])
        board.addGroup(name: "其他")
        let options = BoardOptions()
        let before = try #require(board.placements(options: options).first)
        board.removeGroupLabel(before.id)
        let restored = TileBoard(defaults: defaults)
        let after = try #require(restored.placements(options: options).first)
        #expect(after.group.hidesLabel == true)
        #expect(after.tiles.map { after.frame(for: $0) } == before.tiles.map { before.frame(for: $0) })
        let destination = restored.groups[1].id
        #expect(restored.placeTile("one", from: after.id, in: destination))
        restored.removeGroup(after.id)
        #expect(restored.groups.flatMap(\.tiles).map(\.id) == ["one"])
    }
}

extension TileBoardTests {
    @Test func automaticColumnsAndGapUseOnlyOccupiedWidth() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        for _ in 0..<4 { board.addGroup() }
        let options = BoardOptions(columns: 3, groupGap: 31, tileGap: 7)
        let placed = board.placements(options: options)
        #expect(placed.filter { $0.frame.minY == 0 }.count == 3)
        #expect(placed[1].frame.minX == placed[0].frame.maxX + 31)
        #expect(placed[2].frame.minX == placed[1].frame.maxX + 31)
        #expect(placed[3].frame.minX == 0)
        #expect(placed[3].frame.minY == placed[0].frame.maxY + 31)
        #expect(board.placements(options: BoardOptions(columns: 8)).filter { $0.frame.minY == 0 }.count == 4)
    }

    @Test func legacyGridPositionsAndCurrentBackupRoundTrip() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let legacy = """
        {"initialized":true,"manual":true,"groups":[{"id":"\(id.uuidString)","name":"工具",
        "manual":true,"width":5,"spacing":3,"position":{"x":2,"y":4},"tiles":[{"id":"com.example.app","size":"small","position":{"x":1,"y":0}}]}]}
        """
        defaults.set(Data(legacy.utf8), forKey: "startile.tileBoard")
        let board = TileBoard(defaults: defaults)
        let options = BoardOptions(columns: 4, groupGap: 38, tileGap: 15, sidebarVisible: false)
        #expect(board.groups.first?.id == id)
        #expect(board.placements(options: options).first?.frame.origin == CGPoint(x: 112, y: 224))
        let file = try board.exportLayout(options: options)
        let data = try #require(String(data: file, encoding: .utf8))
        board.removeGroup(id)
        #expect(try board.importLayout(file) == options)
        #expect(board.placements(options: options).first?.tileGap == options.tileGap)
        let invalid = data.replacingOccurrences(of: "\"columns\" : 4", with: "\"columns\" : 99")
        #expect(throws: (any Error).self) { try board.importLayout(Data(invalid.utf8)) }
        #expect(board.groups.first?.id == id)
    }

    @Test func gapDropInsertsAndKeepsAutomaticPacking() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        let groupID = try #require(board.groups.first?.id)
        for id in ["a", "b", "c", "d"] { #expect(board.placeTile(id, in: groupID)) }
        let options = BoardOptions(tileGap: 10)
        let original = try #require(board.placements(options: options).first)
        let a = original.frame(for: original.tiles[0])
        let b = original.frame(for: original.tiles[1])
        let slot = original.insertion(at: CGPoint(x: (a.maxX + b.minX) / 2, y: a.midY), excluding: "d")
        #expect(slot == .before("b"))

        #expect(board.placeTile("d", from: groupID, in: groupID, insertion: slot))
        let updated = try #require(board.placements(options: options).first)
        #expect(!updated.group.manual)
        #expect(updated.tiles.map(\.id) == ["a", "d", "b", "c"])
        #expect(updated.tiles[1].cell == original.tiles[1].cell)
        #expect(updated.tiles[2].cell == original.tiles[2].cell)
        let afterLast = CGPoint(x: updated.frame.maxX + 5, y: updated.frame.maxY - 2)
        #expect(updated.insertion(at: afterLast, excluding: "a") == .end)
    }

    @Test func automaticLayoutPacksLargerTilesFirstAndBackfillsGapsInEqualSizeOrder() {
        let group = TileGroup(name: "测试", width: 4, tiles: [
            BoardTile(id: "small-first", size: .small),
            BoardTile(id: "large", tileSpan: TileSpan(columns: 3, rows: 2)),
            BoardTile(id: "medium"),
            BoardTile(id: "small-second", size: .small),
            BoardTile(id: "small-third", size: .small)
        ])
        let placement = GroupPlacement(group: group, tileGap: 8)
        #expect(placement.tiles.map(\.id) == ["large", "medium", "small-first", "small-second", "small-third"])
        #expect(placement.tiles.map(\.cell) == [
            TileCell(), TileCell(y: 2), TileCell(x: 3), TileCell(x: 3, y: 1), TileCell(x: 2, y: 2)
        ])
    }

    @Test func compactGroupsFollowTheirOwnColumnHeights() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(name: "工具", tiles: [BoardTile(id: "printer")])
        board.addGroup(name: "Tall", tiles: [BoardTile(id: "tall", tileSpan: TileSpan(columns: 4, rows: 4))])
        board.addGroup(name: "照片与视频")
        board.addGroup(name: "Under Tall")
        let options = BoardOptions(columns: 2, groupGap: 24)
        let groups = board.placements(options: options)
        #expect(groups[2].frame.minY == groups[0].frame.maxY + 24)
        #expect(groups[3].frame.minY == groups[1].frame.maxY + 24)
        #expect(groups[2].frame.minY < groups[3].frame.minY)
    }

    @Test func compactingManualGroupsOnlyMovesThemVertically() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        for name in ["Left top", "Right top", "Left bottom", "Right bottom"] { board.addGroup(name: name) }
        let options = BoardOptions(columns: 2, groupGap: 24)
        board.setManual(true, placements: board.placements(options: options))
        let groups = board.placements(options: options)
        let lowerLeft = groups[2]
        let lowerRight = groups[3]
        #expect(board.moveGroup(lowerLeft.id, to: CGPoint(x: lowerRight.frame.minX, y: 500),
                                placements: groups))
        let before = board.placements(options: options)
        board.setManual(false, placements: before)
        let after = TileBoard(defaults: defaults).placements(options: options)
        #expect(after.map(\.frame.minX) == before.map(\.frame.minX))
        #expect(after[2].frame.minY < before[2].frame.minY)
        #expect(after[2].frame.minY == after[0].frame.maxY + 24)
        #expect(after[3].frame.minY == after[1].frame.maxY + 24)
    }

}

extension TileBoardTests {
    @Test func foldersMoveAppPinsAtomicallyAndRoundTrip() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        board.addGroup()
        let left = board.groups[0].id
        let right = board.groups[1].id
        #expect(board.placeTile("app.one", in: left))
        #expect(board.placeTile("app.two", in: right))
        let folder = try #require(board.addFolder(in: left, containing: "app.one"))
        board.renameFolder(folder, in: left, to: "设计")
        #expect(board.putInFolder("app.two", from: right, folderID: folder, in: left))
        #expect(board.groups[1].tiles.isEmpty)
        #expect(!board.putInFolder(folder, from: left, folderID: folder, in: left))

        let exported = try board.exportLayout(options: BoardOptions())
        board.dissolveFolder(folder, in: left)
        #expect(board.groups[0].tiles.map(\.id) == ["app.one", "app.two"])
        _ = try board.importLayout(exported)
        #expect(board.groups[0].tiles.first?.folder?.name == "设计")
        #expect(board.groups[0].tiles.first?.folder?.apps == ["app.one", "app.two"])

        board.takeOutOfFolder("app.one", folderID: folder, in: left)
        #expect(board.groups[0].tiles.first?.id == "app.two")
        #expect(board.groups[0].tiles.first?.folder == nil)
        #expect(board.groups[0].tiles.last?.id == "app.one")
    }

    @Test func wideRowsFitToViewportAndKeepDropCoordinates() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        for _ in 0..<8 { board.addGroup() }
        let groups = board.placements(options: BoardOptions(columns: 8, groupGap: 35, tileGap: 10))
        #expect(groups.allSatisfy { $0.frame.minY == 0 })
        let width = try #require(groups.last?.frame.maxX)
        let fit = BoardWidthFit(viewportWidth: 940, contentWidth: width)
        #expect(fit.scale < 1)
        #expect(abs(width * fit.scale - 940) < 0.01)
        #expect(abs(fit.canvasOffset(940) - width) < 0.01)
        #expect(BoardWidthFit(viewportWidth: 940, contentWidth: 600).scale == 1)
    }
}

extension TileBoardTests {
    @Test func appDropCreatesFolderAndDraggingOutCommitsOnlyOnValidDrop() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        board.addGroup()
        let first = board.groups[0].id
        let second = board.groups[1].id
        #expect(board.placeTile("app.source", in: first))
        #expect(board.placeTile("app.target", in: second))
        board.updateGroup(second) { group in
            group.manual = true
            group.tiles[0].size = .wide
            group.tiles[0].position = TileCell(x: 1, y: 3)
        }
        let folderID = try #require(board.mergeApps("app.source", from: first, onto: "app.target", in: second))
        #expect(board.groups[0].tiles.isEmpty)
        let merged = try #require(board.groups[1].tiles.first)
        #expect(merged.id == folderID)
        #expect(merged.position == TileCell(x: 1))
        #expect(merged.size == .wide)
        #expect(merged.folder?.apps == ["app.target", "app.source"])

        #expect(!board.placeTile("app.source", from: second, fromFolder: merged.id, in: second,
                                at: TileCell(x: 1)))
        #expect(board.groups[1].tiles.first?.folder?.apps.count == 2)
        #expect(board.placeTile("app.source", from: second, fromFolder: merged.id, in: first))
        #expect(board.groups[0].tiles.first?.id == "app.source")
        #expect(board.groups[1].tiles.first?.id == "app.target")
        #expect(board.groups[1].tiles.first?.folder == nil)
        #expect(board.groups[1].tiles.first?.position == TileCell(x: 1))
        #expect(board.groups[1].tiles.first?.size == .wide)
    }

    @Test func foldersAcceptDropsCloserToTheEdgeThanAppTiles() throws {
        let group = TileGroup(name: "拖放", width: 4, tiles: [
            BoardTile(id: "folder", folder: TileFolder()),
            BoardTile(id: "app")
        ])
        let placement = GroupPlacement(group: group, tileGap: 8)
        let folder = placement.frame(for: try #require(placement.tiles.first))
        let app = placement.frame(for: try #require(placement.tiles.last))
        #expect(placement.tileForMerge(at: CGPoint(x: folder.minX + 10, y: folder.midY), excluding: "other")?.id == "folder")
        #expect(placement.tileForMerge(at: CGPoint(x: app.minX + 10, y: app.midY), excluding: "other") == nil)
        #expect(placement.insertionSeam(at: CGPoint(x: folder.maxX + 4, y: folder.midY), excluding: "other") == "app")
    }

    @Test func mergeHitUsesTileCenterAndPlacementCacheFollowsChanges() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        let id = try #require(board.groups.first?.id)
        #expect(board.placeTile("app.target", in: id))
        let options = BoardOptions()
        let oldPlacement = try #require(board.placements(options: options).first)
        let tile = try #require(oldPlacement.tiles.first)
        let rect = oldPlacement.frame(for: tile)
        #expect(oldPlacement.tileForMerge(at: CGPoint(x: rect.midX, y: rect.midY), excluding: "other")?.id == tile.id)
        #expect(oldPlacement.tileForMerge(at: CGPoint(x: rect.minX + 2, y: rect.midY), excluding: "other") == nil)
        board.updateGroup(id) { $0.width = 9 }
        #expect(board.placements(options: options).first!.frame.width > oldPlacement.frame.width)
    }
}

extension TileBoardTests {
    @Test func releaseChoosesNearestFreeSlotFromTheCardCenter() throws {
        let group = TileGroup(name: "测试", width: 6, manual: true, tiles: [
            BoardTile(id: "existing", size: .medium, position: TileCell(x: 2)),
            BoardTile(id: "moving", size: .small, position: TileCell(x: 5))
        ])
        let placement = GroupPlacement(group: group, tileGap: 8)
        let desired = CGPoint(x: 120, y: GroupPlacement.titleHeight + 21)
        #expect(placement.nearestSlot(to: desired, size: .small, excluding: "moving") == TileCell(x: 1))
        let original = try #require(placement.tiles.first { $0.id == "moving" })
        let frame = placement.frame(for: original)
        #expect(placement.nearestSlot(to: CGPoint(x: frame.midX, y: frame.midY),
                                      size: .small, excluding: "moving") == original.cell)
    }
}

extension TileBoardTests {
    @Test func insertionInManualGroupMatchesRecordedMixedSizeLayout() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        let groupID = try #require(board.groups.first?.id)
        board.updateGroup(groupID) {
            $0.manual = true
            $0.tiles = [
                BoardTile(id: "calendar", size: .small, position: TileCell(x: 3)),
                BoardTile(id: "notes", size: .medium, position: TileCell()),
                BoardTile(id: "contacts", size: .small, position: TileCell(x: 4, y: 1)),
                BoardTile(id: "stickies", size: .medium, position: TileCell(x: 2, y: 1)),
                BoardTile(id: "color", size: .small, position: TileCell(x: 2))
            ]
        }

        let options = BoardOptions(columns: 2, tileGap: 8)
        let group = try #require(board.placements(options: options).first)
        let color = group.frame(for: try #require(group.tiles.first { $0.id == "color" }))
        let calendar = group.frame(for: try #require(group.tiles.first { $0.id == "calendar" }))
        let seam = try #require(group.insertionSeam(
            at: CGPoint(x: (color.maxX + calendar.minX) / 2, y: calendar.midY), excluding: "contacts"))
        #expect(seam == "calendar")
        #expect(board.placeTile("contacts", from: groupID, in: groupID, insertion: .before(seam)))

        let result = try #require(board.placements(options: options).first)
        let positions = Dictionary(uniqueKeysWithValues: result.tiles.map { ($0.id, $0.cell) })
        #expect(result.group.manual)
        #expect(positions["notes"] == TileCell())
        #expect(positions["color"] == TileCell(x: 2))
        #expect(positions["contacts"] == TileCell(x: 3))
        #expect(positions["calendar"] == TileCell(x: 4))
        #expect(positions["stickies"] == TileCell(x: 2, y: 1))
        #expect(result.insertionSeam(at: CGPoint(x: color.midX, y: color.midY), excluding: "contacts") == nil)
    }

    @Test func manualInsertionMovesDisplacedTilesToNextRow() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        let groupID = try #require(board.groups.first?.id)
        board.updateGroup(groupID) {
            $0.width = 2
            $0.manual = true
            $0.tiles = [
                BoardTile(id: "left", size: .small, position: TileCell()),
                BoardTile(id: "right", size: .small, position: TileCell(x: 1)),
                BoardTile(id: "moving", size: .small, position: TileCell(y: 1))
            ]
        }
        #expect(board.placeTile("moving", from: groupID, in: groupID, insertion: .before("right")))
        let result = try #require(board.groups.first)
        #expect(result.tiles.map(\.id) == ["left", "moving", "right"])
        #expect(result.tiles[1].position == TileCell(x: 1))
        #expect(result.tiles[2].position == TileCell(y: 1))
    }
}

extension TileBoardTests {
    @Test(arguments: [false, true])
    func previewIsNonPersistentAndExactlyMatchesCommittedPlacement(manual: Bool) throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup()
        board.addGroup()
        let id = try #require(board.groups.first?.id)
        board.updateGroup(id) {
            $0.manual = manual
            $0.tiles = [
                BoardTile(id: "a", size: .medium, position: TileCell(x: 0)),
                BoardTile(id: "b", size: .small, position: TileCell(x: 2)),
                BoardTile(id: "c", size: .small, position: TileCell(x: 3)),
                BoardTile(id: "moving", size: .small, position: TileCell(x: 4, y: 1))
            ]
        }
        let options = BoardOptions(columns: 1)
        let saved = defaults.data(forKey: "startile.tileBoard")
        let preview = try #require(board.previewInsertion("moving", from: id, fromFolder: nil, in: id,
                                                          insertion: .before("c"), options: options))
        #expect(defaults.data(forKey: "startile.tileBoard") == saved)
        #expect(board.groups[0].tiles.map(\.id) == ["a", "b", "c", "moving"])
        #expect(preview[0].tiles.map(\.id) == ["a", "b", "moving", "c"])
        #expect(board.placeTile("moving", from: id, in: id, insertion: .before("c")))
        let committed = board.placements(options: options)
        #expect(committed.map(\.frame) == preview.map(\.frame))
        #expect(committed[0].tiles.map(\.cell) == preview[0].tiles.map(\.cell))
        #expect(committed[0].tiles.map(\.id) == preview[0].tiles.map(\.id))
    }
}
