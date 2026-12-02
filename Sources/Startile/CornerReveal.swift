import SwiftUI

/// A projective squeeze. Rows nearest the trigger narrow sooner than the far edge,
/// so the contents follow the funnel as the panel moves.
struct CornerReveal: AnimatableModifier {
    var progress: CGFloat
    let corner: HotCorner
    var screenOffset: CGSize = .zero

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let amount = min(1, max(0, progress))
        content
            .modifier(CornerFunnel(progress: amount, corner: corner))
            .offset(x: screenOffset.width * pow(1 - amount, 1.35),
                    y: screenOffset.height * pow(1 - amount, 1.35))
            .opacity(Double(min(1, amount * 7)))
    }
}

struct CornerFunnel: GeometryEffect {
    var progress: CGFloat
    let corner: HotCorner

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard size.height > 0, progress < 1 else { return ProjectionTransform() }
        let right = corner == .topRight || corner == .bottomRight
        let top = corner == .topLeft || corner == .topRight
        let anchorX = right ? size.width : 0
        let anchorY = top ? 0 : size.height
        let horizontal = 0.058 + progress * 0.942
        let vertical = 0.026 + progress * 0.974
        // The denominator is largest at the fixed corner and goes to one at the far edge.
        let squeeze = (1 - progress) * (1 - progress) * 5.8
        let dy = (top ? -squeeze : squeeze) / size.height
        let base = 1 + squeeze - dy * anchorY

        var matrix = ProjectionTransform()
        matrix.m11 = horizontal
        matrix.m21 = anchorX * dy
        matrix.m31 = anchorX * (base - horizontal)
        matrix.m22 = vertical + anchorY * dy
        matrix.m32 = anchorY * (base - vertical)
        matrix.m23 = dy
        matrix.m33 = base
        return matrix
    }
}
