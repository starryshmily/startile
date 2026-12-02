import Foundation
import SwiftUI
import Testing
@testable import Startile

struct CornerFunnelTests {
    @Test func funnelKeepsCornerAnchoredAndPullsNearRowsFurtherIn() {
        let size = CGSize(width: 820, height: 640)
        let transform = CornerFunnel(progress: 0.35, corner: .bottomLeft).effectValue(size: size)
        func project(_ point: CGPoint) -> CGPoint {
            let w = point.x * transform.m13 + point.y * transform.m23 + transform.m33
            return CGPoint(x: (point.x * transform.m11 + point.y * transform.m21 + transform.m31) / w,
                           y: (point.x * transform.m12 + point.y * transform.m22 + transform.m32) / w)
        }
        let origin = project(CGPoint(x: 0, y: size.height))
        #expect(abs(origin.x) < 0.001)
        #expect(abs(origin.y - size.height) < 0.001)
        let farRight = project(CGPoint(x: size.width, y: 0))
        let nearRight = project(CGPoint(x: size.width, y: size.height))
        #expect(nearRight.x < farRight.x / 2)
        #expect(farRight.y > size.height / 2)
        #expect(CornerFunnel(progress: 1, corner: .bottomLeft).effectValue(size: size).isIdentity)
    }
}
