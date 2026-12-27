import CoreGraphics
import CoreVideo
import Foundation

/// Core Graphicsが、理由を示さずに、描く先を作れませんでした。
struct CanvasUnavailable: Error {}

extension CVPixelBuffer {
    /// BGRAの画像の画素に、直接触れます。
    ///
    /// - Parameter work: 左上の画素の番地を受け取ります。番地は、この処理の中だけで使えます。
    func withPixels<Value>(_ flags: CVPixelBufferLockFlags, _ work: (UnsafeMutableRawPointer) throws -> Value) throws -> Value {
        let status = CVPixelBufferLockBaseAddress(self, flags)
        guard status == kCVReturnSuccess else { throw NSError(status: status) }
        defer { CVPixelBufferUnlockBaseAddress(self, flags) }
        guard CVPixelBufferGetPixelFormatType(self) == kCVPixelFormatType_32BGRA,
              let base = CVPixelBufferGetBaseAddress(self) else { throw NSError(status: kCVReturnInvalidPixelFormat) }
        return try work(base)
    }

    /// 透明にしてから描きます。画像はBGRAで、左下を原点とします。
    func draw(_ draw: (CGContext) -> Void) throws {
        let (width, height) = (CVPixelBufferGetWidth(self), CVPixelBufferGetHeight(self))
        try withPixels([]) { base in
            guard let context = CGContext(
                data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(self),
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { throw CanvasUnavailable() }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            draw(context)
        }
    }
}
