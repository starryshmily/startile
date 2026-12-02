import AppKit
import Observation
import QuartzCore
import SwiftUI

@MainActor @Observable
final class TileDragPreview {
    struct InsertionPreview {
        let groupID: UUID
        let insertion: TileInsertion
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

    var insertionPreview: InsertionPreview?
    var groupPreview: GroupPreview?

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

    func begin(at start: CGPoint, sourceFrame: CGRect?, icon: NSImage?, outline: Bool = false) {
        guard !active else { return }
        active = true
        let source = sourceFrame ?? CGRect(x: start.x - 27, y: start.y - 27, width: 54, height: 54)
        grabOffset = CGPoint(x: source.midX - start.x, y: source.midY - start.y)
        ghostSize = source.size
        surface?.begin(icon: icon, size: ghostSize, outline: outline)
    }

    func follow(_ pointer: CGPoint) {
        ghostCenter = CGPoint(x: pointer.x + grabOffset.x, y: pointer.y + grabOffset.y)
        surface?.move(to: ghostCenter)
    }

    func highlight(_ frame: CGRect?) {
        surface?.highlight(frame)
    }

    func finish(at frame: CGRect? = nil, folding: Bool = false, animate: Bool = false) {
        showsFolderBoard = false
        insertionPreview = nil
        groupPreview = nil
        active = false
        surface?.highlight(nil)
        if let frame, animate { surface?.settle(at: frame, folding: folding) }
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

    func begin(icon: NSImage?, size: CGSize, outline: Bool) {
        animationID = UUID()
        card.removeAllAnimations()
        withoutImplicitAnimations {
            let accent = NSColor.controlAccentColor
            card.isHidden = true
            card.opacity = 1
            card.transform = CATransform3DIdentity
            card.bounds = CGRect(origin: .zero, size: size)
            card.backgroundColor = outline ? accent.withAlphaComponent(0.11).cgColor
                : NSColor.windowBackgroundColor.withAlphaComponent(0.93).cgColor
            card.borderWidth = outline ? 2 : 1
            card.borderColor = accent.withAlphaComponent(outline ? 0.8 : 0.30).cgColor
            card.shadowOpacity = outline ? 0 : 0.32
            let iconSide = max(6, min(46, min(size.width, size.height) * 0.67))
            image.frame = CGRect(x: (size.width - iconSide) / 2, y: (size.height - iconSide) / 2,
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

    func settle(at frame: CGRect, folding: Bool) {
        let start = card.position
        let end = layerPoint(CGPoint(x: frame.midX, y: frame.midY))
        let duration = folding ? 0.25 : 0.19
        let id = UUID()
        animationID = id
        let position = CAKeyframeAnimation(keyPath: "position")
        if folding {
            let path = CGMutablePath()
            path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2, y: max(start.y, end.y) + 20))
            position.path = path
            position.calculationMode = .paced
        } else {
            position.values = [NSValue(point: start), NSValue(point: end)]
        }
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        let x = folding ? 0.14 : max(0.35, min(1.4, frame.width / max(1, card.bounds.width)))
        let y = folding ? 0.14 : max(0.35, min(1.4, frame.height / max(1, card.bounds.height)))
        shrink.toValue = NSValue(caTransform3D: CATransform3DMakeScale(x, y, 1))
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 0.9, 0]
        fade.keyTimes = [0, 0.65, 1]
        for animation in [position, shrink, fade] { animation.duration = duration }
        let motion = CAAnimationGroup()
        motion.animations = [position, shrink, fade]
        motion.duration = duration
        motion.timingFunction = CAMediaTimingFunction(controlPoints: 0.20, 0.66, 0.30, 1)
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
