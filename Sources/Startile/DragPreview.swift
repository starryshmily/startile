import AppKit
import Observation
import QuartzCore
import SwiftUI

@MainActor @Observable
final class TileDragPreview {
    struct InsertionPreview {
        let groupID: UUID
        let insertion: TileInsertion
        var cell: TileCell? = nil
        let tileID: String
        let sourceGroup: UUID?
        let entryPoint: CGPoint
        let placements: [UUID: GroupPlacement]
    }

    var showsFolderBoard = false
    struct GroupPreview {
        let source: UUID
        let target: UUID
        let placements: [UUID: GroupPlacement]
    }

    struct FolderTarget: Equatable {
        let groupID: UUID
        let tileID: String
    }

    private(set) var destinationFolder: FolderTarget?
    private(set) var incomingItem: String?
    var destinationInsertion: Int?
    var folderScrollDirection = 0
    @ObservationIgnored var destinationGridFrame: CGRect = .zero
    @ObservationIgnored var destinationPanelFrame: CGRect = .zero
    @ObservationIgnored var destinationColumns: FolderPanelLayout?
    @ObservationIgnored var destinationItems: [String] = []
    @ObservationIgnored var enteredDestination = false
    @ObservationIgnored private var folderExitTask: Task<Void, Never>?
    @ObservationIgnored private(set) var pointer = CGPoint.zero

