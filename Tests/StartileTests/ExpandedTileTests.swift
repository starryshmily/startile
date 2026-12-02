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
