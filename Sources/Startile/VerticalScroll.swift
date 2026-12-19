import Observation
import SwiftUI

/// An overlay scrollbar whose visibility follows this scroll view rather than
/// the system-wide "Always show scroll bars" setting.
struct VerticalScroll<Content: View>: View {
    var proximityWidth: CGFloat = 17
    var edgeScroll: Int = 0
    var fadesTop = false
    var softensFolderEdges = false
    private let folderTopFadeHeight: CGFloat = 40
    @ViewBuilder let content: () -> Content
    @State private var position = ScrollPosition()
    @State private var indicator = ScrollIndicatorState()
    @State private var isScrolled = false
    @State private var hasMoreBelow = false

    var body: some View {
        ScrollView(.vertical) {
            content()
                .background { NativeScrollerSuppressor().frame(width: 0, height: 0).allowsHitTesting(false) }
        }
            .scrollIndicators(.never)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { indicator.viewportWidth = $0 }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let width = indicator.viewportWidth
                    indicator.setHovered(point.x >= max(0, width - proximityWidth) && point.x <= width)
                case .ended: indicator.setHovered(false)
                }
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                (fadesTop || softensFolderEdges) && geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, scrolled in isScrolled = scrolled }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                softensFolderEdges && geometry.contentSize.height - geometry.visibleRect.maxY > 1
            } action: { _, more in hasMoreBelow = more }
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(content: geometry.contentSize.height, viewport: geometry.containerSize.height,
                              offset: max(0, geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { _, current in
                indicator.update(current)
            }
            .onScrollPhaseChange { _, phase in
                if phase != .idle { indicator.showDuringScroll() }
            }
            .modifier(ScrollTopMask(enabled: fadesTop || softensFolderEdges, scrolled: isScrolled,
                                    height: softensFolderEdges ? folderTopFadeHeight : 44, fadesBottom: hasMoreBelow))
            .overlay(alignment: .top) {
                if softensFolderEdges {
                    Rectangle().fill(.ultraThinMaterial)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                     .init(color: .black, location: 0.32),
                                                     .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                     .init(color: .black, location: 0.07),
                                                     .init(color: .black, location: 0.93),
                                                     .init(color: .clear, location: 1)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(height: folderTopFadeHeight)
                        .opacity(isScrolled ? 0.22 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .trailing) {
                ScrollIndicator(state: indicator, width: proximityWidth) { position.scrollTo(y: $0) }
            }
            .task(id: edgeScroll) {
                guard edgeScroll != 0 else { return }
                while !Task.isCancelled {
                    let metrics = indicator.metrics
                    let next = min(metrics.range, max(0, metrics.offset + CGFloat(edgeScroll) * 14))
                    if next != metrics.offset { position.scrollTo(y: next) }
                    do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                }
            }
            .onDisappear { indicator.reset() }
    }
}

private struct ScrollTopMask: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let enabled: Bool
    let scrolled: Bool
    let height: CGFloat
    let fadesBottom: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.mask {
                ScrollTopGradient(isFaded: scrolled, height: height, fadesBottom: fadesBottom)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: scrolled)
            }
        } else {
            content
        }
    }
}

struct ScrollTopGradient: View {
    let isFaded: Bool
    var height: CGFloat = 44
    var fadesBottom = false

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(stops: [
                .init(color: .black.opacity(isFaded ? 0 : 1), location: 0),
                .init(color: .black.opacity(isFaded ? 0.17 : 1), location: 0.22),
                .init(color: .black.opacity(isFaded ? 0.57 : 1), location: 0.51),
                .init(color: .black.opacity(isFaded ? 0.91 : 1), location: 0.79),
                .init(color: .black, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .frame(height: height)
            Rectangle().fill(.black)
            if fadesBottom {
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black.opacity(0.89), location: 0.25),
                    .init(color: .black.opacity(0.59), location: 0.50),
                    .init(color: .black.opacity(0.21), location: 0.78),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .frame(height: 20)
            }
        }
    }
}

private struct ScrollIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let state: ScrollIndicatorState
    let width: CGFloat
    let scrollTo: (CGFloat) -> Void
    @State private var dragStart: CGFloat?

    var body: some View {
        let metrics = state.metrics
        let visible = state.hovered || state.scrolling || dragStart != nil
        if metrics.range > 1 {
            GeometryReader { proxy in
                let track = max(1, proxy.size.height - 12)
                let thumb = min(track, max(28, track * metrics.viewport / max(1, metrics.content)))
                let travel = max(1, track - thumb)
                let offset = min(1, metrics.offset / metrics.range) * travel
                Color.clear
                    .overlay(alignment: .topTrailing) {
                        Capsule()
                            .fill(.primary.opacity(state.hovered || dragStart != nil ? 0.50 : 0.36))
                            .frame(width: 7, height: thumb)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { value in
                                    if dragStart == nil { dragStart = state.metrics.offset }
                                    guard let dragStart else { return }
                                    let next = dragStart + value.translation.height / travel * metrics.range
                                    scrollTo(min(metrics.range, max(0, next)))
                                }
                                .onEnded { _ in dragStart = nil; state.showDuringScroll() })
                            .offset(y: 6 + offset)
                    }
            }
            .frame(width: width)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: visible)
            .accessibilityHidden(true)
            .onDisappear { dragStart = nil }
        }
    }
}

/// Scroll offsets are observed only by the indicator, so scrolling does not
/// invalidate the scroll view's content.
@MainActor @Observable
private final class ScrollIndicatorState {
    private(set) var metrics = ScrollMetrics()
    private(set) var hovered = false
    private(set) var scrolling = false
    @ObservationIgnored var viewportWidth: CGFloat = 0
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var hideDeadline = ContinuousClock.now

    func setHovered(_ value: Bool) {
        if hovered != value { hovered = value }
    }

    func update(_ current: ScrollMetrics) {
        let moved = abs(metrics.offset - current.offset) > 0.25
        metrics = current
        if moved { showDuringScroll() }
    }

    func reset() {
        hideTask?.cancel()
        hideTask = nil
        hovered = false
        scrolling = false
    }

    func showDuringScroll() {
        hideDeadline = ContinuousClock.now + .milliseconds(850)
        guard hideTask == nil else { return }
        scrolling = true
        hideTask = Task {
            while !Task.isCancelled {
                let deadline = hideDeadline
                do { try await Task.sleep(until: deadline, clock: .continuous) }
                catch { return }
                if hideDeadline == deadline {
                    scrolling = false
                    hideTask = nil
                    return
                }
            }
        }
    }
}

private struct ScrollMetrics: Equatable {
    var content: CGFloat = 0
    var viewport: CGFloat = 0
    var offset: CGFloat = 0
    var range: CGFloat { max(0, content - viewport) }
}


/// SwiftUI can host an AppKit scroller on macOS. Suppress that scroller as well
/// so the system's persistent track does not compete with our overlay.
private struct NativeScrollerSuppressor: NSViewRepresentable {
    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context: Context) { view.suppressAfterLayout() }

    final class Marker: NSView {
        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            suppressAfterLayout()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            suppressAfterLayout()
        }

        func suppressAfterLayout() {
            DispatchQueue.main.async { [weak self] in
                guard let scroll = self?.enclosingScrollView else { return }
                if scroll.hasVerticalScroller { scroll.hasVerticalScroller = false }
                if scroll.hasHorizontalScroller { scroll.hasHorizontalScroller = false }
            }
        }
    }
}