    func watchFolderExit(outside: Bool, action: @escaping @MainActor () -> Void) {
        if !outside {
            folderExitTask?.cancel()
            folderExitTask = nil
            return
        }
        guard folderExitTask == nil else { return }
        folderExitTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            guard let self, self.active else { return }
            self.folderExitTask = nil
            action()
        }
    }

    func clearDestination() {
        destinationFolder = nil
        incomingItem = nil
        destinationInsertion = nil
        folderScrollDirection = 0
        destinationGridFrame = .zero
        destinationPanelFrame = .zero
        destinationColumns = nil
        destinationItems = []
        enteredDestination = false
        hoverFolder(nil)
    }

    private(set) var armedFolder: FolderTarget?
    private(set) var receivingFolder: FolderTarget?
    @ObservationIgnored private var hoveredFolder: FolderTarget?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    @ObservationIgnored private var receiptTask: Task<Void, Never>?

    struct FolderReorder {
        let source: String
        let order: [String]
        let point: CGPoint
        let destination: CGRect?
    }

    var folderReorder: FolderReorder?
    @ObservationIgnored var folderGridFrame: CGRect = .zero

    func reorderFolderPreview(source: String, items: [String], layout: FolderPanelLayout, at point: CGPoint,
                              final: Bool = false) {
        let previous = folderReorder
        if !final, let previous, hypot(previous.point.x - point.x, previous.point.y - point.y) < 5 { return }
        let order = previous?.order ?? items
        guard let from = order.firstIndex(of: source),
              let destination = layout.nearestSlot(to: point, in: folderGridFrame, count: order.count) else { return }
        var next = order
        if destination != from {
            next.remove(at: from)
            next.insert(source, at: destination)
        }
        if previous == nil || next != order {
            folderReorder = FolderReorder(source: source, order: next, point: point,
                                          destination: layout.slotFrame(destination, in: folderGridFrame))
        }
    }

    var insertionPreview: InsertionPreview?
    var appMergeTarget: FolderTarget?
    @ObservationIgnored var firstColumnMergeReach: (target: FolderTarget, frame: CGRect)?
    @ObservationIgnored private var pendingAppMerge: FolderTarget?
    @ObservationIgnored private var appMergeTask: Task<Void, Never>?

    func cancelAppMergePause() {
        appMergeTask?.cancel()
        appMergeTask = nil
        pendingAppMerge = nil
    }

    func waitForAppMerge(_ target: FolderTarget, activate: @escaping @MainActor () -> Void) {
        guard pendingAppMerge != target else { return }
        cancelAppMergePause()
        pendingAppMerge = target
        appMergeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            guard let self, self.active else { return }
            self.pendingAppMerge = nil
            activate()
        }
    }
    var groupPreview: GroupPreview?
    var batch: [TileSelection] = []
    @ObservationIgnored var batchContainsFolder = false

    @ObservationIgnored private(set) var active = false
    @ObservationIgnored var canvasOrigin = CGPoint.zero
    @ObservationIgnored var pageCanvasOrigins: [UUID: CGPoint] = [:]
    @ObservationIgnored var canvasScale: CGFloat = 1
    @ObservationIgnored var folderFrame: CGRect = .zero
    @ObservationIgnored var boardFrame: CGRect = .zero
    @ObservationIgnored var titleFrames: [UUID: CGRect] = [:]
    @ObservationIgnored var allowsTitleClicks = true
    @ObservationIgnored weak var surface: DragSurface?
    @ObservationIgnored private var grabOffset = CGPoint.zero
    @ObservationIgnored private var ghostSize = CGSize(width: 54, height: 54)
    @ObservationIgnored private(set) var ghostCenter = CGPoint.zero

    func begin(at start: CGPoint, sourceFrame: CGRect?, icon: NSImage?, outline: Bool = false,
               snapshot: (() -> NSImage?)? = nil) {
        guard !active else { return }
        active = true
        let source = sourceFrame ?? CGRect(x: start.x - 27, y: start.y - 27, width: 54, height: 54)
        grabOffset = CGPoint(x: source.midX - start.x, y: source.midY - start.y)
        ghostSize = source.size
        let full = snapshot?()
        surface?.begin(icon: full ?? icon, size: ghostSize, outline: outline, fullArtwork: full != nil)
    }

    func follow(_ pointer: CGPoint) {
        self.pointer = pointer
        ghostCenter = CGPoint(x: pointer.x + grabOffset.x, y: pointer.y + grabOffset.y)
        surface?.move(to: ghostCenter)
    }

    func attract(to frame: CGRect?) {
        guard let frame else { surface?.move(to: ghostCenter); return }
        let dx = frame.midX - ghostCenter.x, dy = frame.midY - ghostCenter.y
        let distance = hypot(dx, dy)
        let reach = min(62, max(26, min(frame.width, frame.height) * 0.72))
        let pull = min(0.32, max(0, 1 - distance / reach) * 0.42)
        surface?.move(to: CGPoint(x: ghostCenter.x + dx * pull, y: ghostCenter.y + dy * pull))
    }

    func highlight(_ frame: CGRect?) {
        surface?.highlight(frame)
    }

    func hoverFolder(_ target: FolderTarget?, item: String? = nil) {
        guard hoveredFolder != target else { return }
        hoverTask?.cancel()
        hoveredFolder = target
        armedFolder = nil
        if let target {
            hoverTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let self, self.active, self.hoveredFolder == target else { return }
                self.armedFolder = target
                guard let item else { return }
                do { try await Task.sleep(for: .milliseconds(260)) } catch { return }
                guard self.active, self.hoveredFolder == target else { return }
                self.incomingItem = item
                self.destinationFolder = target
                self.surface?.highlight(nil)
            }
        }
    }

    func receiveInFolder(_ target: FolderTarget) {
        receiptTask?.cancel()
        receivingFolder = target
        receiptTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(275)) } catch { return }
            self?.receivingFolder = nil
        }
    }

    func finish(at frame: CGRect? = nil, folding: Bool = false, animate: Bool = false, bouncing: Bool = false) {
        watchFolderExit(outside: false) {}
        clearDestination()
        showsFolderBoard = false
        folderReorder = nil
        insertionPreview = nil
        appMergeTarget = nil
        firstColumnMergeReach = nil
        cancelAppMergePause()
        groupPreview = nil
        batch = []
        batchContainsFolder = false
        active = false
        hoverFolder(nil)
        surface?.highlight(nil)
        if let frame, animate { surface?.settle(at: frame, folding: folding, bouncing: bouncing) }
        else { surface?.clear() }
    }

    func canvasPoint(_ position: CGPoint) -> CGPoint {
        CGPoint(x: (position.x - canvasOrigin.x) / canvasScale,
                y: (position.y - canvasOrigin.y) / canvasScale)
    }

    func targetFrame(_ frame: CGRect) -> CGRect {
        CGRect(x: canvasOrigin.x + frame.minX * canvasScale,
               y: canvasOrigin.y + frame.minY * canvasScale,
               width: frame.width * canvasScale, height: frame.height * canvasScale)
    }
}

struct DragPreview: NSViewRepresentable {
    let preview: TileDragPreview

    func makeNSView(context: Context) -> DragSurface {
        let view = DragSurface()
        preview.surface = view
        return view
    }

    func updateNSView(_ view: DragSurface, context: Context) {
        if preview.surface !== view { preview.surface = view }
    }
}

