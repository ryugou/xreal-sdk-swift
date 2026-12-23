import Metal
import Testing
@testable import XrealEye

/// GPUで描くための用意を確かめます。
struct MetalContextTests {
    @Test func 読めない処理なら理由を投げる() {
        #expect(throws: (any Error).self) { try MetalContext(source: "読めない処理です。") }
    }

    @Test func 命令の入れ物を作れなければ理由を投げる() throws {
        let context = try MetalContext(source: "")
        let target = try TestTexture(width: 1, height: 1)
        let exhausted = ExhaustedQueue(context.queue)
        defer { exhausted.recover() }
        #expect(throws: MetalUnavailable.self) { try context.startDrawing(onto: target.texture) }
    }

    @Test func テクスチャにできない大きさなら異常終了せずに理由を投げる() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let longest = device.longestTextureSide
        for (width, height) in [(longest + 1, 1), (1, longest + 1), (0, 1), (1, -1)] {
            #expect(throws: UnsupportedTextureSize(width: width, height: height)) {
                try device.makeTexture(.bgra8Unorm, width: width, height: height, usage: .shaderRead)
            }
        }
        #expect(try device.makeTexture(.bgra8Unorm, width: longest, height: 1, usage: .shaderRead).width == longest)
    }
}
