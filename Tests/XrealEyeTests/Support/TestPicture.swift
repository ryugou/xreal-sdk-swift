import CoreVideo
import Foundation
import Metal
import QuartzCore
import Testing
@testable import XrealEye

extension EyeFrame {
    /// 撮影した時刻を確かめない試験のコマです。
    init(pixelBuffer: CVPixelBuffer, receivedAt: Date, sequence: UInt64) {
        self.init(pixelBuffer: pixelBuffer, receivedAt: receivedAt, capturedAt: 0, sequence: sequence)
    }
}

/// 試験用の画像です。画面を使わずに、作った画像と描いた結果の画素を確かめます。
enum TestPicture {
    /// 左半分と右半分を塗り分けた画像です。
    static func split(left: PixelColor = .red, right: PixelColor = .blue, width: Int = 64, height: Int = 32) throws -> CVPixelBuffer {
        try painted(width: width, height: height) { x, _ in x < width / 2 ? left : right }
    }

    /// 画素ごとに決めた色の画像です。
    ///
    /// - Parameters:
    ///   - alpha: 画素の濃さです。色には、濃さを掛けた値を渡します。
    static func painted(
        width: Int, height: Int, alpha: (_ x: Int, _ y: Int) -> UInt8 = { _, _ in 255 }, _ color: (_ x: Int, _ y: Int) -> PixelColor
    ) throws -> CVPixelBuffer {
        let picture = try blank(width: width, height: height)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(picture))
        for y in 0..<height {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(picture)).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let color = color(x, y)
                row[x * 4] = color.blue
                row[x * 4 + 1] = color.green
                row[x * 4 + 2] = color.red
                row[x * 4 + 3] = alpha(x, y)
            }
        }
        return picture
    }

    /// 層を、その大きさの画像に描いた結果です。何も描かれなかった画素は黒です。
    static func rendering(of layer: CALayer) throws -> CVPixelBuffer {
        let picture = try blank(width: Int(layer.bounds.width), height: Int(layer.bounds.height))
        let device = try #require(MTLCreateSystemDefaultDevice())
        let commands = try #require(device.makeCommandQueue())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        let surface = try #require(CVPixelBufferGetIOSurface(picture)?.takeUnretainedValue())
        let texture = try #require(device.makeTexture(descriptor: descriptor, iosurface: surface, plane: 0))
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: commands])
        renderer.layer = layer
        renderer.bounds = layer.bounds
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        // 描き終わるまで待ちます。同じ列に積んだ空の命令は、描画の後に終わります。
        let last = try #require(commands.makeCommandBuffer())
        last.commit()
        last.waitUntilCompleted()
        return picture
    }

    /// 圧縮しにくい、画素ごとに色の違う画像です。
    static func noise(width: Int, height: Int) throws -> CVPixelBuffer {
        let picture = try blank(width: width, height: height)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        let base = try #require(CVPixelBufferGetBaseAddress(picture))
        arc4random_buf(base, CVPixelBufferGetDataSize(picture))
        return picture
    }

    /// 画像を描き直した結果です。ファイルから読んだ画像の画素を確かめるために使います。
    static func drawing(of image: CGImage) throws -> CVPixelBuffer {
        let picture = try blank(width: image.width, height: image.height)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        let context = try #require(CGContext(
            data: CVPixelBufferGetBaseAddress(picture), width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(picture), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return picture
    }

    /// 板に映すことも、写っているものを調べることもできない形式の画像です。
    static func unreadable(width: Int, height: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_DepthFloat32, nil, &created)
        return try #require(created)
    }

    /// どの画素も0の画像です。
    static func blank(width: Int, height: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](), kCVPixelBufferMetalCompatibilityKey: true,
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &created)
        #expect(status == kCVReturnSuccess)
        let picture = try #require(created)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        memset(CVPixelBufferGetBaseAddress(picture), 0, CVPixelBufferGetDataSize(picture))
        return picture
    }
}

/// 別のスレッドで動く処理に渡す、作った後は書き換えない画像です。
struct SharedPicture: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

extension GlassesPanel {
    /// 1枚の画像を映し続ける板です。
    convenience init(position: SIMD3<Float>, width: Float, picture: CVPixelBuffer) throws {
        let picture = SharedPicture(buffer: picture)
        try self.init(position: position, width: width) { _ in picture.buffer }
    }

    /// 正面の1 m先に置いた、幅0.4 mの板です。両目に同じ画面を見せると、画面の真ん中の約半分を覆います。
    static func centered(_ image: @escaping @Sendable (TimeInterval) -> CVPixelBuffer?) throws -> GlassesPanel {
        try GlassesPanel(position: [0, 0, -1], width: 0.4, image: image)
    }

    /// `centered(_:)` と同じ場所に置いた、一色の板です。
    static func centered(_ color: PixelColor, alpha: UInt8 = 255) throws -> GlassesPanel {
        try GlassesPanel(
            position: [0, 0, -1], width: 0.4,
            picture: try TestPicture.painted(width: 16, height: 9, alpha: { _, _ in alpha }) { _, _ in color })
    }
}