/// The dragged card is a layer whose position is updated by pointer events. It
/// doesn't invalidate the SwiftUI board or depend on any grid coordinates.
final class DragSurface: NSView {
    private let card = CALayer()
    private let image = CALayer()
    private let halo = CALayer()
    private var lastHighlight: CGRect?
    private var animationID = UUID()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        halo.cornerRadius = 10
        halo.borderWidth = 2
        card.cornerRadius = 10
        card.shadowColor = NSColor.black.cgColor
        card.shadowOffset = CGSize(width: 0, height: -3)
        card.shadowRadius = 6
        image.contentsGravity = .resizeAspect
        card.addSublayer(image)
        layer?.addSublayer(halo)
        layer?.addSublayer(card)
        clear()
        highlight(nil)
        halo.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func begin(icon: NSImage?, size: CGSize, outline: Bool, fullArtwork: Bool) {
        animationID = UUID()
        card.removeAllAnimations()
        withoutImplicitAnimations {
            let accent = NSColor.controlAccentColor
            card.isHidden = true
            card.opacity = 1
            card.transform = CATransform3DIdentity
            card.bounds = CGRect(origin: .zero, size: size)
            card.backgroundColor = fullArtwork ? NSColor.clear.cgColor : outline ? accent.withAlphaComponent(0.11).cgColor
                : NSColor.windowBackgroundColor.withAlphaComponent(0.93).cgColor
            card.borderWidth = fullArtwork ? 0 : outline ? 2 : 1
            card.borderColor = accent.withAlphaComponent(outline ? 0.8 : 0.30).cgColor
            card.shadowOpacity = outline ? 0 : 0.32
            let iconSide = max(6, min(46, min(size.width, size.height) * 0.67))
            image.frame = fullArtwork ? card.bounds
                : CGRect(x: (size.width - iconSide) / 2, y: (size.height - iconSide) / 2,
                         width: iconSide, height: iconSide)
            image.contentsScale = window?.backingScaleFactor ?? 2
            image.contents = icon?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    func move(to center: CGPoint) {
        withoutImplicitAnimations {
            card.position = layerPoint(center)
            card.isHidden = false
        }
    }

    func highlight(_ frame: CGRect?) {
        guard lastHighlight != frame else { return }
        lastHighlight = frame
        withoutImplicitAnimations {
            halo.isHidden = frame == nil
            if let frame {
                let accent = NSColor.controlAccentColor
                halo.borderColor = accent.withAlphaComponent(0.92).cgColor
                halo.backgroundColor = accent.withAlphaComponent(0.21).cgColor
                halo.frame = CGRect(x: frame.minX, y: bounds.height - frame.maxY,
                                    width: frame.width, height: frame.height)
            }
        }
    }

    func settle(at frame: CGRect, folding: Bool, bouncing: Bool) {
        let start = card.position
        let end = layerPoint(CGPoint(x: frame.midX, y: frame.midY))
        let duration = folding ? 0.28 : bouncing ? 0.32 : 0.19
        let id = UUID()
        animationID = id
        let position = CAKeyframeAnimation(keyPath: "position")
        if bouncing {
            position.values = [NSValue(point: start),
                               NSValue(point: CGPoint(x: end.x + (end.x - start.x) * 0.07,
                                                      y: end.y + (end.y - start.y) * 0.07)),
                               NSValue(point: end)]
            position.keyTimes = [0, 0.72, 1]
        } else {
            position.values = [NSValue(point: start), NSValue(point: end)]
        }
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        let x = folding ? 0.08 : max(0.35, min(1.4, frame.width / max(1, card.bounds.width)))
        let y = folding ? 0.08 : max(0.35, min(1.4, frame.height / max(1, card.bounds.height)))
        shrink.toValue = NSValue(caTransform3D: CATransform3DMakeScale(x, y, 1))
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = folding ? [1, 0.88, 0] : [1, 0.75, 0]
        fade.keyTimes = folding ? [0, 0.72, 1] : [0, 0.65, 1]
        for animation in [position, shrink, fade] { animation.duration = duration }
        let motion = CAAnimationGroup()
        motion.animations = [position, shrink, fade]
        motion.duration = duration
        motion.timingFunction = folding
            ? CAMediaTimingFunction(controlPoints: 0.52, 0.04, 0.79, 0.75)
            : CAMediaTimingFunction(controlPoints: 0.20, 0.66, 0.30, 1)
        withoutImplicitAnimations {
            card.position = end
            card.opacity = 0
            card.add(motion, forKey: "drop")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.animationID == id else { return }
            self.clear()
        }
    }

    func clear() {
        animationID = UUID()
        card.removeAllAnimations()
        withoutImplicitAnimations {
            card.isHidden = true
            image.contents = nil
        }
    }

    private func layerPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }

    private func withoutImplicitAnimations(_ update: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        update()
        CATransaction.commit()
    }
}
