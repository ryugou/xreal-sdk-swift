import CoreGraphics
import Metal
import Testing
@testable import XrealEye

/// 描いた結果の画素を読めるテクスチャです。
struct TestTexture: @unchecked Sendable {
    let texture: any MTLTexture

    init(width: Int, height: Int) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        texture = try #require(device.makeTexture(descriptor: descriptor))
    }

    func color(x: Int, y: Int) -> PixelColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4 * texture.width, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return PixelColor(red: pixel[2], green: pixel[1], blue: pixel[0])
    }

    /// すべての画素の色です。左上から右へ、行ごとに並びます。シミュレータでは1画素ずつ読むと遅いため、まとめて読みます。
    var colors: [PixelColor] {
        var bytes = [UInt8](repeating: 0, count: 4 * texture.width * texture.height)
        texture.getBytes(
            &bytes, bytesPerRow: 4 * texture.width, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return stride(from: 0, to: bytes.count, by: 4).map {
            PixelColor(red: bytes[$0 + 2], green: bytes[$0 + 1], blue: bytes[$0])
        }
    }

    /// 範囲の中の、この色の画素の中心です。左下を(0, 0)、右上を(1, 1)とします。
    func center(of color: PixelColor, in area: CGRect) -> CGPoint? {
        var (sum, count) = (SIMD2<Double>.zero, 0.0)
        for (index, pixel) in colors.enumerated() where pixel.isClose(to: color, tolerance: 64) {
            let (y, x) = index.quotientAndRemainder(dividingBy: texture.width)
            let point = CGPoint(
                x: (Double(x) + 0.5) / Double(texture.width), y: 1 - (Double(y) + 0.5) / Double(texture.height))
            guard area.contains(point) else { continue }
            sum += [point.x, point.y]
            count += 1
        }
        return count > 0 ? CGPoint(x: sum.x / count, y: sum.y / count) : nil
    }

    /// 画素ごとに決めた色で塗ります。GPUだけが読めるテクスチャにも塗れます。塗り終えてから戻ります。
    @MainActor static func fill(_ texture: any MTLTexture, _ color: (_ x: Int, _ y: Int) -> PixelColor) async throws {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(4 * texture.width * texture.height)
        for y in 0..<texture.height {
            for x in 0..<texture.width {
                let color = color(x, y)
                bytes += [color.blue, color.green, color.red, 255]
            }
        }
        let commands = try #require(texture.device.makeCommandQueue()?.makeCommandBuffer())
        let source = try #require(texture.device.makeBuffer(bytes: bytes, length: bytes.count))
        let encoder = try #require(commands.makeBlitCommandEncoder())
        encoder.copy(
            from: source, sourceOffset: 0, sourceBytesPerRow: 4 * texture.width, sourceBytesPerImage: bytes.count,
            sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
            to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        encoder.endEncoding()
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in continuation.resume() }
            commands.commit()
        }
    }
}

extension PixelColor {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}
