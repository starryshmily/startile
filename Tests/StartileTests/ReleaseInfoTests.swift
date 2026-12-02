import Testing
@testable import Startile

struct ReleaseInfoTests {
    @Test func comparesOfficialReleaseTagsNumerically() throws {
        let current = try #require(ReleaseInfo.Version("1.0.0"))
        #expect(ReleaseInfo.Version("v1.0.0") == current)
        #expect(try #require(ReleaseInfo.Version("v0.14.3")) < current)
        #expect(try #require(ReleaseInfo.Version("v1.10.0")) > #require(ReleaseInfo.Version("1.9.9")))
        #expect(ReleaseInfo.Version("v1.1.0-beta.1") == nil)
        #expect(ReleaseInfo.Version("v1..0") == nil)
    }
}
