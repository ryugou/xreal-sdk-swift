import CoreVideo
import Foundation

/// GPUが読める、BGRAの画像の入れ物です。使い終わったものを、同じ大きさの間は使い回します。
final class PictureBuffers {
    private var pool: CVPixelBufferPool?
    private var size = SIMD2(0, 0)

    /// 作れなければ、OSが返した理由を投げます。次に呼ばれたときに、作り直します。
    func buffer(width: Int, height: Int) throws(NSError) -> CVPixelBuffer {
        var status = kCVReturnSuccess
        if pool == nil || size != [width, height] {
            (pool, size) = (nil, [width, height])
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [String: Any](), kCVPixelBufferMetalCompatibilityKey: true,
            ]
            status = CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        var buffer: CVPixelBuffer?
        if let pool { status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
        guard let buffer else { throw NSError(status: status) }
        return buffer
    }
}
