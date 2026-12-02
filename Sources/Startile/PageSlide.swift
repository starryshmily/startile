import Foundation

struct PageSlide: Equatable {
    let from: Int
    let to: Int
    var fraction: CGFloat = 0

    func offset(for page: Int, width: CGFloat) -> CGFloat {
        let direction: CGFloat = to > from ? 1 : -1
        return (page == from ? -fraction : 1 - fraction) * direction * width
    }

    var shouldAdvance: Bool { fraction > 0.5 }

    static func interactive(from page: Int, pageCount: Int, distance: CGFloat, width: CGFloat) -> PageSlide? {
        guard width > 0, distance != 0 else { return nil }
        let target = page + (distance > 0 ? -1 : 1)
        guard (0..<pageCount).contains(target) else { return nil }
        return PageSlide(from: page, to: target, fraction: min(1, abs(distance) / width))
    }
}
