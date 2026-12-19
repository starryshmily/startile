import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers

struct TileDetails: Codable {
    enum Icon: String, Codable { case website, lettering, custom }
    var name: String?
    var mode: Icon = .website
    var favicon: Data?
    var custom: Data?
    var caption = ""
    var color = "3265BC"

    var isValid: Bool {
        (name?.count ?? 0) <= 200 && caption.count <= 8 && color.count == 6
            && UInt32(color, radix: 16) != nil
            && (favicon?.count ?? 0) <= 160_000 && (custom?.count ?? 0) <= 160_000
    }
}

@MainActor @Observable
final class TileCatalog {
    private(set) var entries: [String: TileDetails] = [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: "startile.tileDetails") }
    }
    @ObservationIgnored private var images: [Data: NSImage] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: "startile.tileDetails"),
           let saved = try? JSONDecoder().decode([String: TileDetails].self, from: data) { entries = saved }
    }

    func update(_ id: String, _ body: (inout TileDetails) -> Void) {
        body(&entries[id, default: TileDetails()])
    }

    func merge(_ metadata: [String: TileDetails]) {
        entries.merge(metadata) { _, new in new }
    }

    func image(for data: Data?) -> NSImage? {
        guard let data else { return nil }
        if let image = images[data] { return image }
        guard let image = NSImage(data: data) else { return nil }
        if images.count > 100 { images.removeAll() }
        images[data] = image
        return image
    }

    func rename(_ id: String, originalName: String) {
        guard let text = Self.prompt("重命名磁贴", value: entries[id]?.name ?? originalName,
                                     placeholder: "留空可隐藏名称", originalName: originalName) else { return }
        let normalizedOriginal = originalName.trimmingCharacters(in: .whitespacesAndNewlines)
        let alias = text == normalizedOriginal ? nil : String(text.prefix(200))
        guard entries[id]?.name != alias else { return }
        update(id) { $0.name = alias }
    }

    func lettering(for id: String) {
        let current = entries[id] ?? TileDetails()
        let alert = NSAlert()
        alert.messageText = "文字图标"
        let edit = NSTextField(frame: NSRect(x: 0, y: 0, width: 198, height: 27))
        edit.placeholderString = "图标上的文字"
        edit.stringValue = current.caption
        let color = NSColorWell(frame: NSRect(x: 208, y: 0, width: 42, height: 27))
        color.color = WebTile.color(from: current.color)
        let controls = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 28))
        controls.addSubview(edit)
        controls.addSubview(color)
        alert.accessoryView = controls
        alert.window.initialFirstResponder = edit
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        update(id) {
            $0.mode = .lettering
            $0.caption = String(edit.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))
            $0.color = WebTile.hex(from: color.color)
        }
    }

    func selectImage(for id: String) throws {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 15_000_000, let result = WebTile.thumbnail(try Data(contentsOf: url)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        update(id) { $0.mode = .custom; $0.custom = result }
    }

    func fetchIcon(for id: String) {
        guard let url = WebTile.url(for: id) else { return }
        Task {
            if let data = await WebTile.downloadIcon(for: url), let result = WebTile.thumbnail(data) {
                update(id) { $0.favicon = result }
            }
        }
    }

    static func prompt(_ title: String, value: String = "", placeholder: String, originalName: String? = nil) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let text = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 26))
        text.placeholderString = placeholder
        text.stringValue = value
        if let originalName {
            let reset = TileNameResetButton(field: text, originalName: originalName)
            let controls = NSStackView(views: [text, reset])
            controls.spacing = 8
            reset.widthAnchor.constraint(equalToConstant: 26).isActive = true
            reset.heightAnchor.constraint(equalToConstant: 26).isActive = true
            text.widthAnchor.constraint(equalToConstant: 256).isActive = true
            controls.frame.size = controls.fittingSize
            alert.accessoryView = controls
        } else {
            alert.accessoryView = text
        }
        alert.window.initialFirstResponder = text
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return text.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private final class TileNameResetButton: NSButton {
    private weak var field: NSTextField?
    private let originalName: String

    init(field: NSTextField, originalName: String) {
        self.field = field
        self.originalName = originalName
        super.init(frame: .zero)
        let label = "恢复初始名称"
        image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: label)
        imagePosition = .imageOnly
        bezelStyle = .circular
        toolTip = label
        setAccessibilityLabel(label)
        target = self
        action = #selector(restore)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func restore() {
        guard let field else { return }
        window?.makeFirstResponder(nil)
        field.stringValue = originalName
        window?.makeFirstResponder(field)
    }
}

enum WebTile {
    private static let prefix = "startile.web:"

    static func id(for text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), isWeb(url), url.absoluteString.count < 2000 else { return nil }
        return prefix + url.absoluteString
    }

    static func url(for id: String) -> URL? {
        guard id.hasPrefix(prefix), let url = URL(string: String(id.dropFirst(prefix.count))), isWeb(url) else { return nil }
        return url
    }

    private static func isWeb(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    static func downloadIcon(for url: URL) async -> Data? {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 7
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var candidates: [URL] = []
        if let (data, final) = await receive(url, through: session, limit: 256_000),
           let html = String(data: data, encoding: .utf8) {
            candidates = declaredIcons(in: html, page: final)
        }
        var origin = URLComponents(url: url, resolvingAgainstBaseURL: false)
        origin?.path = "/favicon.ico"
        origin?.query = nil
        origin?.fragment = nil
        if let fallback = origin?.url { candidates.append(fallback) }
        for candidate in candidates.prefix(4) {
            if let (bytes, _) = await receive(candidate, through: session, limit: 200_000),
               CGImageSourceCreateWithData(bytes as CFData, nil) != nil { return bytes }
        }
        return nil
    }

    static func declaredIcons(in html: String, page: URL) -> [URL] {
        let links = html.matches(of: #/(?is)<link\s+[^>]+>/#)
        return links.compactMap { token in
            let fields = String(token.output).matches(of: #/(?i)(rel|href)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/#)
            var attributes: [String: String] = [:]
            for field in fields { attributes[field.1.lowercased()] = String(field.2 ?? field.3 ?? field.4 ?? "") }
            guard let relation = attributes["rel"]?.lowercased(), relation.contains("icon"),
                  let href = attributes["href"], let resolved = URL(string: href, relativeTo: page)?.absoluteURL,
                  isWeb(resolved), resolved.host?.lowercased() == page.host?.lowercased() else { return nil }
            return resolved
        }
    }

    private static func receive(_ url: URL, through session: URLSession, limit: Int) async -> (Data, URL)? {
        guard let (bytes, response) = try? await session.bytes(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let final = http.url, isWeb(final) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                if data.count == limit { return nil }
                data.append(byte)
            }
            return (data, final)
        } catch { return nil }
    }

    static func thumbnail(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 128
              ] as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func color(from hex: String) -> NSColor {
        let bits = UInt32(hex, radix: 16) ?? 0x3265BC
        return NSColor(srgbRed: Double((bits >> 16) & 255) / 255,
                       green: Double((bits >> 8) & 255) / 255, blue: Double(bits & 255) / 255, alpha: 1)
    }

    static func hex(from color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "3265BC" }
        return String(format: "%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
    }
}
