import Foundation
import Testing
@testable import Startile

@MainActor
struct ExpandedTileTests {
    @Test func mixedTileSizesCanCreateAFolderInEitherDragDirection() throws {
        for (movingSize, targetSize) in [(TileSize.small, TileSize.medium), (.medium, .small)] {
            let suite = "StartileTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let board = TileBoard(defaults: defaults)
            board.addGroup(tiles: [BoardTile(id: "target", size: targetSize), BoardTile(id: "moving", size: movingSize)])
            let group = try #require(board.placements(options: BoardOptions()).first)
            let target = try #require(group.tiles.first { $0.id == "target" })
            let frame = group.frame(for: target)
            let center = CGPoint(x: frame.midX, y: frame.midY)
            let edge = CGPoint(x: frame.minX + 2, y: frame.midY)

            #expect(group.edgeInsertion(at: edge, size: movingSize, span: nil, excluding: "moving") != nil)
            #expect(group.tileForMerge(at: edge, excluding: "moving") == nil)
            #expect(group.tileForMerge(at: center, excluding: "target") == nil)
            let mergeTarget = try #require(group.tileForMerge(at: center, excluding: "moving"))
            let folder = try #require(board.mergeApps("moving", from: group.id, onto: mergeTarget.id, in: group.id))
            #expect(board.groups.first?.tiles.map(\.id) == [folder])
            #expect(board.groups.first?.tiles.first?.folder?.apps == ["target", "moving"])
        }
    }

