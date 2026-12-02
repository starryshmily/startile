import Foundation
import Testing
@testable import Startile

@MainActor
struct PageTests {
    @Test func pagesAreSeparateAndLockSurvivesBackup() throws {
        let suite = "StartileTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: prefs)
        board.addGroup(name: "第一组")
        let id = try #require(board.groups.first?.id)
        #expect(board.placeTile("app.first", in: id))
        board.addPage()
        #expect(board.pageCount == 2)
        #expect(board.pageIndex == 1)
        #expect(board.groups.isEmpty)
        board.addGroup(name: "第二组")
        board.toggleLock()
        board.addGroup()
        board.deletePage()
        #expect(board.groups.map(\.name) == ["第二组"])
        #expect(board.pageCount == 2)
        board.selectPage(0)
        #expect(!board.locked)
        #expect(board.groups.first?.tiles.first?.id == "app.first")

        let backup = try board.exportLayout(options: BoardOptions())
        _ = try board.importLayout(backup)
        board.selectPage(1)
        #expect(board.locked)
        board.toggleLock()
        board.deletePage()
        #expect(board.pageCount == 1)
        #expect(board.groups.map(\.name) == ["第一组"])
    }

    @Test func lockedPageAllowsCreationWhileOtherPagesStayEditable() throws {
        let suite = "StartileTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: prefs)
        board.addGroup(name: "第一页")
        let first = try #require(board.groups.first?.id)
        board.addPage()
        board.addGroup(name: "第二页")
        let second = try #require(board.groups.first?.id)
        board.toggleLock()
        board.updateGroup(second) { $0.name = "不应修改" }
        #expect(board.groups.first?.name == "第二页")
        board.addPage()
        #expect(board.pageIndex == 2)
        #expect(!board.locked)
        #expect(board.groups.isEmpty)

        board.selectPage(0)
        board.updateGroup(first) { $0.name = "第一页改名成功" }
        #expect(board.groups.first?.name == "第一页改名成功")
        board.selectPage(1)
        #expect(board.locked)
        #expect(board.groups.first?.name == "第二页")
    }

    @Test func pagesUseFirstPageWidthAndStaleUnlockCannotAffectAnotherPage() throws {
        let suite = "StartileTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: prefs)
        board.addGroup()
        board.addGroup()
        let first = board.pageID
        let options = BoardOptions(columns: 2, groupGap: 32)
        let reference = board.referenceWidth(options: options)
        #expect(reference > 0)
        board.addPage()
        let second = board.pageID
        #expect(board.referenceWidth(options: options) == reference)
        board.toggleLock()
        board.unlockCurrentPage(first)
        #expect(board.locked)
        board.selectPage(0)
        board.unlockCurrentPage(second)
        #expect(!board.locked)
        board.selectPage(1)
        #expect(board.locked)
        board.unlockCurrentPage(second)
        #expect(!board.locked)
    }

    @Test func groupReorderPreviewDoesNotPersistAndMatchesCommit() throws {
        let suite = "StartileTests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: prefs)
        for name in ["A", "B", "C"] { board.addGroup(name: name) }
        let a = board.groups[0].id
        let c = board.groups[2].id
        let options = BoardOptions(columns: 2)
        let saved = prefs.data(forKey: "startile.tileBoard")
        let plan = try #require(board.previewGroupOrder(a, over: c, options: options))
        #expect(plan.map(\.group.name) == ["B", "C", "A"])
        #expect(prefs.data(forKey: "startile.tileBoard") == saved)
        #expect(board.reorderGroup(a, over: c, options: options))
        #expect(board.placements(options: options).map(\.frame) == plan.map(\.frame))
        board.toggleLock()
        #expect(board.previewGroupOrder(a, over: c, options: options) == nil)
        #expect(!board.reorderGroup(a, over: c, options: options))
    }

    @Test func directoryGroupsUseLocalItemsWithoutRecursing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("测试.txt")
        let child = folder.appendingPathComponent("资料", isDirectory: true)
        try Data().write(to: file)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        try Data().write(to: child.appendingPathComponent("内层.txt"))
        try Data().write(to: folder.appendingPathComponent(".隐藏"))
        let paths = try FolderGroup.tiles(in: folder).compactMap { FolderGroup.url(for: $0.id)?.lastPathComponent }
        #expect(Set(paths) == Set(["测试.txt", "资料"]))
    }
}
