import AppKit
import UniformTypeIdentifiers

struct AppItem: Identifiable, Hashable, Sendable {
    /// bundleID, or the file path for apps without one (e.g. Steam game shims).
    let id: String
    let url: URL
    let bundleID: String?
    /// Localized name shown under the icon.
    let name: String
    /// Lowercased names used for plain-text matching.
    let searchNames: [String]
    /// Pinyin / initials keys used for romanized matching.
    let pinyinKeys: [String]
    /// `LSApplicationCategoryType`, used to name new folders.
    let category: String?
    var installedAt: Date? = nil
}

enum AppScanner {
    private static let systemApplications = URL(fileURLWithPath: "/Applications")
    private static let userApplications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")

    static var installationDirectories: [URL] { [systemApplications, userApplications] }

    private static var roots: [URL] {
        [
            systemApplications,
            URL(fileURLWithPath: "/System/Applications"),
            // Safari: /Applications/Safari.app is a hidden link here, so the scan above skips it.
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
            userApplications,
        ]
    }

    private static let maxDepth = 4

    static func scan() -> [AppItem] {
        let fm = FileManager.default
        var seen = Set<String>()
        var result: [AppItem] = []

        for root in roots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isAliasFileKey],
                options: [.skipsPackageDescendants, .skipsHiddenFiles]
            ) else { continue }

            for case let url as URL in enumerator {
                if enumerator.level > maxDepth {
                    enumerator.skipDescendants()
                    continue
                }
                guard let target = appURL(url) else { continue }
                guard let item = makeItem(at: target) else { continue }
                if seen.insert(item.id).inserted {
                    result.append(item)
                }
            }
        }

        normalizeBulkDirectoryDates(&result) { item in
            (try? item.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // A directory migration can stamp many existing apps with the same date-added minute.
    static func normalizeBulkDirectoryDates(_ items: inout [AppItem], creationDate: (AppItem) -> Date?) {
        let dated = items.indices.compactMap { index -> (Int, Int)? in
            items[index].installedAt.map { (index, Int(floor($0.timeIntervalSince1970 / 60))) }
        }
        let buckets = Dictionary(grouping: dated, by: { $0.1 })
        for bucket in buckets.values where bucket.count >= 8 {
            let creations = bucket.map { (index: $0.0, date: creationDate(items[$0.0])) }
            let oldCount = creations.count { entry in
                guard let date = entry.date, let added = items[entry.index].installedAt else { return false }
                return added.timeIntervalSince(date) >= 86_400
            }
            guard oldCount >= bucket.count / 2 else { continue }
            for entry in creations {
                items[entry.index].installedAt = entry.date ?? items[entry.index].installedAt
            }
        }
    }

    /// The app a found item stands for: an .app bundle itself, or one a Finder alias or
    /// symbolic link points to (an alias to an app kept elsewhere counts as installed here).
    static func appURL(_ url: URL) -> URL? {
        if url.pathExtension == "app" { return url.resolvingSymlinksInPath() }
        guard (try? url.resourceValues(forKeys: [.isAliasFileKey]))?.isAliasFile == true,
              let resolved = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]),
              resolved.pathExtension == "app" else { return nil }
        return resolved.resolvingSymlinksInPath()
    }

    static func makeItem(at url: URL) -> AppItem? {
        let info = infoDictionary(for: url)
        guard !info.isEmpty else { return nil }
        if (info["LSBackgroundOnly"] as? Bool) == true { return nil }

        let bundleID = info["CFBundleIdentifier"] as? String
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }

        var names = [name, url.deletingPathExtension().lastPathComponent]
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = info[key] as? String, !value.isEmpty { names.append(value) }
        }
        names = unique(names)

        let dates = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        let installed = url.path.hasPrefix("/System/") ? nil : dates?.addedToDirectoryDate ?? dates?.creationDate
        return AppItem(
            id: bundleID ?? url.path,
            url: url,
            bundleID: bundleID,
            name: name,
            searchNames: unique(names.map { $0.lowercased() }),
            pinyinKeys: unique(names.flatMap(Pinyin.keys(for:))),
            category: AppCategoryName.recommendationCategory(from: info), installedAt: installed
        )
    }

    /// Reads Info.plist directly (no Bundle cache, so updated apps are picked up).
    /// Handles both macOS bundles and wrapped iOS apps.
    private static func infoDictionary(for url: URL) -> [String: Any] {
        var candidates = [
            url.appendingPathComponent("Contents/Info.plist"),
            url.appendingPathComponent("WrappedBundle/Info.plist"),
        ]
        let wrapper = url.appendingPathComponent("Wrapper")
        if let inner = try? FileManager.default.contentsOfDirectory(at: wrapper, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "app" }) {
            candidates.append(inner.appendingPathComponent("Info.plist"))
        }
        for plist in candidates {
            if let dict = NSDictionary(contentsOf: plist) as? [String: Any] { return dict }
        }
        return [:]
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}


enum Pinyin {
    /// Returns romanized keys for a name:
    /// - full:     "微信" → "weixin", "QQ音乐" → "qqyinle"
    /// - compact:  Latin runs kept whole, Han reduced to initials: "QQ音乐" → "qqyl"
    /// - initials: first letter of every word / syllable: "Final Cut Pro" → "fcp", "RimWorld" → "rw"
    static func keys(for name: String) -> [String] {
        var full = "", compact = "", initials = ""
        var wordStart = true
        var prevLower = false

        for ch in name {
            if isHan(ch) {
                let syllable = romanize(ch)
                full += syllable
                compact += syllable.prefix(1)
                initials += syllable.prefix(1)
                wordStart = true
                prevLower = false
            } else if ch.isLetter || ch.isNumber {
                if ch.isUppercase && prevLower { wordStart = true }
                let latin = String(ch)
                    .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
                    .lowercased()
                full += latin
                compact += latin
                if wordStart {
                    initials += latin.prefix(1)
                    wordStart = false
                }
                prevLower = ch.isLowercase
            } else {
                wordStart = true
                prevLower = false
            }
        }
        return [full, compact, initials].filter { !$0.isEmpty }
    }

