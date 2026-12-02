import Foundation
import Testing
@testable import Startile

struct HotCornerTests {
    // Two displays side by side, the right one shorter and aligned to the bottom.
    let left = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let right = CGRect(x: 1000, y: 0, width: 800, height: 600)

    @Test func cornersTouchingAnotherDisplayDontCount() {
        let screens = [left, right]
        #expect(HotCornerWatcher.isOuterCorner(.topLeft, of: left, among: screens))
        #expect(HotCornerWatcher.isOuterCorner(.topRight, of: left, among: screens))  // above the shorter display
        #expect(!HotCornerWatcher.isOuterCorner(.bottomRight, of: left, among: screens))
        #expect(!HotCornerWatcher.isOuterCorner(.bottomLeft, of: right, among: screens))
        #expect(!HotCornerWatcher.isOuterCorner(.topLeft, of: right, among: screens))  // left display goes higher
        #expect(HotCornerWatcher.isOuterCorner(.topRight, of: right, among: screens))
        #expect(HotCornerWatcher.isOuterCorner(.bottomRight, of: left, among: [left]))
    }

    @Test func customRegionRespectsCornerOffsetsAndScreenBounds() {
        let region = TriggerRegion(width: 30, height: 20, horizontalInset: 40, verticalInset: 10)
        #expect(region.rect(from: .bottomLeft, in: right) == CGRect(x: 1040, y: 10, width: 30, height: 20))
        #expect(region.rect(from: .topRight, in: right) == CGRect(x: 1730, y: 570, width: 30, height: 20))
        let clamped = TriggerRegion(width: 10_000, height: 10_000, horizontalInset: 2000, verticalInset: 1200)
        #expect(clamped.rect(from: .bottomRight, in: right) == right)
    }
}
