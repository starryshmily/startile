import AppKit

enum HotCorner: String, CaseIterable, Codable {
    case off, topLeft, topRight, bottomLeft, bottomRight
    var title: String {
        switch self {
        case .off: "关闭"
        case .topLeft: "左上角"
        case .topRight: "右上角"
        case .bottomLeft: "左下角"
        case .bottomRight: "右下角"
        }
    }
}

struct TriggerRegion: Codable, Equatable {
    var width = 8
    var height = 8
    var horizontalInset = 0
    var verticalInset = 0

    func rect(from corner: HotCorner, in frame: CGRect) -> CGRect {
        let left = corner == .bottomLeft || corner == .topLeft
        let bottom = corner == .bottomLeft || corner == .bottomRight
        let w = min(frame.width, CGFloat(max(1, width)))
        let h = min(frame.height, CGFloat(max(1, height)))
        let dx = min(frame.width - w, CGFloat(max(0, horizontalInset)))
        let dy = min(frame.height - h, CGFloat(max(0, verticalInset)))
        return CGRect(x: left ? frame.minX + dx : frame.maxX - dx - w,
                      y: bottom ? frame.minY + dy : frame.maxY - dy - h,
                      width: w, height: h)
    }
}

/// Toggles the launcher when the pointer is pushed into a screen corner.
/// Driven by mouse-move events, so it costs nothing while the pointer is still.
@MainActor
final class HotCornerWatcher {
    private var monitors: [Any] = []
    private var dwell: DispatchWorkItem?
    private var armed = true
    var corner: HotCorner = .off { didSet { update() } }
    var region = TriggerRegion()
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    private func update() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        dwell?.cancel()
        dwell = nil
        armed = true
        guard corner != .off else { return }
        // Global events come from other apps; the local monitor covers the launcher itself.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
            self?.check()
            return event
        }) { monitors.append(m) }
    }

    /// Distance from the pointer to the watched corner of the screen it's on. With several
    /// displays, a corner that touches another display doesn't count: the pointer passes
    /// through it instead of stopping there.
    private func distance() -> CGFloat {
        let p = NSEvent.mouseLocation
        let screens = NSScreen.screens.map(\.frame)
        guard let frame = screens.first(where: { NSMouseInRect(p, $0, false) }),
              corner != .off else { return .infinity }
        if region.horizontalInset == 0, region.verticalInset == 0,
           !Self.isOuterCorner(corner, of: frame, among: screens) { return .infinity }
        let rect = region.rect(from: corner, in: frame)
        return max(0, rect.minX - p.x, p.x - rect.maxX, rect.minY - p.y, p.y - rect.maxY)
    }

    nonisolated static func point(of corner: HotCorner, in f: CGRect) -> CGPoint? {
        switch corner {
        case .topLeft: CGPoint(x: f.minX, y: f.maxY)
        case .topRight: CGPoint(x: f.maxX, y: f.maxY)
        case .bottomLeft: CGPoint(x: f.minX, y: f.minY)
        case .bottomRight: CGPoint(x: f.maxX, y: f.minY)
        case .off: nil
        }
    }

    /// Whether no other display lies just past the corner, sideways or up/down from it.
    nonisolated static func isOuterCorner(_ corner: HotCorner, of frame: CGRect, among screens: [CGRect]) -> Bool {
        guard let c = point(of: corner, in: frame) else { return false }
        let left = corner == .topLeft || corner == .bottomLeft
        let top = corner == .topLeft || corner == .topRight
        // Points one step outside the screen next to the corner, still level with its edge.
        let inX: CGFloat = left ? 1 : -1, inY: CGFloat = top ? -1 : 1
        let beyond = [
            CGPoint(x: c.x - inX * 2, y: c.y + inY * 2),  // sideways
            CGPoint(x: c.x + inX * 2, y: c.y - inY * 2),  // up or down
            CGPoint(x: c.x - inX * 2, y: c.y - inY * 2),  // diagonally
        ]
        return !screens.contains { other in other != frame && beyond.contains { other.contains($0) } }
    }

    private func check() {
        let d = distance()
        if d == 0 {
            guard armed, dwell == nil else { return }
            // A short dwell, so flicking across the corner doesn't trigger it.
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.dwell = nil
                if self.armed, self.distance() == 0 {
                    self.armed = false
                    self.action()
                }
            }
            dwell = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        } else {
            dwell?.cancel()
            dwell = nil
            if d > 30 { armed = true }
        }
    }
}
