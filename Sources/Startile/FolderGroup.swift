import AppKit

enum FolderGroup {
    private static let prefix = "startile.file:"

    static func tiles(in directory: URL) throws -> [BoardTile] {
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])
        return entries.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }.prefix(250).map { BoardTile(id: prefix + $0.path) }
    }

    static func url(for id: String) -> URL? {
        guard id.hasPrefix(prefix) else { return nil }
        let path = String(id.dropFirst(prefix.count))
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }
}
