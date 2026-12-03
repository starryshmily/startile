import AppKit
import CommonCrypto
import Observation

enum AppSort: String, Codable, CaseIterable {
    case ascending, descending
    var title: String { self == .ascending ? "A–Z" : "Z–A" }
}

enum RecentInstallMode: String, Codable, CaseIterable {
    case midnight, rolling, always, off
    var title: String {
        switch self {
        case .midnight: "每天 0 点清零"
        case .rolling: "每款应用显示 24 小时"
        case .always: "一直显示，最多 5 个"
        case .off: "关闭"
        }
    }

    func includes(_ installed: Date, now: Date, calendar: Calendar) -> Bool {
        guard installed <= now else { return false }
        switch self {
        case .midnight: return installed >= calendar.startOfDay(for: now)
        case .rolling: return now.timeIntervalSince(installed) < 86_400
        case .always: return true
        case .off: return false
        }
    }
}

enum HiddenAppLevel: String, Codable { case normal, deep }

enum UnlockDuration: Int, Codable, CaseIterable {
    case five = 300, ten = 600, thirty = 1800, hour = 3600, day = 86400, week = 604800
    var title: String {
        switch self {
        case .five: "5 分钟"
        case .ten: "10 分钟"
        case .thirty: "30 分钟"
        case .hour: "1 小时"
        case .day: "一天"
        case .week: "一周"
        }
    }
}

struct UsageSample: Codable {
    let id: String
    let date: Date

    static func scores(_ samples: [Self], at now: Date, calendar: Calendar) -> [String: Double] {
        let current = Double(calendar.component(.hour, from: now)) + Double(calendar.component(.minute, from: now)) / 60
        let weekday = calendar.component(.weekday, from: now)
        var scores: [String: Double] = [:]
        for sample in samples {
            let age = now.timeIntervalSince(sample.date) / 86_400
            guard age >= 0, age <= 60 else { continue }
            let hour = Double(calendar.component(.hour, from: sample.date)) + Double(calendar.component(.minute, from: sample.date)) / 60
            let difference = abs(current - hour)
            let distance = min(difference, 24 - difference)
            let temporal = exp(-distance * distance / 5.0)
            let recency = exp(-age / 24)
            let dayWeight = calendar.component(.weekday, from: sample.date) == weekday ? 1.20 : 1
            scores[sample.id, default: 0] += (0.018 + temporal) * recency * dayWeight
        }
        return scores
    }
}

struct AppListSection: Identifiable {
    var id: String
    var apps: [AppItem]
}

@MainActor @Observable
final class AppLibrary {
    struct Preferences: Codable {
        var sort = AppSort.ascending
        var recent = RecentInstallMode.midnight
        var suggestions = true
        var suggestionLimit = 5
        var unlock = UnlockDuration.five
    }

    struct RecoveryAnswer {
        var question: String
        var answer: String
    }

    enum PasswordResult: Equatable {
        case accepted, incorrect, requiresRecovery
    }

    private struct RecoveryQuestion: Codable {
        var prompt: String
        var credential: Credential
    }

    private struct Credential: Codable {
        let salt: Data
        let check: Data

        static func make(_ text: String) -> Credential? {
            let salt = Data((0..<24).map { _ in UInt8.random(in: .min ... .max) })
            guard let check = derive(text, salt: salt) else { return nil }
            return Credential(salt: salt, check: check)
        }

        func matches(_ text: String) -> Bool {
            guard !text.isEmpty, let value = Self.derive(text, salt: salt), value.count == check.count else { return false }
            return zip(value, check).reduce(UInt8(0), { $0 | ($1.0 ^ $1.1) }) == 0
        }

