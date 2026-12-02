import SwiftUI

/// An overlay scrollbar whose visibility follows this scroll view rather than
/// the system-wide "Always show scroll bars" setting.
struct VerticalScroll<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var proximityWidth: CGFloat = 17
    var edgeScroll: Int = 0
    @ViewBuilder let content: () -> Content
    @State private var position = ScrollPosition()
    @State private var metrics = ScrollMetrics()
    @State private var hovered = false
    @State private var viewportWidth: CGFloat = 0
    @State private var scrolling = false
    @State private var dragStart: CGFloat?
    @State private var hideTask: Task<Void, Never>?
    @State private var hideDeadline = ContinuousClock.now

    var body: some View {
        ScrollView(.vertical) {
            content()
                .background { NativeScrollerSuppressor().frame(width: 0, height: 0).allowsHitTesting(false) }
        }
            .scrollIndicators(.never)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    hovered = point.x >= max(0, viewportWidth - proximityWidth) && point.x <= viewportWidth
                case .ended: hovered = false
                }
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(content: geometry.contentSize.height, viewport: geometry.containerSize.height,
                              offset: max(0, geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { old, current in
                metrics = current
                if abs(old.offset - current.offset) > 0.25 { showDuringScroll() }
            }
            .onScrollPhaseChange { _, phase in
                if phase != .idle { showDuringScroll() }
            }
            .overlay(alignment: .trailing) {
                if metrics.range > 1 { scrollbar }
            }
            .task(id: edgeScroll) {
                guard edgeScroll != 0 else { return }
                while !Task.isCancelled {
                    let next = min(metrics.range, max(0, metrics.offset + CGFloat(edgeScroll) * 14))
                    if next != metrics.offset { position.scrollTo(y: next) }
                    do { try await Task.sleep(for: .milliseconds(65)) } catch { return }
                }
            }
            .onDisappear {
                hideTask?.cancel()
                hideTask = nil
                hovered = false
                scrolling = false
                dragStart = nil
            }
    }

    private var scrollbar: some View {
        GeometryReader { proxy in
            let track = max(1, proxy.size.height - 12)
            let thumb = min(track, max(28, track * metrics.viewport / max(1, metrics.content)))
            let travel = max(1, track - thumb)
            let offset = min(1, metrics.offset / metrics.range) * travel
            Color.clear
                .overlay(alignment: .topTrailing) {
                    Capsule()
                        .fill(.primary.opacity(hovered || dragStart != nil ? 0.50 : 0.36))
                        .frame(width: 7, height: thumb)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                if dragStart == nil { dragStart = metrics.offset }
                                guard let dragStart else { return }
                                let next = dragStart + value.translation.height / travel * metrics.range
                                position.scrollTo(y: min(metrics.range, max(0, next)))
                            }
                            .onEnded { _ in dragStart = nil; showDuringScroll() })
                        .offset(y: 6 + offset)
                        .opacity(hovered || scrolling || dragStart != nil ? 1 : 0)
                        .allowsHitTesting(hovered || scrolling || dragStart != nil)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovered || scrolling || dragStart != nil)
                        .accessibilityHidden(true)
                }
        }
        .frame(width: proximityWidth)
        .allowsHitTesting(hovered || scrolling || dragStart != nil)
    }

    private func showDuringScroll() {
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
