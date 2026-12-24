import simd
import Testing
@testable import XrealEye

/// 目印になる角の選び方を確かめます。
struct ImageFeaturesTests {
    @Test func 角は1か所に固まらない() throws {
        let image = try GrayImage(Poster(seed: 1).image(width: 320), width: 320, height: 224)
        let corners = image.blurred().corners(limit: 300)
        #expect(corners.count > 30)
        for (index, corner) in corners.enumerated() {
            #expect(!corners[(index + 1)...].contains { simd_reduce_max(abs($0 - corner)) <= 4 })
        }
    }
}