        static func derive(_ password: String, salt: Data) -> Data? {
            let key = password.utf8CString
            let bytes = Array(salt)
            var output = [UInt8](repeating: 0, count: 32)
            let status = key.withUnsafeBufferPointer { pass in
                bytes.withUnsafeBufferPointer { salt in
                    output.withUnsafeMutableBufferPointer {
                        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                            pass.baseAddress,
                            pass.count - 1, salt.baseAddress, salt.count,
                            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 120_000, $0.baseAddress, $0.count)
                    }
                }
            }
            return status == kCCSuccess ? Data(output) : nil
        }
    }

    var preferences: Preferences { didSet { save(preferences, "startile.appLibrary") } }
    private(set) var hidden: [String: HiddenAppLevel] { didSet { save(hidden, "startile.hiddenApps") } }
    private(set) var samples: [UsageSample] { didSet { save(samples, "startile.usageSamples") } }
    private(set) var now = Date()
    private var normalUntil: Date? {
        didSet { defaults.set(normalUntil, forKey: "startile.normalUnlockUntil") }
    }
    var deepRevealed = false
    @ObservationIgnored private var credential: Credential?
    private var questions: [RecoveryQuestion] = [] {
        didSet { save(questions, "startile.recoveryQuestions") }
    }
    private(set) var failedAttempts = 0 {
        didSet { defaults.set(failedAttempts, forKey: "startile.failedPasswordAttempts") }
    }
    var hasRecovery: Bool { questions.count == 3 }
    @ObservationIgnored private var lastUse: [String: Date] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var ticker: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        preferences = load(Preferences.self, "startile.appLibrary") ?? Preferences()
        hidden = load([String: HiddenAppLevel].self, "startile.hiddenApps") ?? [:]
        samples = load([UsageSample].self, "startile.usageSamples") ?? []
        credential = load(Credential.self, "startile.hiddenCredential")
        questions = load([RecoveryQuestion].self, "startile.recoveryQuestions") ?? []
        failedAttempts = min(10, max(0, defaults.integer(forKey: "startile.failedPasswordAttempts")))
        if credential != nil, let saved = defaults.object(forKey: "startile.normalUnlockUntil") as? Date,
           saved > Date() { normalUntil = saved }
    }

    func startClock() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func tick(force: Bool = false) {
        let time = Date()
        if force || Int(now.timeIntervalSince1970) / 60 != Int(time.timeIntervalSince1970) / 60 { now = time }
        if let until = normalUntil, until <= time { normalUntil = nil }
    }

    var normalRevealed: Bool { normalUntil.map { $0 > Date() } ?? false }

    func record(_ id: String, at date: Date = Date()) {
        guard preferences.suggestions, lastUse[id].map({ date.timeIntervalSince($0) >= 900 }) ?? true else { return }
        lastUse[id] = date
        var next = Array(samples.filter { date.timeIntervalSince($0.date) <= 60 * 86_400 }.suffix(3999))
        next.append(UsageSample(id: id, date: date))
        samples = next
    }

    func visible(_ apps: [AppItem], search: String) -> [AppItem] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return apps.filter { hidden[$0.id] == nil } }
        let letters = term.filter { !$0.isWhitespace }
        let matches = apps.enumerated().compactMap { index, app -> (app: AppItem, tier: Int, gaps: Int, index: Int)? in
            guard hidden[app.id] != .deep else { return nil }
            let keys = app.searchNames + app.pinyinKeys
            if keys.contains(term) { return (app, 0, 0, index) }
            if keys.contains(where: { $0.hasPrefix(term) }) { return (app, 1, 0, index) }
            if keys.contains(where: { $0.contains(term) }) { return (app, 2, 0, index) }
            guard letters.count >= 2,
                  let gaps = keys.lazy.compactMap({ Self.fuzzyGaps(in: $0, matching: letters) }).min()
            else { return nil }
            return (app, 3, gaps, index)
        }
        return matches.sorted {
            (hidden[$0.app.id] == .normal ? 1 : 0, $0.tier, $0.gaps, $0.index)
                < (hidden[$1.app.id] == .normal ? 1 : 0, $1.tier, $1.gaps, $1.index)
        }.map(\.app)
    }

    private static func fuzzyGaps(in name: String, matching letters: String) -> Int? {
        var nextLetter = letters.startIndex
        var gaps = 0
        for character in name {
            if character == letters[nextLetter] {
                letters.formIndex(after: &nextLetter)
                if nextLetter == letters.endIndex { return gaps }
            } else if nextLetter != letters.startIndex {
                gaps += 1
            }
        }
        return nil
    }

    func sections(_ apps: [AppItem]) -> [AppListSection] {
        let buckets = Dictionary(grouping: apps) { app -> String in
            let transliteration = app.pinyinKeys.first ?? app.name
            guard let first = transliteration.uppercased().first,
                  first.isASCII, first.isLetter else { return "#" }
            return String(first)
        }
        let alphabet = buckets.keys.filter { $0 != "#" }.sorted(by: ordered)
        let keys = alphabet + (buckets["#"] == nil ? [] : ["#"])
        return keys.map { key in AppListSection(id: key, apps: buckets[key, default: []].sorted {
            let a = $0.pinyinKeys.first ?? $0.name
            let b = $1.pinyinKeys.first ?? $1.name
            return a == b ? ordered($0.name, $1.name) : ordered(a, b)
        }) }
    }

    private func ordered(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == (preferences.sort == .ascending ? .orderedAscending : .orderedDescending)
    }

    func recent(_ apps: [AppItem], at time: Date? = nil, calendar: Calendar = .current) -> [AppItem] {
        let time = time ?? now
        let sorted = apps.compactMap { app -> (AppItem, Date)? in
            guard hidden[app.id] == nil, let date = app.installedAt,
                  preferences.recent.includes(date, now: time, calendar: calendar) else { return nil }
            return (app, date)
        }.sorted { $0.1 == $1.1 ? $0.0.id < $1.0.id : $0.1 > $1.1 }.map(\.0)
        return preferences.recent == .always ? Array(sorted.prefix(5)) : sorted
    }

    func suggested(_ apps: [AppItem]) -> [AppItem] {
        guard preferences.suggestions else { return [] }
        let scores = UsageSample.scores(samples, at: now, calendar: .current)
        return Array(apps.filter { hidden[$0.id] == nil && scores[$0.id] != nil }.sorted {
            let a = scores[$0.id, default: 0], b = scores[$1.id, default: 0]
            return a == b ? $0.id < $1.id : a > b
        }.prefix(max(1, min(20, preferences.suggestionLimit))))
    }

    func hide(_ id: String, as level: HiddenAppLevel) { hidden[id] = level }

    func restore(_ id: String) {
        switch hidden[id] {
        case .normal where normalRevealed, .deep where deepRevealed: hidden.removeValue(forKey: id)
        default: break
        }
    }

    func revealNormal() {
        if normalRevealed || authenticate() {
            if !normalRevealed { normalUntil = Date().addingTimeInterval(Double(preferences.unlock.rawValue)) }
        }
    }

    func dismissNormal() { normalUntil = nil }

    func revealDeep() {
        if authenticate() { deepRevealed = true }
    }

    func configurePassword(_ password: String, confirmation: String) -> Bool {
        guard credential == nil else { return false }
        return replacePassword(password, confirmation: confirmation)
    }

    func verifyPassword(_ password: String) -> Bool { credential?.matches(password) == true }

    func submitPassword(_ password: String) -> PasswordResult {
        if failedAttempts >= 10, hasRecovery { return .requiresRecovery }
        if verifyPassword(password) {
            failedAttempts = 0
            return .accepted
        }
        failedAttempts = min(10, failedAttempts + 1)
        return failedAttempts >= 10 && hasRecovery ? .requiresRecovery : .incorrect
    }

    func changePassword(current: String, new: String, confirmation: String) -> Bool {
        guard submitPassword(current) == .accepted else { return false }
        return replacePassword(new, confirmation: confirmation)
    }

    func configureRecovery(_ answers: [RecoveryAnswer], password: String) -> Bool {
        guard submitPassword(password) == .accepted else { return false }
        return storeQuestions(answers)
    }

    func recoverPassword(answers: [String], new: String, confirmation: String) -> Bool {
        guard matchingRecoveryAnswer(answers) else { return false }
        return replacePassword(new, confirmation: confirmation)
    }

    private func replacePassword(_ password: String, confirmation: String) -> Bool {
        guard !password.isEmpty, password == confirmation, let made = Credential.make(password) else { return false }
        credential = made
        save(credential, "startile.hiddenCredential")
        failedAttempts = 0
        normalUntil = nil
        deepRevealed = false
        return true
    }

    private func matchingRecoveryAnswer(_ answers: [String]) -> Bool {
        guard hasRecovery, answers.count == questions.count else { return false }
        return zip(questions, answers).contains { $0.0.credential.matches(Self.normalized($0.1)) }
    }

    private func storeQuestions(_ answers: [RecoveryAnswer]) -> Bool {
        guard answers.count == 3 else { return false }
        let prompts = answers.map { $0.question.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard prompts.allSatisfy({ !$0.isEmpty && $0.count <= 120 }),
              Set(prompts.map(Self.normalized)).count == 3 else { return false }
        var next: [RecoveryQuestion] = []
        for (prompt, entry) in zip(prompts, answers) {
            let answer = Self.normalized(entry.answer)
            guard !answer.isEmpty, let check = Credential.make(answer) else { return false }
            next.append(RecoveryQuestion(prompt: prompt, credential: check))
        }
        questions = next
        return true
    }

    private static func normalized(_ answer: String) -> String {
        answer.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    func changePasswordInteractively() {
        if credential == nil { _ = createPassword(); return }
        if failedAttempts >= 10, hasRecovery { _ = recoverInteractively(); return }
        let result = PasswordPrompt.ask("修改隐藏应用密码", fields: [
            .secret("原密码"), .secret("新密码"), .secret("再次输入新密码")
        ], action: "保存", recovery: true)
        if result.button == .alertThirdButtonReturn { _ = recoverInteractively(); return }
        guard result.button == .alertFirstButtonReturn else { return }
        if !changePassword(current: result.values[0], new: result.values[1], confirmation: result.values[2]) {
            if failedAttempts > 0 { handleIncorrectPassword() }
            else { PasswordPrompt.notice("请输入两次相同的非空新密码") }
        }
    }

    func editRecoveryInteractively() {
        if credential == nil, !createPassword() { return }
        if failedAttempts >= 10, hasRecovery, !recoverInteractively() { return }
        let fields = [PasswordPrompt.Field.secret("当前密码")] + (0..<3).flatMap { index in
            [PasswordPrompt.Field(label: "问题 \(index + 1)", secure: false,
                                  value: questions.indices.contains(index) ? questions[index].prompt : ""),
             .secret("答案 \(index + 1)")]
        }
        let result = PasswordPrompt.ask("设置三个备用问题", message: "恢复密码时，答对任意一题即可。",
                                        fields: fields, action: "保存")
        guard result.button == .alertFirstButtonReturn else { return }
        let answers = (0..<3).map { RecoveryAnswer(question: result.values[$0 * 2 + 1], answer: result.values[$0 * 2 + 2]) }
        if !configureRecovery(answers, password: result.values[0]) {
            if failedAttempts > 0 { handleIncorrectPassword() }
            else { PasswordPrompt.notice("请填写三个不同的问题和对应答案") }
        }
    }

    @discardableResult
    func recoverInteractively() -> Bool {
        guard hasRecovery else {
            PasswordPrompt.notice("尚未设置备用问题", message: "此时需要原密码。解锁后可以在设置中添加备用问题。")
            return false
        }
        let fields = questions.map { PasswordPrompt.Field.secret($0.prompt) }
        let result = PasswordPrompt.ask("恢复隐藏应用密码", message: "回答下面任意一道题即可，其余可留空。",
                                        fields: fields, action: "验证答案")
        guard result.button == .alertFirstButtonReturn else { return false }
        guard matchingRecoveryAnswer(result.values) else {
            PasswordPrompt.notice("答案不正确")
            return false
        }
        let reset = PasswordPrompt.ask("设置新密码", fields: [.secret("新密码"), .secret("再次输入新密码")], action: "重设密码")
        guard reset.button == .alertFirstButtonReturn else { return false }
        if recoverPassword(answers: result.values, new: reset.values[0], confirmation: reset.values[1]) { return true }
        PasswordPrompt.notice("请输入两次相同的非空新密码")
        return false
    }

    private func createPassword() -> Bool {
        let result = PasswordPrompt.ask("设置隐藏应用密码", message: "该密码用于打开普通和深度隐藏列表。",
                                        fields: [.secret("新密码"), .secret("再输入一次")], action: "设置密码")
        guard result.button == .alertFirstButtonReturn else { return false }
        if configurePassword(result.values[0], confirmation: result.values[1]) { return true }
        PasswordPrompt.notice("请输入两次相同的非空密码")
        return false
    }

    private func authenticate() -> Bool {
        if credential == nil { return createPassword() }
        if failedAttempts >= 10, hasRecovery { return recoverInteractively() }
        let result = PasswordPrompt.ask("验证隐藏应用密码", fields: [.secret("隐藏应用密码")],
                                        action: "解锁", recovery: true)
        if result.button == .alertThirdButtonReturn { return recoverInteractively() }
        guard result.button == .alertFirstButtonReturn else { return false }
        if submitPassword(result.values[0]) == .accepted { return true }
        return handleIncorrectPassword()
    }

    @discardableResult
    private func handleIncorrectPassword() -> Bool {
        if failedAttempts >= 10, hasRecovery { return recoverInteractively() }
        PasswordPrompt.notice("密码不正确", message: failedAttempts >= 10
            ? "未设置备用问题，仍可使用正确的原密码解锁。"
            : "已连续输错 \(failedAttempts) 次。")
        return false
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
