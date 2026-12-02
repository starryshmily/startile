import Foundation
import Testing
@testable import Startile

@MainActor
struct TileBoardTests {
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
        board.setManual(true, group: board.groups[1])

        #expect(!board.placeTile("one", from: source, in: destination, at: TileCell()))
        #expect(board.groups[0].tiles.map(\.id) == ["one"])
        let tileCell = TileCell(x: 3, y: 2)
        #expect(board.placeTile("one", from: source, in: destination, at: tileCell))
        #expect(board.groups[0].tiles.isEmpty)

        let options = BoardOptions()
        board.setManual(true, placements: board.placements(options: options))
        let groupPoint = CGPoint(x: 41, y: 239)
        #expect(board.moveGroup(destination, to: groupPoint, placements: board.placements(options: options)))
        let restored = TileBoard(defaults: defaults)
        #expect(restored.placements(options: options).last?.frame.origin == groupPoint)
        #expect(TileBoard.tiles(in: restored.groups[1]).first { $0.id == "one" }?.cell == tileCell)

        restored.setManual(false, group: restored.groups[1])
        #expect(TileBoard.tiles(in: restored.groups[1]).first { $0.id == "one" }?.cell == TileCell(x: 2))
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

    @Test func mixedSizeAutomaticLayoutKeepsReadingOrder() {
        let group = TileGroup(name: "测试", width: 4, tiles: [
            BoardTile(id: "first"),
            BoardTile(id: "wide", size: .wide),
            BoardTile(id: "last", size: .small)
        ])
        let placement = GroupPlacement(group: group, tileGap: 8)
        #expect(placement.tiles.map(\.id) == ["first", "wide", "last"])
        #expect(placement.tiles[2].cell.y >= placement.tiles[1].cell.y)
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
        #expect(merged.position == TileCell(x: 1, y: 3))
        #expect(merged.size == .wide)
        #expect(merged.folder?.apps == ["app.target", "app.source"])

        #expect(!board.placeTile("app.source", from: second, fromFolder: merged.id, in: second,
                                at: TileCell(x: 1, y: 3)))
        #expect(board.groups[1].tiles.first?.folder?.apps.count == 2)
        #expect(board.placeTile("app.source", from: second, fromFolder: merged.id, in: first))
        #expect(board.groups[0].tiles.first?.id == "app.source")
        #expect(board.groups[1].tiles.first?.id == "app.target")
        #expect(board.groups[1].tiles.first?.folder == nil)
        #expect(board.groups[1].tiles.first?.position == TileCell(x: 1, y: 3))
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
        #expect(placement.tileForMerge(at: CGPoint(x: folder.minX + 10, y: folder.midY))?.id == "folder")
        #expect(placement.tileForMerge(at: CGPoint(x: app.minX + 10, y: app.midY)) == nil)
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
        #expect(oldPlacement.tileForMerge(at: CGPoint(x: rect.midX, y: rect.midY))?.id == tile.id)
        #expect(oldPlacement.tileForMerge(at: CGPoint(x: rect.minX + 2, y: rect.midY)) == nil)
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
