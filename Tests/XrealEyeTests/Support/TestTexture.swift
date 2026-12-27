import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Metal
import simd
import Testing
@testable import XrealEye

/// 画素ごとの計算を、決めたスレッドで1つずつ行います。
///
/// 試験が動くスレッドをふさぐと、並んで動く、時間に敏感な試験が遅れます。
struct PixelWork {
    /// 画像を描く計算です。
    static let drawing = PixelWork(label: "test.drawing")
    /// 描いた結果を調べる計算です。
    static let checking = PixelWork(label: "test.checking")
    /// カメラの映像を作る計算です。時間がかかるため、画面に出す期限のある `drawing` とは分けます。
    static let filming = PixelWork(label: "test.filming")

    private let queue: DispatchQueue

    private init(label: String) { queue = DispatchQueue(label: label) }

    func run<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: work()) } }
    }
}

/// 描いた結果の画素を読めるテクスチャです。
struct TestTexture: @unchecked Sendable {
    let texture: any MTLTexture

    init(width: Int, height: Int, pixelFormat: MTLPixelFormat = .bgra8Unorm_srgb) throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        texture = try #require(device.makeTexture(descriptor: descriptor))
    }

    init(_ texture: any MTLTexture) {
        self.texture = texture
    }

    private static let context = CIContext()

    /// Core Imageの画像を、画面に出す色で描いた結果です。
    init(drawing image: CIImage) throws {
        let (width, height) = (Int(image.extent.width), Int(image.extent.height))
        let picture = try TestPicture.blank(width: width, height: height)
        // 原点から離れた画像も、左下を原点に合わせて描きます。
        let moved = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        Self.context.render(moved, to: picture, bounds: moved.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        try self.init(width: width, height: height, pixelFormat: .bgra8Unorm)
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
            withBytes: try #require(CVPixelBufferGetBaseAddress(picture)), bytesPerRow: CVPixelBufferGetBytesPerRow(picture))
    }

    func color(x: Int, y: Int) -> PixelColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4 * texture.width, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return PixelColor(red: pixel[2], green: pixel[1], blue: pixel[0])
    }

    /// すべての画素の色です。左上から右へ、行ごとに並びます。
    var colors: [PixelColor] {
        let bytes = bytes
        return stride(from: 0, to: bytes.count, by: 4).map {
            PixelColor(red: bytes[$0 + 2], green: bytes[$0 + 1], blue: bytes[$0])
        }
    }

    /// どの画素も透けないかどうかです。
    var isOpaque: Bool {
        let bytes = bytes
        return stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 }
    }

    /// すべての画素の、青、緑、赤、濃さの値です。シミュレータでは1画素ずつ読むと遅いため、まとめて読みます。
    private var bytes: [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4 * texture.width * texture.height)
        texture.getBytes(
            &bytes, bytesPerRow: 4 * texture.width, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    /// いまの内容を写した画像です。
    func picture() throws -> CVPixelBuffer {
        let picture = try TestPicture.blank(width: texture.width, height: texture.height)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        texture.getBytes(
            try #require(CVPixelBufferGetBaseAddress(picture)), bytesPerRow: CVPixelBufferGetBytesPerRow(picture),
            from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return picture
    }

    /// 範囲の中の、この色の画素の中心です。左下を(0, 0)、右上を(1, 1)とします。
    func center(of color: PixelColor, in area: CGRect) async -> CGPoint? {
        await PixelWork.checking.run { [self] in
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
    }

    /// 黒い背景に重ねたものの中心が、あるはずの位置から何画素ずれているかです。
    ///
    /// 端の画素は薄く重なるので、色の濃さの分だけ数えて、1画素より細かく求めます。何も重なっていなければ、数でない値です。
    ///
    /// - Parameters:
    ///   - point: あるはずの位置です。左下を(0, 0)、右上を(1, 1)とします。
    ///   - weights: 濃さを求めるときに、赤、緑、青の値に掛ける数です。
    func offset(from point: CGPoint, weights: SIMD3<Double>) async -> Double {
        await PixelWork.checking.run { [self] in
            var (sum, total) = (SIMD2<Double>.zero, 0.0)
            for (index, pixel) in colors.enumerated() {
                let (y, x) = index.quotientAndRemainder(dividingBy: texture.width)
                let share = max(0, simd_dot(weights, [Double(pixel.red), Double(pixel.green), Double(pixel.blue)]))
                sum += share * [Double(x) + 0.5, Double(y) + 0.5]
                total += share
            }
            return simd_distance(sum / total, [point.x * Double(texture.width), (1 - point.y) * Double(texture.height)])
        }
    }

    /// 画素ごとに、あるはずの色と比べます。`nil` を返した画素は比べません。
    func compare(
        tolerance: Int, sourceLocation: SourceLocation = #_sourceLocation,
        _ expected: @escaping @Sendable (_ x: Int, _ y: Int) -> PixelColor?
    ) async {
        let wrong = await PixelWork.checking.run { [self] in
            colors.enumerated().compactMap { index, color -> String? in
                let (y, x) = index.quotientAndRemainder(dividingBy: texture.width)
                guard let expected = expected(x, y), !color.isClose(to: expected, tolerance: tolerance) else { return nil }
                return "(\(x), \(y)) \(color)、正しくは\(expected)"
            }
        }
        #expect(wrong.isEmpty, "違う画素が\(wrong.count)個あります。\(wrong.first ?? "")", sourceLocation: sourceLocation)
    }

    /// 画素ごとに決めた色で塗ります。GPUだけが読めるテクスチャにも塗れます。塗り終えてから戻ります。
    ///
    /// - Parameter alpha: 画素の濃さです。色には、濃さを掛けた値を渡します。
    func fill(
        alpha: @escaping @Sendable (_ x: Int, _ y: Int) -> UInt8 = { _, _ in 255 },
        _ color: @escaping @Sendable (_ x: Int, _ y: Int) -> PixelColor
    ) async throws {
        let (width, height) = (texture.width, texture.height)
        let bytes = await PixelWork.drawing.run {
            (0..<width * height).flatMap { index in
                let (y, x) = index.quotientAndRemainder(dividingBy: width)
                let color = color(x, y)
                return [color.blue, color.green, color.red, alpha(x, y)]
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
