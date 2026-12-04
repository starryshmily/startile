import Foundation
import Testing
@testable import Startile

@MainActor
struct AppLibraryTests {
    private func item(_ id: String, installed: Date? = nil) -> AppItem {
        AppItem(id: id, url: URL(fileURLWithPath: "/Applications/\(id).app"), bundleID: id,
                name: id, searchNames: [id.lowercased()], pinyinKeys: [id.lowercased()],
                category: nil, installedAt: installed)
    }

    @Test func pinMenuRanksExistingGroupsAndBreaksTiesInVisualOrder() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(name: "开发者工具")
        board.addGroup(name: "常用")
        board.addGroup(name: "办公")
        board.addGroup(name: "个人收藏", tiles: [BoardTile(id: "peer.finance")])
        var options = BoardOptions()
        options.columns = 2
        let groups = board.placements(options: options)
        let unordered = Array(groups.reversed())
        let categories = ["peer.finance": "public.app-category.finance"]
        let ranked = AppCategoryName.pinOrder(for: "public.app-category.finance", in: unordered,
                                              appCategories: categories, excluding: "new.finance")
        #expect(ranked.map(\.group.name) == ["办公", "个人收藏", "开发者工具", "常用"])
        let fallback = AppCategoryName.pinOrder(for: nil, in: unordered, appCategories: categories, excluding: "unknown")
        #expect(fallback.map(\.id) == groups.map(\.id))
        #expect(board.groups.map(\.id) == groups.map(\.id))
    }

    @Test func editorWithoutDeclaredCategoryRanksCreativeGroupsFirst() throws {
        let category = AppCategoryName.recommendationCategory(from: [
            "CFBundleDocumentTypes": [
                ["CFBundleTypeRole": "Editor", "LSHandlerRank": "Owner", "LSItemContentTypes": ["example.layered-image"]]
            ]
        ])
        #expect(AppCategoryName.group(for: category) == .creativity)
        let office = GroupPlacement(group: TileGroup(name: "效率与财务"), tileGap: 8)
        let creative = GroupPlacement(group: TileGroup(name: "创意"), tileGap: 8)
        let ranked = AppCategoryName.pinOrder(for: category, in: [office, creative], appCategories: [:], excluding: "editor")
        #expect(ranked.first?.id == creative.id)
        #expect(AppCategoryName.recommendationCategory(from: [
            "CFBundleDocumentTypes": [["CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["public.image"]]]
        ]) == nil)
    }

    @Test func pinningChecksDestinationPageAndIncludesAppsInsideFolders() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        let app = "example.app"
        board.addGroup(name: "First")
        let first = try #require(board.groups.first?.id)
        #expect(board.pinApp(app, on: 0, in: first))
        #expect(board.addFolder(in: first, containing: app) != nil)
        board.addGroup(name: "Second")
        let second = try #require(board.groups.last?.id)
        #expect(board.hasPinnedApp(app, on: 0))
        #expect(!board.pinApp(app, on: 0, in: second))
        #expect(!board.placeTile(app, in: second))
        board.addPage(select: false)
        #expect(board.pinApp(app, on: 1))
        #expect(board.pageIndex == 0)
        board.allowsDuplicateApps = true
        #expect(board.pinApp(app, on: 0, in: second))
        #expect(!board.pinApp(app, on: 0, in: second))
        board.unpinApp(app, on: 0)
        #expect(!board.hasPinnedApp(app, on: 0))
        #expect(board.hasPinnedApp(app, on: 1))
        board.selectPage(1)
        board.toggleLock()
        #expect(!board.pinApp("another.app", on: 1))
    }

    @Test func deletedPageReferencesCannotResolveWhileSurvivingPagesKeepTheirIdentity() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = TileBoard(defaults: defaults)
        board.addGroup(name: "First")
        board.addPage()
        board.addGroup(name: "Second")
        let second = try #require(board.pageReferences.last)
        board.deletePage()
        #expect(board.pageIndex == 0)
        #expect(board.index(forPageID: second.id) == nil)
        #expect(board.placements(forPageID: second.id, options: BoardOptions()) == nil)
        #expect(board.placements(forPage: second.index, options: BoardOptions()).isEmpty)

        board.addPage()
        let middle = board.pageID
        board.addPage()
        board.addGroup(name: "Third")
        let third = board.pageID
        board.selectPage(1)
        board.deletePage()
        #expect(board.index(forPageID: middle) == nil)
        #expect(board.index(forPageID: third) == 1)
        #expect(board.placements(forPageID: third, options: BoardOptions())?.first?.group.name == "Third")
    }

    @Test func bulkDirectoryTimestampDoesNotMakeOlderAppsRecent() {
        let now = Date(timeIntervalSince1970: 600_000)
        let old = now.addingTimeInterval(-7 * 86_400)
        var apps = (0..<9).map { item(String($0), installed: now.addingTimeInterval(Double($0))) }
        apps.append(item("separate", installed: now.addingTimeInterval(120)))
        AppScanner.normalizeBulkDirectoryDates(&apps) { app in app.id == "8" ? now : old }
        #expect(apps.prefix(8).allSatisfy { $0.installedAt == old })
        #expect(apps[8].installedAt == now)
        #expect(apps[9].installedAt == now.addingTimeInterval(120))
    }

    @Test func recentModesRespectMidnightPerItemExpiryAndFiveItemCap() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = AppLibrary(defaults: defaults)
        let date = try #require(ISO8601DateFormatter().date(from: "2026-12-01T08:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let apps = [item("today", installed: date.addingTimeInterval(-1800)),
                    item("yesterday", installed: date.addingTimeInterval(-9 * 3600)),
                    item("expired", installed: date.addingTimeInterval(-86400))]
        #expect(library.recent(apps, at: date, calendar: calendar).map(\.id) == ["today"])
        #expect(library.recent([], at: date, calendar: calendar).isEmpty)
        let tomorrow = date.addingTimeInterval(86400)
        #expect(library.recent(apps, at: tomorrow, calendar: calendar).isEmpty)
        let newInstall = item("new", installed: tomorrow)
        #expect(library.recent(apps + [newInstall], at: tomorrow, calendar: calendar).map(\.id) == ["new"])
        library.preferences.recent = .rolling
        #expect(library.recent(apps, at: date, calendar: calendar).map(\.id) == ["today", "yesterday"])
        library.preferences.recent = .always
        let more = (1...7).map { item("App\($0)", installed: date.addingTimeInterval(Double(-$0))) }
        #expect(library.recent(more.reversed(), at: date, calendar: calendar).map(\.id) == (1...5).map { "App\($0)" })
        library.preferences.recent = .off
        #expect(library.recent(apps, at: date, calendar: calendar).isEmpty)
    }

    @Test func sortAndHiddenSearchKeepSeparateRules() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = AppLibrary(defaults: defaults)
        let apps = [item("Beta"), item("Apple"), item("Aardvark"), item("Zebra")]
        #expect(library.sections(apps).map(\.id) == ["A", "B", "Z"])
        library.preferences.sort = .descending
        #expect(library.sections(apps).map(\.id) == ["Z", "B", "A"])
        #expect(library.sections(apps).last?.apps.map(\.id) == ["Apple", "Aardvark"])
        library.hide("Apple", as: .normal)
        library.hide("Zebra", as: .deep)
        #expect(library.visible(apps, search: "").map(\.id) == ["Beta", "Aardvark"])
        #expect(library.visible(apps, search: "apple").map(\.id) == ["Apple"])
        #expect(library.visible(apps, search: "zebra").isEmpty)
        #expect(!library.configurePassword("same", confirmation: "wrong"))
        #expect(library.configurePassword("same", confirmation: "same"))
        #expect(!library.verifyPassword("wrong"))
        #expect(AppLibrary(defaults: defaults).verifyPassword("same"))
    }

    @Test func fuzzySearchMatchesOrderedLettersAndKeepsDirectResultsFirst() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = AppLibrary(defaults: defaults)
        let apps = [item("Photoshop"), item("Pencil Tool"), item("Captain"), item("PT Notes"), item("PT")]
        #expect(library.visible(apps, search: " PT ").map(\.id) ==
                ["PT", "PT Notes", "Captain", "Photoshop", "Pencil Tool"])
        #expect(library.visible([item("Photoshop")], search: "tps").isEmpty)
        library.hide("Photoshop", as: .normal)
        library.hide("PT", as: .deep)
        #expect(library.visible(apps, search: "pt").map(\.id) ==
                ["PT Notes", "Captain", "Pencil Tool", "Photoshop"])
        library.hide("PT Notes", as: .normal)
        #expect(library.visible(apps, search: "pt").map(\.id) ==
                ["Captain", "Pencil Tool", "PT Notes", "Photoshop"])
    }

    @Test func tenWrongPasswordsRequireRecoveryAndAnyOneAnswerCanReset() throws {
        let suite = "StartileTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = AppLibrary(defaults: defaults)
        #expect(library.configurePassword("old", confirmation: "old"))
        #expect(!library.changePassword(current: "old", new: "new", confirmation: "mismatch"))
        #expect(library.configureRecovery([
            .init(question: "第一题", answer: "Horizon"),
            .init(question: "第二题", answer: "Snow"),
            .init(question: "第三题", answer: "Odyssey")
        ], password: "old"))
        for _ in 0..<9 { #expect(library.submitPassword("incorrect") == .incorrect) }
        #expect(library.submitPassword("incorrect") == .requiresRecovery)

        let reopened = AppLibrary(defaults: defaults)
        #expect(reopened.failedAttempts == 10)
        #expect(reopened.submitPassword("old") == .requiresRecovery)
        #expect(!reopened.recoverPassword(answers: ["", "", "wrong"], new: "new", confirmation: "new"))
        #expect(reopened.recoverPassword(answers: ["", " SNOW ", ""], new: "new", confirmation: "new"))
        #expect(!reopened.verifyPassword("old"))
        #expect(reopened.failedAttempts == 0)
        #expect(reopened.changePassword(current: "new", new: "final", confirmation: "final"))
        #expect(reopened.verifyPassword("final"))
    }

    @Test func usageAtMatchingTimeOutranksMoreFrequentOffHourUsage() throws {
        let noon = try #require(ISO8601DateFormatter().date(from: "2026-12-01T08:00:00Z"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let samples = [
            UsageSample(id: "morning", date: noon.addingTimeInterval(-86400)),
            UsageSample(id: "morning", date: noon.addingTimeInterval(-2 * 86400))
        ] + (1...10).map {
            UsageSample(id: "evening", date: noon.addingTimeInterval(-Double($0) * 86400 + 12 * 3600))
        }
        let morning = UsageSample.scores(samples, at: noon, calendar: calendar)
        let evening = UsageSample.scores(samples, at: noon.addingTimeInterval(12 * 3600), calendar: calendar)
        #expect(morning["morning", default: 0] > morning["evening", default: 0])
        #expect(evening["evening", default: 0] > evening["morning", default: 0])
    }
}
