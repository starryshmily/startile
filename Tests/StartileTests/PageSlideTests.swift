import Testing
@testable import Startile

struct PageSlideTests {
    @Test func touchReleaseMustPassExactlyHalfTheViewport() throws {
        let atHalf = try #require(PageSlide.interactive(from: 0, pageCount: 2, distance: -320, width: 640))
        #expect(atHalf.fraction == 0.5)
        #expect(!atHalf.shouldAdvance)
        #expect(atHalf.offset(for: 0, width: 640) == -320)
        #expect(atHalf.offset(for: 1, width: 640) == 320)

        let overHalf = try #require(PageSlide.interactive(from: 0, pageCount: 2, distance: -321, width: 640))
        #expect(overHalf.shouldAdvance)
        #expect(overHalf.to == 1)
    }

    @Test func reverseDirectionAndEndPageBounds() throws {
        let backward = try #require(PageSlide.interactive(from: 1, pageCount: 3, distance: 480, width: 600))
        #expect(backward.to == 0)
        #expect(backward.offset(for: 1, width: 600) == 480)
        #expect(abs(backward.offset(for: 0, width: 600) + 120) < 0.01)
        #expect(PageSlide.interactive(from: 0, pageCount: 3, distance: 30, width: 600) == nil)
        #expect(PageSlide.interactive(from: 2, pageCount: 3, distance: -30, width: 600) == nil)
    }

    @Test func clickingADistantDotSlidesInTheSelectedDirection() {
        var slide = PageSlide(from: 0, to: 4)
        #expect(slide.offset(for: 4, width: 640) == 640)
        slide.fraction = 1
        #expect(slide.offset(for: 4, width: 640) == 0)
        #expect(slide.offset(for: 0, width: 640) == -640)
    }
}
