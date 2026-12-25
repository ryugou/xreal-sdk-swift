import CoreVideo
import Foundation
import Metal
import Testing
@testable import XrealEye

/// GPUで描くための用意を確かめます。
struct MetalContextTests {
    /// 描く先の全体を、半分だけ透ける赤で塗る処理です。
    private static let source = """
        #include <metal_stdlib>
        using namespace metal;
        vertex float4 whole(uint index [[vertex_id]]) { return float4(float2(index % 2, index / 2) * 4 - 1, 0, 1); }
        fragment float4 sheer() { return float4(0.5, 0, 0, 0.5); }
        """

    @Test func 透けるところには先に描いたものを残す() async throws {
        let context = try MetalContext(source: Self.source)
        let target = try TestTexture(width: 1, height: 1, pixelFormat: .bgra8Unorm)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 1, alpha: 1)
        let commands = try #require(context.queue.makeCommandBuffer())
        let encoder = try #require(commands.makeRenderCommandEncoder(descriptor: pass))
        encoder.setRenderPipelineState(try context.overlay(vertex: "whole", fragment: "sheer", format: .bgra8Unorm))
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in continuation.resume() }
            commands.commit()
        }
        #expect(target.color(x: 0, y: 0).isClose(to: PixelColor(red: 128, green: 0, blue: 128), tolerance: 1))
        #expect(target.isOpaque)
    }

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

    @Test func GPUが失敗すれば理由を投げる() async throws {
        let queue = try MetalContext(source: Self.source).queue
        let blocker = try #require(queue.device.makeSharedEvent())
        let failure = LockedBox<NSError?>(nil)
        await repeatConcurrently(1) { _ in
            let commands = queue.makeCommandBuffer()!
            // 合図が来ないまま待たせると、OSが約5秒で打ち切ります。
            commands.encodeWaitForEvent(blocker, value: 1)
            do { try commands.finish() } catch { failure.mutate { $0 = error as NSError } }
        }
        #expect(failure.value?.domain == MTLCommandBufferErrorDomain)
        #expect(failure.value?.code == Int(MTLCommandBufferError.timeout.rawValue))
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

    @Test func 画素を写さずに使えない画像なら異常終了せずに理由を投げる() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let width = device.longestTextureSide + 1
        let wide = try TestPicture.painted(width: width, height: 1) { _, _ in .red }
        #expect(throws: UnsupportedTextureSize(width: width, height: 1)) {
            try device.makeTexture(sharing: wide, format: .bgra8Unorm, usage: .shaderRead)
        }
        // IOSurfaceに置いていない画像です。
        let unshared = try TestPicture.unreadable(width: 16, height: 9)
        #expect(throws: NSError(status: kCVReturnPixelBufferNotMetalCompatible)) {
            try device.makeTexture(sharing: unshared, format: .r32Float, usage: .shaderRead)
        }
    }
}