    @Test func aLargeTileCanCoverASmallTargetAfterTheInsertionPreviewMovesIt() throws {
        let group = TileGroup(name: "工具", width: 6, tiles: [
            BoardTile(id: "moving", size: .medium),
            BoardTile(id: "target", size: .small),
            BoardTile(id: "neighbor", size: .small)
        ])
        let original = GroupPlacement(group: group, tileGap: 8)
        var target = try #require(original.tiles.first { $0.id == "target" })
        var neighbor = try #require(original.tiles.first { $0.id == "neighbor" })
        let moving = try #require(original.tiles.first { $0.id == "moving" })
        target.cell = TileCell(x: 4)
        neighbor.cell = TileCell(x: 5)
        let displayed = GroupPlacement(group: group, tileGap: 8, tiles: [moving, target, neighbor])
        let targetFrame = displayed.frame(for: target)
        let movingSize = displayed.frame(for: moving).size
        let centerY = targetFrame.midY + targetFrame.height * 0.57
        let pointer = CGPoint(x: targetFrame.midX + 8, y: centerY)
        let footprint = CGRect(x: targetFrame.midX - movingSize.width / 2,
                               y: centerY - movingSize.height / 2,
                               width: movingSize.width, height: movingSize.height)
        let seam = CGPoint(x: (targetFrame.maxX + displayed.frame(for: neighbor).minX) / 2, y: targetFrame.midY)

        #expect(!targetFrame.contains(pointer))
        #expect(GroupPlacement.appMergeTarget(at: pointer, footprint: footprint, in: [original], excluding: moving.id) == nil)
        #expect(GroupPlacement.appMergeTarget(at: pointer, footprint: footprint, in: [displayed],
                                              excluding: moving.id)?.1.id == target.id)
        #expect(GroupPlacement.appMergeTarget(at: seam, footprint: footprint, in: [displayed], excluding: moving.id) == nil)
        #expect(GroupPlacement.appMergeTarget(at: pointer, footprint: footprint.offsetBy(dx: targetFrame.width * 0.47, dy: 0),
                                              in: [displayed], excluding: moving.id) == nil)
        #expect(GroupPlacement.appMergeTarget(at: pointer, footprint: targetFrame, in: [displayed], excluding: moving.id) == nil)
    }

    @Test func insertionPreviewCannotStealAFirstColumnFolderTarget() {
        let target = BoardPlacement(item: BoardTile(id: "clash", size: .small), cell: TileCell(), width: 1, height: 1)
        let moving = BoardPlacement(item: BoardTile(id: "mydesk", size: .medium), cell: TileCell(x: 1), width: 2, height: 2)
        let neighbor = BoardPlacement(item: BoardTile(id: "chat", size: .small), cell: TileCell(x: 3), width: 1, height: 1)
        let group = TileGroup(name: "开发者工具", width: 6, tiles: [target.item, moving.item, neighbor.item])
        let original = GroupPlacement(group: group, tileGap: 8, tiles: [target, moving, neighbor])
        var shifted = target
        shifted.cell = TileCell(x: 2)
        var inserted = moving
        inserted.cell = TileCell()
        let displayed = GroupPlacement(group: group, tileGap: 8, tiles: [inserted, shifted, neighbor])
        let bounds = original.frame(for: target)
        let point = CGPoint(x: bounds.maxX + 8, y: bounds.midY)
        let footprint = CGRect(x: bounds.minX + 18, y: bounds.midY - 46, width: 92, height: 92)
        let leadingEdge = CGPoint(x: bounds.minX + 2, y: bounds.midY)
        let seam = CGPoint(x: displayed.frame(for: shifted).maxX + 4, y: bounds.midY)
        let chasingPointer = CGPoint(x: bounds.midX + 60, y: bounds.minY - 3)
        let originalReach = original.firstColumnMergeReach(for: target, draggedSize: footprint.size, displayed: nil)
        let displacedReach = original.firstColumnMergeReach(for: target, draggedSize: footprint.size, displayed: displayed)
        #expect(!originalReach.contains(chasingPointer))
        #expect(displacedReach.contains(chasingPointer))
        #expect(!displacedReach.contains(leadingEdge))
        #expect(original.allowsFirstColumnMerge(at: chasingPointer, onto: target.id, excluding: moving.id))

        #expect(original.requiresMergePause(for: target.id, draggedSize: footprint.size))
        #expect(!displayed.requiresMergePause(for: target.id, draggedSize: footprint.size))
        #expect(!original.requiresMergePause(for: target.id, draggedSize: bounds.size))
        let firstSlotCenter = CGPoint(x: bounds.minX + footprint.width / 2, y: original.frame(for: moving).midY)
        let swap = original.lateralInsertion(at: CGPoint(x: bounds.midX, y: bounds.midY),
                                             center: firstSlotCenter, excluding: moving.id)
        #expect(swap?.cell == TileCell())
        #expect(swap?.insertion == .lateral(target.id, yieldingAt: TileCell(x: 2)))
        #expect(GroupPlacement.appMergeTarget(at: point, footprint: footprint, in: [displayed], excluding: moving.id) == nil)
        let merge = GroupPlacement.appMergeTarget(at: point, footprint: footprint, in: [displayed],
                                                  beforeInsertion: [original], excluding: moving.id)
        #expect(merge?.1.id == target.id)
        #expect(merge.map { $0.0.frame(for: $0.1) } == bounds)
        #expect(GroupPlacement.appMergeTarget(at: leadingEdge, footprint: footprint, in: [displayed],
                                              beforeInsertion: [original], excluding: moving.id) == nil)
        #expect(GroupPlacement.appMergeTarget(at: seam, footprint: footprint, in: [displayed],
                                              beforeInsertion: [original], excluding: moving.id) == nil)
    }

    @Test func firstColumnMergeArmsWhileThePointerFollowsTheSameTarget() async throws {
        let drag = TileDragPreview()
        let target = TileDragPreview.FolderTarget(groupID: UUID(), tileID: "clash")
        drag.begin(at: .zero, sourceFrame: nil, icon: nil)
        drag.follow(CGPoint(x: 50, y: 20))
        drag.waitForAppMerge(target) { drag.appMergeTarget = target }
        #expect(drag.appMergeTarget == nil)
        drag.finish()
        try await Task.sleep(for: .milliseconds(370))
        #expect(drag.appMergeTarget == nil)

        drag.begin(at: .zero, sourceFrame: nil, icon: nil)
        drag.follow(CGPoint(x: 50, y: 20))
        var keptOriginalPause = false
        drag.waitForAppMerge(target) {
            keptOriginalPause = true
            drag.appMergeTarget = target
        }
        for x in stride(from: 60, through: 110, by: 10) where drag.appMergeTarget == nil {
            try await Task.sleep(for: .milliseconds(35))
            drag.follow(CGPoint(x: x, y: 20))
            drag.waitForAppMerge(target) { drag.appMergeTarget = target }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while drag.appMergeTarget == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(drag.appMergeTarget == target)
        #expect(keptOriginalPause)
        drag.finish()
        #expect(drag.appMergeTarget == nil)
    }

    @Test func customFolderSpanAndTileDetailsSurviveCrossPageMoveAndBackup() throws {
        let suite = "StartileTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: prefs)
        board.addGroup(name: "工具")
        let first = try #require(board.groups.first?.id)
        let folder = try #require(board.addFolder(in: first))
        board.resizeFolder(folder, in: first, span: TileSpan(columns: 1, rows: 3))
        let web = try #require(WebTile.id(for: "example.com"))
        #expect(board.putInFolder(web, folderID: folder, in: first))
        board.addPage()
        board.selectPage(0)
        #expect(board.moveTile(folder, from: first, toPage: 1))
        #expect(board.groups.first?.tiles.isEmpty == true)
        board.selectPage(1)
        let info = try #require(board.groups.first?.tiles.first)
        #expect(info.folderSpan == TileSpan(columns: 1, rows: 3))
        #expect(info.folder?.apps == [web])
        let data = try board.exportLayout(options: BoardOptions(), details: [web: TileDetails(name: "网页别名")])
        var details: [String: TileDetails] = [:]
        _ = try board.importLayout(data) { details = $0 }
        #expect(details[web]?.name == "网页别名")
        #expect(TileSize.large.width == 2 && TileSize.large.height == 2)
    }

    @Test func folderResizeFollowsPointerAndRoundsOnlyTheFinalSize() {
        let geometry = FolderResizeGeometry(original: CGSize(width: 92, height: 92), pitch: 50, gap: 8,
                                            limit: 3, horizontal: -1, vertical: 1)
        let live = geometry.frame(for: CGSize(width: 38, height: 31))
        #expect(live == CGRect(x: 38, y: 0, width: 54, height: 123))
        #expect(geometry.span(for: live.size) == TileSpan(columns: 1, rows: 3))
        let maximum = geometry.frame(for: CGSize(width: -900, height: 900))
        #expect(maximum == CGRect(x: -50, y: 0, width: 142, height: 142))
        #expect(geometry.span(for: maximum.size) == TileSpan(columns: 3, rows: 3))
        let trailing = FolderResizeGeometry(original: CGSize(width: 92, height: 92), pitch: 50, gap: 8,
                                            limit: 3, horizontal: 1, vertical: -1)
        #expect(trailing.span(for: trailing.frame(for: CGSize(width: 51, height: 49)).size)
                == TileSpan(columns: 3, rows: 1))
    }

    @Test func resizePreviewClearsNeighborsBeforeSnapWithoutChangingTheSavedLayout() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let ids = ["resize.app", "neighbor.app", "unaffected.app"]
        board.addGroup(tiles: ids.map { BoardTile(id: $0, size: .small) })
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let initial = Dictionary(uniqueKeysWithValues: group.tiles.map { ($0.id, $0.cell) })
        let pitch = group.pitch, side = group.tileSide
        func livePositions(width: CGFloat) throws -> [String: TileCell] {
            let footprint = TileResizeFootprint(frame: CGRect(x: 0, y: 0, width: width, height: side),
                                                pitch: pitch, gap: CGFloat(group.tileGap))
            let items = try #require(board.previewResizeOverlap(ids[0], in: group, footprint: footprint,
                                                                 options: options).first?.tiles)
            return Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.cell) })
        }
        #expect(try livePositions(width: pitch - 1) == initial)
        let expanded = try livePositions(width: pitch + 1)
        #expect(expanded[ids[1]] != initial[ids[1]])
        #expect(expanded[ids[2]] == initial[ids[2]])
        #expect(try livePositions(width: side) == initial)
        #expect(board.groups[0].tiles[0].tileSpan == nil)

        let span = TileSpan(columns: 2, rows: 1), anchor = TileCell(x: 0, y: 0)
        let settled = try #require(board.previewResize(ids[0], in: group.id, span: span, anchor: anchor,
                                                       options: options)?.first)
        board.resizeTile(ids[0], in: group.id, span: span, anchor: anchor)
        let committed = try #require(board.placements(options: options).first)
        #expect(settled.tiles.map(\.cell) == committed.tiles.map(\.cell))
        #expect(settled.tiles.map(\.id) == committed.tiles.map(\.id))
    }

    @Test func wideAppInsertionDisplacesTwoSmallerTilesAndCommitsThePreview() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "wide", size: .wide),
            BoardTile(id: "top"),
            BoardTile(id: "left"),
            BoardTile(id: "small-one", size: .small),
            BoardTile(id: "small-two", size: .small)
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let center = CGPoint(x: group.pitch * 4 - CGFloat(group.tileGap) / 2,
                             y: GroupPlacement.titleHeight + group.pitch * 3 - CGFloat(group.tileGap) / 2)
        let cell = try #require(group.overlappingInsertionCell(at: center, size: .wide, span: nil,
                                                               excluding: "wide", canDisplaceOne: false))
        #expect(cell == TileCell(x: 2, y: 2))
        let preview = try #require(board.previewInsertion("wide", from: group.id, fromFolder: nil, in: group.id,
                                                          at: cell, insertion: .end, options: options)?.first)
        let moved = try #require(preview.tiles.first { $0.id == "wide" })
        #expect(moved.cell == cell)
        for id in ["small-one", "small-two"] {
            let original = try #require(group.tiles.first { $0.id == id })
            let displaced = try #require(preview.tiles.first { $0.id == id })
            #expect(original.cell != displaced.cell)
            #expect(!moved.intersects(displaced.cell, width: displaced.width, height: displaced.height))
        }
        #expect(board.groups.first?.tiles.first?.automaticGridPosition == nil)
        #expect(board.placeTile("wide", from: group.id, in: group.id, at: cell))
        let restored = TileBoard(defaults: defaults)
        #expect(restored.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
        #expect(restored.placements(options: options).first?.tiles.map(\.id) == preview.tiles.map(\.id))
    }

    @Test func insertionAtFirstRowLeadingEdgeCanMoveTheWiderFirstTile() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "banner", size: .wide, automaticGridPosition: TileCell()),
            BoardTile(id: "photos"),
            BoardTile(id: "office")
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let banner = try #require(group.tiles.first { $0.id == "banner" })
        let frame = group.frame(for: banner)
        let target = try #require(group.leadingInsertion(at: CGPoint(x: frame.minX - 8, y: frame.midY), excluding: "office"))
        #expect(target.id == "banner")
        #expect(group.leadingInsertion(at: CGPoint(x: frame.midX, y: frame.midY), excluding: "office") == nil)
        let preview = try #require(board.previewInsertion("office", from: group.id, fromFolder: nil,
                                                          in: group.id, at: target.cell, insertion: .before(target.id),
                                                          options: options)?.first)
        #expect(preview.tiles.first { $0.id == "office" }?.cell == TileCell())
        #expect(preview.tiles.first { $0.id == "banner" }?.cell == TileCell(x: 2))
        #expect(board.placeTile("office", from: group.id, in: group.id, at: target.cell, insertion: .before(target.id)))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
        #expect(board.undoLayout())
        #expect(board.placements(options: options).first?.tiles.first { $0.id == "banner" }?.cell == TileCell())
    }

    @Test func wideFootprintStaysOnTheUpperRowEvenWhenPointerIsNearTheRowTail() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "office", automaticGridPosition: TileCell()),
            BoardTile(id: "storage", automaticGridPosition: TileCell(x: 2)),
            BoardTile(id: "camera", size: .small, automaticGridPosition: TileCell(x: 4)),
            BoardTile(id: "console", size: .small, automaticGridPosition: TileCell(x: 5)),
            BoardTile(id: "banner", size: .wide, automaticGridPosition: TileCell(y: 2))
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let y = GroupPlacement.titleHeight + group.pitch - CGFloat(group.tileGap) / 2
        let pointer = CGPoint(x: group.frame.maxX - 1, y: GroupPlacement.titleHeight + group.tileSide / 2)
        let tail = try #require(group.edgeInsertion(at: pointer, size: .wide, span: nil, excluding: "banner"))
        #expect(tail.cell == TileCell(y: 2))
        let center = CGPoint(x: group.pitch * 4 - CGFloat(group.tileGap) / 2, y: y)
        let cell = try #require(group.footprintInsertion(at: center, size: .wide, span: nil, excluding: "banner", isFolder: false)).cell
        #expect(cell == TileCell(x: 2))
        let preview = try #require(board.previewInsertion("banner", from: group.id, fromFolder: nil, in: group.id,
                                                      at: cell, insertion: .end, options: options)?.first)
        #expect(preview.tiles.first { $0.id == "banner" }?.cell == cell)
        for id in ["storage", "camera", "console"] {
            #expect((preview.tiles.first { $0.id == id }?.cell.y ?? 0) >= 2)
        }
    }

    @Test func insertionBeforeAnInsetBannerKeepsTheBannerInThatRow() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "office", automaticGridPosition: TileCell()),
            BoardTile(id: "albums", tileSpan: TileSpan(columns: 3, rows: 2)),
            BoardTile(id: "capture", size: .small),
            BoardTile(id: "banner", size: .wide, automaticGridPosition: TileCell(x: 1, y: 2))
        ])
        board.addGroup(tiles: [BoardTile(id: "storage")])
        let options = BoardOptions()
        let groups = board.placements(options: options)
        let photo = try #require(groups.first)
        let developer = try #require(groups.last)
        let banner = try #require(photo.tiles.first { $0.id == "banner" })
        let target = try #require(photo.leadingInsertion(at: CGPoint(x: photo.frame.minX + 5, y: photo.frame(for: banner).midY),
                                                        excluding: "storage"))
        #expect(target.id == "banner")
        let cell = TileCell(x: 0, y: target.cell.y)
        let preview = try #require(board.previewInsertion("storage", from: developer.id, fromFolder: nil, in: photo.id,
                                                          at: cell, insertion: .before(target.id), options: options)?.first)
        #expect(preview.tiles.first { $0.id == "storage" }?.cell == cell)
        #expect(preview.tiles.first { $0.id == "banner" }?.cell == TileCell(x: 2, y: 2))
        #expect(preview.tiles.first { $0.id == "office" }?.cell == TileCell())
    }

    @Test func wideDragExtendsThePreviousGroupUntilThePointerReachesTheNextGrid() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [BoardTile(id: "photos")])
        board.addGroup(tiles: [BoardTile(id: "banner", size: .wide)])
        let options = BoardOptions(columns: 1)
        let groups = board.placements(options: options)
        let photo = try #require(groups.first)
        let developer = try #require(groups.last)
        let point = CGPoint(x: photo.pitch * 2 - CGFloat(photo.tileGap) / 2,
                            y: developer.frame.minY + GroupPlacement.titleHeight / 2)
        let gap = CGFloat(options.groupGap)
        #expect(GroupPlacement.insertionGroup(at: point, in: groups, gap: gap, allowsBottomExtension: true)?.id == photo.id)
        let center = CGPoint(x: point.x, y: GroupPlacement.titleHeight + photo.pitch * 3 - CGFloat(photo.tileGap) / 2)
        let cell = try #require(photo.overlappingInsertionCell(at: center, size: .wide, span: nil, excluding: "banner",
                                                               canDisplaceOne: true, allowsBottomExtension: true))
        #expect(cell == TileCell(y: 2))
        let preview = try #require(board.previewInsertion("banner", from: developer.id, fromFolder: nil, in: photo.id,
                                                          at: cell, insertion: .end, options: options)?.first)
        #expect(preview.tiles.first { $0.id == "banner" }?.cell == cell)
        let intoNextGrid = CGPoint(x: point.x, y: developer.frame.minY + GroupPlacement.titleHeight + 4)
        #expect(GroupPlacement.insertionGroup(at: intoNextGrid, in: groups, gap: gap, allowsBottomExtension: true)?.id == developer.id)
    }

    @Test func everyAppSizeCanAnchorAtTheGroupBottomWithPreviewMatchingCommit() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [BoardTile(id: "top")])
        board.addGroup(tiles: [BoardTile(id: "moving")])
        let destination = try #require(board.groups.first?.id)
        let source = try #require(board.groups.last?.id)
        let options = BoardOptions(columns: 1)
        for columns in 1...4 {
            for rows in 1...4 {
                board.resizeTile("moving", in: source, span: TileSpan(columns: columns, rows: rows))
                let group = try #require(board.placements(options: options).first)
                let span = TileSpan(columns: columns, rows: rows)
                let cell = group.bottomInsertionCell(at: group.frame.midX, size: .medium, span: span, excluding: ["moving"])
                #expect(cell.y == 2)
                let preview = try #require(board.previewInsertion("moving", from: source, fromFolder: nil,
                    in: destination, at: cell, insertion: .end, options: options)?.first)
                #expect(preview.tiles.first { $0.id == "moving" }?.cell == cell)
                #expect(board.placeTile("moving", from: source, in: destination, at: cell))
                #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
                #expect(board.undoLayout())
            }
        }
    }

    @Test func folderAndSmallTileCanBeDraggedTogetherToTheGroupBottom() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [BoardTile(id: "top")])
        let folder = BoardTile(id: "startile.folder.test", folder: TileFolder(apps: ["a", "b"]))
        board.addGroup(tiles: [folder, BoardTile(id: "small", size: .small)])
        let options = BoardOptions(columns: 1)
        let groups = board.placements(options: options)
        let destination = try #require(groups.first)
        let source = try #require(groups.last)
        let selection = [TileSelection(groupID: source.id, id: folder.id), TileSelection(groupID: source.id, id: "small")]
        let cell = destination.bottomInsertionCell(at: destination.frame.minX, size: folder.size,
                                                  span: folder.customSpan, excluding: [folder.id, "small"])
        let preview = try #require(board.previewBatch(selection, in: destination.id, at: cell,
                                                       insertion: .end, options: options)?.first)
        #expect(preview.tiles.first { $0.id == folder.id }?.cell == cell)
        #expect(preview.tiles.first { $0.id == "small" }?.cell.y == cell.y)
        #expect(board.placeBatch(selection, in: destination.id, at: cell, insertion: .end))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
    }

    @Test func appAndFolderCanInsertBetweenOfficeAndBannerWithBannerMovingDown() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let folder = BoardTile(id: "startile.folder.test", folder: TileFolder(apps: ["a", "b"]),
                               folderSpan: TileSpan(columns: 3, rows: 2))
        board.addGroup(tiles: [
            BoardTile(id: "office", automaticGridPosition: TileCell()),
            BoardTile(id: "banner", size: .wide, automaticGridPosition: TileCell(x: 2)),
            BoardTile(id: "storage"), folder
        ])
        let options = BoardOptions()
        for tile in [BoardTile(id: "storage"), folder] {
            let group = try #require(board.placements(options: options).first)
            let office = try #require(group.tiles.first { $0.id == "office" })
            let banner = try #require(group.tiles.first { $0.id == "banner" })
            let point = CGPoint(x: (group.frame(for: office).maxX + group.frame(for: banner).minX) / 2,
                                y: group.frame(for: office).midY)
            let edge = try #require(group.edgeInsertion(at: point, size: tile.size, span: tile.customSpan, excluding: tile.id))
            #expect(edge.cell == TileCell(x: 2))
            #expect(edge.insertion == .before("banner"))
            let preview = try #require(board.previewInsertion(tile.id, from: group.id, fromFolder: nil, in: group.id,
                                          at: edge.cell, insertion: edge.insertion, options: options)?.first)
            #expect(preview.tiles.first { $0.id == "office" }?.cell == TileCell())
            #expect(preview.tiles.first { $0.id == tile.id }?.cell == TileCell(x: 2))
            #expect(preview.tiles.first { $0.id == "banner" }?.cell.y == 2)
            #expect(board.placeTile(tile.id, from: group.id, in: group.id, at: edge.cell, insertion: edge.insertion))
            #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
            #expect(board.undoLayout())
        }
    }

    @Test func twoRowTileCanInsertAcrossTheBottomOfAnotherTileAndTheNextGridRow() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "banner", size: .wide, automaticGridPosition: TileCell()),
            BoardTile(id: "office", automaticGridPosition: TileCell(x: 4)),
            BoardTile(id: "albums", automaticGridPosition: TileCell(y: 2), tileSpan: TileSpan(columns: 3, rows: 2)),
            BoardTile(id: "capture", size: .small, automaticGridPosition: TileCell(x: 3, y: 2)),
            BoardTile(id: "console", size: .small, automaticGridPosition: TileCell(x: 4, y: 2)),
            BoardTile(id: "storage", automaticGridPosition: TileCell(y: 4))
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let center = CGPoint(x: group.pitch * 5 - CGFloat(group.tileGap) / 2,
                             y: GroupPlacement.titleHeight + group.pitch * 1.57)
        let slot = try #require(group.footprintInsertion(at: center, size: .medium, span: nil, excluding: "storage", isFolder: false))
        #expect(slot.cell == TileCell(x: 4, y: 1))
        #expect(slot.insertion == .verticalBefore("office"))
        let preview = try #require(board.previewInsertion("storage", from: group.id, fromFolder: nil, in: group.id,
                                                   at: slot.cell, insertion: slot.insertion, options: options)?.first)
        let inserted = try #require(preview.tiles.first { $0.id == "storage" })
        let console = try #require(preview.tiles.first { $0.id == "console" })
        #expect(inserted.cell == slot.cell)
        #expect(preview.tiles.first { $0.id == "office" }?.cell == TileCell(x: 4, y: 3))
        #expect(preview.tiles.first { $0.id == "banner" }?.cell == TileCell())
        #expect(!inserted.intersects(console.cell, width: console.width, height: console.height))
        #expect(board.placeTile("storage", from: group.id, in: group.id, at: slot.cell, insertion: slot.insertion))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
    }

    @Test func smallTileCanFillTheInteriorGapAtTheThirdRowAndFourthColumn() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "banner", size: .wide, automaticGridPosition: TileCell()),
            BoardTile(id: "capture", size: .small, automaticGridPosition: TileCell(x: 4)),
            BoardTile(id: "console", size: .small, automaticGridPosition: TileCell(x: 5)),
            BoardTile(id: "storage", automaticGridPosition: TileCell(x: 4, y: 1)),
            BoardTile(id: "startile.folder.test", folder: TileFolder(apps: ["a", "b"]),
                      folderSpan: TileSpan(columns: 3, rows: 2), automaticGridPosition: TileCell(y: 2))
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let point = CGPoint(x: group.frame.minX + group.pitch * 3 + group.tileSide / 2,
                            y: group.frame.minY + GroupPlacement.titleHeight + group.pitch * 2 + group.tileSide / 2)
        let cell = try #require(group.emptyInsertionCell(at: point, size: .small, span: nil, excluding: "capture", isFolder: false))
        #expect(cell == TileCell(x: 3, y: 2))
        let preview = try #require(board.previewInsertion("capture", from: group.id, fromFolder: nil, in: group.id,
                                                     at: cell, insertion: .end, options: options)?.first)
        #expect(preview.tiles.first { $0.id == "capture" }?.cell == cell)
        #expect(board.placeTile("capture", from: group.id, in: group.id, at: cell))
        #expect(board.placements(options: options).first?.tiles.first { $0.id == "capture" }?.cell == cell)
        #expect(group.emptyInsertionCell(at: point, size: .medium, span: nil, excluding: "capture", isFolder: false) == nil)
    }

    @Test func verticalDragKeepsTheStartingColumnAndTheTwoRightHandTiles() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let size = TileSpan(columns: 4, rows: 4)
        board.addGroup(tiles: [
            BoardTile(id: "messages", tileSpan: size),
            BoardTile(id: "video"),
            BoardTile(id: "chat")
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let source = try #require(group.tiles.first { $0.id == "messages" })
        let origin = group.frame(for: source)
        let point = CGPoint(x: origin.midX + group.pitch * 0.52, y: origin.midY + group.pitch)
        #expect(group.nearestSlot(to: point, size: .medium, span: size).x == 1)
        let target = try #require(group.columnInsertion(at: point, excluding: source.id))
        #expect(target == TileCell(y: 1))
        let preview = try #require(board.previewInsertion(source.id, from: group.id, fromFolder: nil, in: group.id,
                                                    at: target, insertion: .inColumn, options: options)?.first)
        #expect(preview.tiles.first { $0.id == source.id }?.cell == target)
        for id in ["video", "chat"] {
            #expect(preview.tiles.first { $0.id == id }?.cell == group.tiles.first { $0.id == id }?.cell)
        }
        #expect(board.placeTile(source.id, from: group.id, in: group.id, at: target, insertion: .inColumn))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
        let sideways = CGPoint(x: origin.midX + group.pitch * 0.8, y: origin.midY + group.pitch)
        #expect(group.columnInsertion(at: sideways, excluding: source.id) == nil)
    }

    @Test func allAppSpansCanMoveDownOneGridRowAndBackUp() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let options = BoardOptions()
        for columns in 1...4 {
            for rows in 1...4 {
                let span = TileSpan(columns: columns, rows: rows)
                board.addGroup(tiles: [
                    BoardTile(id: "moving", automaticGridPosition: TileCell(x: 1), tileSpan: span),
                    BoardTile(id: "other", automaticGridPosition: TileCell(x: 1, y: rows), tileSpan: span),
                    BoardTile(id: "first-row", size: .small, automaticGridPosition: TileCell(x: 5))
                ])
                for y in [1, 0] {
                    let group = try #require(board.placements(options: options).first)
                    let moving = try #require(group.tiles.first { $0.id == "moving" })
                    let origin = group.frame(for: moving)
                    let center = CGPoint(x: origin.midX, y: origin.midY + CGFloat(y - moving.cell.y) * group.pitch)
                    let slot = try #require(group.footprintInsertion(at: center, from: origin, size: .medium,
                                                            span: span, excluding: "moving", isFolder: false))
                    #expect(slot.cell == TileCell(x: 1, y: y))
                    #expect(group.columnInsertion(at: center, excluding: "moving") == slot.cell)
                    let preview = try #require(board.previewInsertion("moving", from: group.id, fromFolder: nil,
                                                    in: group.id, at: slot.cell, insertion: slot.insertion, options: options)?.first)
                    let placed = try #require(preview.tiles.first { $0.id == "moving" })
                    let other = try #require(preview.tiles.first { $0.id == "other" })
                    #expect(placed.cell == slot.cell)
                    #expect(!placed.intersects(other.cell, width: other.width, height: other.height))
                    #expect(board.placeTile("moving", from: group.id, in: group.id, at: slot.cell, insertion: slot.insertion))
                    #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
                }
                if let group = board.groups.first { board.removeGroup(group.id) }
            }
        }
    }

    @Test func insertingOnTheRightShiftsTheLargeTileLeftAndRemovesAnEmptyGroupTop() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "face-time", automaticGridPosition: TileCell()),
            BoardTile(id: "wechat", automaticGridPosition: TileCell(x: 2)),
            BoardTile(id: "messages", automaticGridPosition: TileCell(x: 1, y: 2),
                      tileSpan: TileSpan(columns: 4, rows: 4))
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let messages = try #require(group.tiles.first { $0.id == "messages" })
        let rect = group.frame(for: messages)
        let edge = try #require(group.edgeInsertion(at: CGPoint(x: rect.maxX + 8, y: rect.midY),
            size: .medium, span: nil, excluding: "wechat"))
        #expect(edge.cell == TileCell(x: 4, y: 2))
        #expect(edge.insertion == .after("messages"))
        let preview = try #require(board.previewInsertion("wechat", from: group.id, fromFolder: nil, in: group.id,
                                                     at: edge.cell, insertion: edge.insertion, options: options)?.first)
        #expect(preview.tiles.first { $0.id == "messages" }?.cell == TileCell(y: 2))
        #expect(preview.tiles.first { $0.id == "wechat" }?.cell == edge.cell)
        #expect(board.placeTile("wechat", from: group.id, in: group.id, at: edge.cell, insertion: edge.insertion))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
        board.unpinApp("face-time", on: 0)
        let restored = TileBoard(defaults: defaults)
        let compacted = try #require(restored.placements(options: options).first)
        #expect(compacted.tiles.first { $0.id == "messages" }?.cell == TileCell())
        #expect(compacted.tiles.first { $0.id == "wechat" }?.cell == TileCell(x: 4))
    }

    @Test func lateralDropOntoAnOccupiedFootprintMovesItsOccupantAndDoesNotRepackTheNeighbors() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "notes", automaticGridPosition: TileCell()),
            BoardTile(id: "stickies", automaticGridPosition: TileCell(x: 3)),
            BoardTile(id: "color", size: .small, automaticGridPosition: TileCell(x: 5)),
            BoardTile(id: "calendar", size: .small, automaticGridPosition: TileCell(x: 5, y: 1))
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let stickies = try #require(group.tiles.first { $0.id == "stickies" })
        let target = group.frame(for: stickies)
        let pointer = CGPoint(x: target.midX + 3, y: target.midY - 10)
        let center = CGPoint(x: target.midX + group.pitch * 0.75, y: target.midY)
        let plan = try #require(group.lateralInsertion(at: pointer, center: center, excluding: "notes"))
        #expect(plan.cell == TileCell(x: 3))
        #expect(plan.insertion == .lateral("stickies", yieldingAt: TileCell()))
        let preview = try #require(board.previewInsertion("notes", from: group.id, fromFolder: nil, in: group.id,
                                                     at: plan.cell, insertion: plan.insertion, options: options)?.first)
        #expect(preview.tiles.first { $0.id == "notes" }?.cell == TileCell(x: 3))
        #expect(preview.tiles.first { $0.id == "stickies" }?.cell == TileCell())
        #expect(preview.tiles.first { $0.id == "color" }?.cell == TileCell(x: 5))
        #expect(preview.tiles.first { $0.id == "calendar" }?.cell == TileCell(x: 5, y: 1))
        #expect(board.placeTile("notes", from: group.id, in: group.id, at: plan.cell, insertion: plan.insertion))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
    }

    @Test func aWideFolderCanMoveToTheRightEdgeOccupiedByATallApp() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let folder = BoardTile(id: "startile.folder.test", folder: TileFolder(apps: ["a", "b"]),
                               folderSpan: TileSpan(columns: 3, rows: 2), automaticGridPosition: TileCell(x: 2))
        board.addGroup(tiles: [
            BoardTile(id: "printer", automaticGridPosition: TileCell()),
            folder,
            BoardTile(id: "store", size: .wide, automaticGridPosition: TileCell(y: 2)),
            BoardTile(id: "wechat", automaticGridPosition: TileCell(x: 5), tileSpan: TileSpan(columns: 1, rows: 4))
        ])
        let options = BoardOptions()
        let group = try #require(board.placements(options: options).first)
        let source = try #require(group.tiles.first { $0.id == folder.id })
        let initial = group.frame(for: source)
        let pointer = CGPoint(x: group.frame.maxX + 4, y: initial.midY)
        let center = CGPoint(x: initial.midX + group.pitch * 1.3, y: initial.midY)
        let plan = try #require(group.lateralInsertion(at: pointer, center: center, excluding: folder.id))
        #expect(plan.cell == TileCell(x: 3))
        #expect(plan.insertion == .lateral("wechat", yieldingAt: TileCell(x: 4, y: 2)))
        let preview = try #require(board.previewInsertion(folder.id, from: group.id, fromFolder: nil, in: group.id,
                                                    at: plan.cell, insertion: plan.insertion, options: options)?.first)
        #expect(preview.tiles.first { $0.id == folder.id }?.cell == TileCell(x: 3))
        #expect(preview.tiles.first { $0.id == "wechat" }?.cell == TileCell(x: 4, y: 2))
        #expect(preview.tiles.first { $0.id == "printer" }?.cell == TileCell())
        #expect(preview.tiles.first { $0.id == "store" }?.cell == TileCell(y: 2))
        #expect(board.placeTile(folder.id, from: group.id, in: group.id, at: plan.cell, insertion: plan.insertion))
        #expect(board.placements(options: options).first?.tiles.map(\.cell) == preview.tiles.map(\.cell))
    }

    @Test func removingTheFirstRowLiftsTilesWhileKeepingInteriorHolesInFreePlacement() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "first", size: .small, automaticGridPosition: TileCell()),
            BoardTile(id: "second", size: .small, automaticGridPosition: TileCell(x: 1, y: 3)),
            BoardTile(id: "third", size: .small, automaticGridPosition: TileCell(x: 2, y: 5))
        ])
        board.setAutoAlignApps(false)
        board.unpinApp("first", on: 0)
        let group = try #require(board.placements(options: BoardOptions()).first)
        #expect(group.tiles.first { $0.id == "second" }?.cell == TileCell(x: 1))
        #expect(group.tiles.first { $0.id == "third" }?.cell == TileCell(x: 2, y: 2))
    }

    @Test func insertionAfterRightmostBannerUsesOpenSpaceOrWrapsBelowIt() throws {
        let group = GroupPlacement(group: TileGroup(name: "Group", tiles: [BoardTile(id: "banner", size: .wide)]), tileGap: 8)
        let banner = try #require(group.tiles.first)
        let edge = group.frame(for: banner)
        let point = CGPoint(x: edge.maxX + 3, y: edge.midY)
        let sameRow = try #require(group.edgeInsertion(at: point, size: .medium, span: nil, excluding: "moving"))
        #expect(sameRow.cell == TileCell(x: 4))
        let wraps = try #require(group.edgeInsertion(at: point, size: .wide, span: nil, excluding: "moving"))
        #expect(wraps.cell == TileCell(y: 2))
    }

    @Test func allTileDimensionsSurvivePackingAndBackup() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [BoardTile(id: "example.app"), BoardTile(id: "other.app")])
        let group = try #require(board.groups.first?.id)
        let options = BoardOptions()
        for columns in 1...4 {
            for rows in 1...4 {
                let span = TileSpan(columns: columns, rows: rows)
                board.resizeTile("example.app", in: group, span: span)
                let placement = try #require(board.placements(options: options).first)
                let app = try #require(placement.tiles.first { $0.id == "example.app" })
                let neighbor = try #require(placement.tiles.first { $0.id == "other.app" })
                #expect(TileSpan(columns: app.width, rows: app.height) == span)
                #expect(!app.intersects(neighbor.cell, width: neighbor.width, height: neighbor.height))
            }
        }
        board.updateGroup(group) { $0.width = 2 }
        board.resizeTile("example.app", in: group, span: TileSpan(columns: 1, rows: 4))
        let backup = try board.exportLayout(options: options)
        _ = try board.importLayout(backup)
        let tall = try #require(board.placements(options: options).first?.tiles.first { $0.id == "example.app" })
        #expect(tall.width == 1 && tall.height == 4)
    }

    @Test func artworkStaysSquareAndInsideEveryTileSizeAndProportion() {
        for columns in 1...4 {
            for rows in 1...4 {
                for step in 0...100 {
                    for pitch: CGFloat in [32, 50, 108] {
                        let size = CGSize(width: CGFloat(columns) * pitch, height: CGFloat(rows) * pitch)
                        let trailing = rows == 1 && columns >= 2 ? size.width * 0.53 : 0
                        let caption: CGFloat = trailing == 0 && (columns > 1 || rows > 1) ? 15 : 0
                        let fit = TileArtworkFit(size: size, proportion: 0.5 + 0.5 * pow(CGFloat(step) / 100, 0.35),
                                                 captionHeight: caption, trailingCaptionWidth: trailing).frame
                        #expect(fit.width > 0 && fit.width == fit.height)
                        #expect(fit.minX >= 0 && fit.minY >= 0)
                        #expect(fit.maxX <= size.width - trailing + 0.001)
                        #expect(fit.maxY <= size.height - caption + 0.001)
                    }
                }
            }
        }
    }

    @Test func folderPreviewReservesOnlyTheLastSlotForOverflow() {
        #expect(FolderPanelLayout.previewStackIndex(itemCount: 6, capacity: 6) == nil)
        #expect(FolderPanelLayout.previewStackIndex(itemCount: 8, capacity: 6) == 5)
        #expect(FolderPanelLayout.previewStackIndex(itemCount: 9, capacity: 9) == nil)
        #expect(FolderPanelLayout.previewStackIndex(itemCount: 10, capacity: 9) == 8)
    }

    @Test func folderPanelFitsSmallFoldersAndShowsHalfAnIconWhenScrolling() {
        let available = CGSize(width: 500, height: 650)
        let two = FolderPanelLayout(itemCount: 2, showsNames: true, available: available)
        #expect(two.columns == 2)
        #expect(two.viewportHeight == two.rowHeight)
        #expect(!two.scrolls)

        let many = FolderPanelLayout(itemCount: 20, showsNames: true, available: available)
        #expect(many.columns == 3)
        #expect(many.width > two.width)
        #expect(many.scrolls)
        #expect(many.viewportHeight.truncatingRemainder(dividingBy: many.rowHeight + FolderPanelLayout.rowGap)
                == FolderPanelLayout.iconSide / 2)
        let short = FolderPanelLayout(itemCount: 20, showsNames: false, available: CGSize(width: 350, height: 288))
        #expect(short.height < 288)
        #expect(short.viewportHeight < many.viewportHeight)
    }

    @Test func folderPanelExpandsUpFromItsTileAndFitsAtWindowEdges() {
        let available = CGSize(width: 900, height: 650)
        let layout = FolderPanelLayout(itemCount: 20, showsNames: true, available: available)
        let tile = CGRect(x: 160, y: 400, width: 92, height: 92)
        let anchored = layout.frame(near: tile, in: available)
        #expect(anchored.midX == tile.midX)
        #expect(anchored.maxY == tile.maxY)
        #expect(anchored.minY < tile.minY)

        let bottomRight = CGRect(x: 860, y: 620, width: 92, height: 92)
        let clamped = layout.frame(near: bottomRight, in: available)
        #expect(clamped.maxX == available.width - 12)
        #expect(clamped.maxY == available.height - 14)
        #expect(clamped.intersects(bottomRight))

        let topTile = CGRect(x: 30, y: 65, width: 92, height: 92)
        let topLeft = layout.frame(near: topTile, in: available)
        #expect(topLeft.minX == 12)
        #expect(topLeft.minY == 14)
        #expect(topLeft.maxY > topTile.maxY)
        #expect(topLeft.maxY <= available.height - 14)
        #expect(topLeft.contains(topTile))

        let fallback = layout.frame(near: nil, in: available)
        #expect(fallback.midX == available.width / 2)
        #expect(fallback.midY == available.height / 2)
    }

    @Test func folderReorderKeepsHiddenSlotsAndSnapsToTheNearestItem() throws {
        let board = TileBoard(defaults: try #require(UserDefaults(suiteName: "StartileTests.\(UUID())")))
        let tile = BoardTile(id: "folder", folder: TileFolder(apps: ["a", "hidden", "b", "c"]))
        board.addGroup(tiles: [tile])
        let group = try #require(board.groups.first?.id)
        board.reorderFolderItems(["b", "c", "a"], folderID: tile.id, in: group)
        #expect(board.groups.first?.tiles.first?.folder?.apps == ["b", "hidden", "c", "a"])
        board.reorderFolderItems(["b", "missing"], folderID: tile.id, in: group)
        #expect(board.groups.first?.tiles.first?.folder?.apps == ["b", "hidden", "c", "a"])

        let layout = FolderPanelLayout(itemCount: 4, showsNames: true, available: CGSize(width: 500, height: 650))
        let grid = CGRect(x: 40, y: 40, width: layout.width - 2 * FolderPanelLayout.sidePadding, height: 150)
        let second = layout.slotFrame(1, in: grid)
        #expect(layout.nearestSlot(to: CGPoint(x: second.maxX + 2, y: second.midY), in: grid, count: 4) == 1)
        let last = layout.slotFrame(3, in: grid)
        #expect(layout.nearestSlot(to: CGPoint(x: last.midX + 5, y: last.midY), in: grid, count: 4) == 3)
    }

    @Test func crossFolderDropInsertsAtTheRequestedSlotAndRemovesTheOrigin() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(tiles: [
            BoardTile(id: "source", folder: TileFolder(apps: ["a", "b", "c"])),
            BoardTile(id: "target", folder: TileFolder(apps: ["d", "e"]))
        ])
        let group = try #require(board.groups.first?.id)
        #expect(board.putInFolder("b", from: group, fromFolder: "source", folderID: "target",
                                  in: group, insertion: .before("d")))
        #expect(board.groups[0].tiles[0].folder?.apps == ["a", "c"])
        #expect(board.groups[0].tiles[1].folder?.apps == ["b", "d", "e"])
    }

    @Test func folderDropAtAnEmptySlotMatchesPreviewAndCanMoveBackUp() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let folder = BoardTile(id: "startile.folder.test", folder: TileFolder(apps: ["a", "b"]))
        board.addGroup(tiles: [BoardTile(id: "printer"), BoardTile(id: "camera", size: .small), folder])
        let group = try #require(board.groups.first?.id)
        let options = BoardOptions()
        let before = try #require(board.placements(options: options).first)
        let cell = TileCell(x: 4, y: 1)
        let center = CGPoint(x: 4 * before.pitch + 46, y: GroupPlacement.titleHeight + before.pitch + 46)
        #expect(before.freeFolderSlot(at: center, size: .medium, span: nil, excluding: folder.id) == cell)
        let preview = try #require(board.previewInsertion(folder.id, from: group, fromFolder: nil,
            in: group, at: cell, insertion: .end, options: options)?.first)
        #expect(preview.tiles.first(where: { $0.id == folder.id })?.cell == cell)
        #expect(board.placeTile(folder.id, from: group, in: group, at: cell))
        let committed = try #require(board.placements(options: options).first)
        #expect(committed.tiles.first(where: { $0.id == folder.id })?.cell == cell)
        #expect(!committed.group.manual)

        #expect(board.placeTile(folder.id, from: group, in: group, insertion: .before("printer")))
        let moved = try #require(board.placements(options: options).first)
        #expect(moved.tiles.first(where: { $0.id == folder.id })?.cell == TileCell(x: 0, y: 0))
    }

    @Test func websiteIconsResolveSiteRelativeLinksAndDoNotUseThirdPartyHTMLIcons() throws {
        let page = try #require(URL(string: "https://example.com/docs/page"))
        let html = """
        <link href='../assets/icon.png' rel='shortcut icon'>
        <link rel="apple-touch-icon" href="/icon.png">
        <link rel=icon href="https://tracking.example/icon.png">
        """
        #expect(WebTile.declaredIcons(in: html, page: page).map(\.absoluteString)
            == ["https://example.com/assets/icon.png", "https://example.com/icon.png"])
        #expect(WebTile.id(for: "file:///tmp/a") == nil)
        #expect(WebTile.id(for: "https://user:secret@example.com") == nil)
    }
}
