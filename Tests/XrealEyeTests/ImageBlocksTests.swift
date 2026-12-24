import Testing
@testable import XrealEye

/// 画像の模様を比べる四角の選び方を確かめます。
struct ImageBlocksTests {
    /// 左半分が、紙のざらつきほどの変化しかない画像と、なだらかに明るくなるだけの画像です。
    @Test(arguments: [(from: 0.9, to: 0.9), (from: 0.3, to: 0.9)] as [(from: Float, to: Float)])
    func 模様のないところは重ねる四角にしない(from: Float, to: Float) throws {
        var random = SeededRandom(seed: 1)
        let pixels = (0..<80 * 80).map { index -> Float in
            let share = Float(index % 80) / 40
            guard share < 1 else { return .random(in: 0.5...1, using: &random) }
            return from + (to - from) * share + .random(in: -0.005...0.005, using: &random)
        }
        let places = ImageBlocks(GrayImage(width: 80, height: 80, pixels: pixels), size: [1, 1]).places
        #expect(!places.isEmpty)
        #expect(places.allSatisfy { $0.x > -0.1 })
    }
}
