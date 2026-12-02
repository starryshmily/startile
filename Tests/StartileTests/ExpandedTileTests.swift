import Foundation
import Testing
@testable import Startile

@MainActor
struct ExpandedTileTests {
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