    private static func isHan(_ ch: Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x2A6DF).contains(v)
    }

    private static func romanize(_ ch: Character) -> String {
        let s = NSMutableString(string: String(ch))
        CFStringTransform(s, nil, kCFStringTransformMandarinLatin, false)
        CFStringTransform(s, nil, kCFStringTransformStripDiacritics, false)
        return (s as String).lowercased().replacingOccurrences(of: " ", with: "")
    }
}

enum AppCategoryName {
    enum Group: String, CaseIterable {
        case developer, utilities, social, productivity, creativity, entertainment, photoVideo, reading, other

        var title: String {
            switch self {
            case .developer: String(localized: "开发者工具")
            case .utilities: String(localized: "工具")
            case .social: String(localized: "社交")
            case .productivity: String(localized: "效率与财务")
            case .creativity: String(localized: "创意")
            case .entertainment: String(localized: "娱乐")
            case .photoVideo: String(localized: "照片与视频")
            case .reading: String(localized: "信息与阅读")
            case .other: String(localized: "其他")
            }
        }

        var pinKeywords: [String] {
            switch self {
            case .developer: ["开发", "编程", "代码", "developer", "development", "coding"]
            case .utilities: ["实用工具", "常用工具", "系统", "utilities", "utility", "system"]
            case .social: ["社交", "聊天", "通讯", "social", "chat", "messaging"]
            case .productivity: ["效率", "办公", "财务", "商务", "office", "work", "productivity", "finance", "business"]
            case .creativity: ["创意", "设计", "绘图", "creative", "design", "graphics"]
            case .entertainment: ["娱乐", "游戏", "音乐", "entertainment", "games", "gaming", "music"]
            case .photoVideo: ["照片", "摄影", "视频", "剪辑", "photo", "photography", "video", "editing"]
            case .reading: ["阅读", "学习", "资讯", "新闻", "reading", "books", "news", "reference", "education"]
            case .other: []
            }
        }
    }

    static func group(for category: String?) -> Group {
        guard let category = category?.replacingOccurrences(of: "public.app-category.", with: "") else { return .other }
        if category.hasSuffix("games") { return .entertainment }
        switch category {
        case "developer-tools": return .developer
        case "utilities": return .utilities
        case "social-networking": return .social
        case "productivity", "business", "finance": return .productivity
        case "graphics-design": return .creativity
        case "entertainment", "music", "sports": return .entertainment
        case "photography", "video": return .photoVideo
        case "news", "reference", "education", "weather", "books", "magazines": return .reading
        default: return .other
        }
    }

    static func recommendationCategory(from info: [String: Any]) -> String? {
        let declared = info["LSApplicationCategoryType"] as? String
        if group(for: declared) != .other { return declared }

        // Editors without an App Store category often declare which formats
        // they own. Ignore formats registered only for viewing or alternate opening.
        let documents = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        var visualEditing = false
        var videoEditing = false
        for document in documents where document["CFBundleTypeRole"] as? String == "Editor" {
            guard document["LSHandlerRank"] as? String != "Alternate" else { continue }
            let types = document["LSItemContentTypes"] as? [String] ?? []
            for identifier in types {
                let type = UTType(identifier)
                let words = identifier.lowercased().split { !$0.isLetter && !$0.isNumber }
                visualEditing = visualEditing || type?.conforms(to: .image) == true
                    || words.contains("image") || words.contains("vector") || words.contains("drawing")
                videoEditing = videoEditing || type?.conforms(to: .movie) == true || words.contains("video")
            }
        }
        if visualEditing { return "public.app-category.graphics-design" }
        if videoEditing { return "public.app-category.video" }
        return declared
    }

    static func pinOrder(for category: String?, in groups: [GroupPlacement],
                         appCategories: [String: String], excluding appID: String) -> [GroupPlacement] {
        let kind = group(for: category)
        return groups.enumerated().map { index, placement in
            guard let category else { return (index: index, placement: placement, score: 0) }
            let title = placement.group.displayName.lowercased()
            let words = title.split { !$0.isLetter && !$0.isNumber }
            let namedForCategory = (kind != .other && title == kind.title) || kind.pinKeywords.contains { keyword in
                keyword.utf8.allSatisfy { $0 < 128 } ? words.contains(Substring(keyword)) : title.contains(keyword)
            }
            let members = Set(placement.group.tiles.flatMap { $0.folder?.apps ?? [$0.id] })
            var relevant = 0, classified = 0
            for member in members where member != appID {
                guard let memberCategory = appCategories[member] else { continue }
                classified += 1
                if memberCategory == category { relevant += 100 }
                else if kind != .other && group(for: memberCategory) == kind { relevant += 60 }
            }
            let score = (namedForCategory ? 120 : 0) + relevant / max(1, classified)
            return (index: index, placement: placement, score: score)
        }.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let a = lhs.placement.frame, b = rhs.placement.frame
            if a.minY != b.minY { return a.minY < b.minY }
            if a.minX != b.minX { return a.minX < b.minX }
            return lhs.index < rhs.index
        }.map(\.placement)
    }
}
