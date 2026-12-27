import Accelerate
import CoreGraphics
import CoreVideo

/// 明るさだけの画像です。
///
/// 画像の中の位置は、左上の画素の中心を(0, 0)とし、右と下へ向かう画素の数で表します。
struct GrayImage: Sendable {
    /// ``pyramid()`` で、縦と横を半分に縮める回数です。
    static let halvings = 4
    /// 補って読む位置を、右と下の端より手前で止める幅です。単位は画素です。右と下の画素も読めるようにします。
    private static let edgeGap: Float = 1e-3

    let width: Int
    let height: Int
    /// 明るさです。黒が0、白が1で、上の行から並べます。
    let pixels: [Float]

    /// 縦と横を半分に縮めた画像です。
    func halved() -> GrayImage {
        let (half, rows) = (width / 2, height / 2)
        let sums = [Float](unsafeUninitializedCapacity: half * rows) { output, count in
            pixels.withUnsafeBufferPointer { input in
                for row in 0..<rows {
                    let (top, sum) = (input.baseAddress! + 2 * row * width, output.baseAddress! + row * half)
                    vDSP_vadd(top, 2, top + 1, 2, sum, 1, vDSP_Length(half))
                    vDSP_vadd(top + width, 2, sum, 1, sum, 1, vDSP_Length(half))
                    vDSP_vadd(top + width + 1, 2, sum, 1, sum, 1, vDSP_Length(half))
                }
            }
            count = half * rows
        }
        return GrayImage(width: half, height: rows, pixels: vDSP.multiply(0.25, sums))
    }

    /// 縦と横を半分に縮めることを繰り返した、5枚の画像です。最初がもとの大きさです。
    func pyramid() -> [GrayImage] {
        (0..<Self.halvings).reduce(into: [self]) { levels, _ in levels.append(levels[levels.count - 1].halved()) }
    }

    /// 画素の間を補って、明るさを読みます。画像の外では、いちばん近い端の値になります。縦も横も2画素以上の画像で使います。
    func values(x: [Float], y: [Float]) -> [Float] {
        let x = vDSP.clip(x, to: 0...(Float(width - 1) - Self.edgeGap))
        let y = vDSP.clip(y, to: 0...(Float(height - 1) - Self.edgeGap))
        // `trunc` は、小数の部分を返します。
        let (right, below) = (vDSP.trunc(x), vDSP.trunc(y))
        let start = vDSP.add(multiplication: (vDSP.subtract(y, below), Float(width)), vDSP.subtract(x, right))
        func read(_ offset: Int) -> [Float] {
            pixels.withUnsafeBufferPointer { pixels in
                [Float](unsafeUninitializedCapacity: start.count) { output, count in
                    vDSP_vindex(pixels.baseAddress! + offset, start, 1, output.baseAddress!, 1, vDSP_Length(start.count))
                    count = start.count
                }
            }
        }
        func mixed(_ first: [Float], _ second: [Float], _ share: [Float]) -> [Float] {
            vDSP.add(multiplication: (vDSP.subtract(second, first), share), first)
        }
        return mixed(mixed(read(0), read(1), right), mixed(read(width), read(width + 1), right), below)
    }

    /// 細かい雑音をならした画像です。
    func blurred() -> GrayImage {
        let kernel: [Float] = [1, 4, 6, 4, 1].map { $0 / 16 }
        let length = UInt32(kernel.count)
        return filtered { source, target in
            vImageSepConvolve_PlanarF(
                source, target, nil, 0, 0, kernel, length, kernel, length, 0, 0,
                vImage_Flags(kvImageEdgeExtend | kvImageDoNotTile))
        }
    }

    /// 縦横に `reach` 画素までの範囲で、いちばん明るい値にした画像です。
    func peaks(reach: Int) -> GrayImage {
        let side = vImagePixelCount(2 * reach + 1)
        return filtered { source, target in
            vImageMax_PlanarF(source, target, nil, 0, 0, side, side, vImage_Flags(kvImageDoNotTile))
        }
    }

    private func filtered(
        _ filter: (UnsafePointer<vImage_Buffer>, UnsafePointer<vImage_Buffer>) -> vImage_Error
    ) -> GrayImage {
        let output = [Float](unsafeUninitializedCapacity: pixels.count) { output, count in
            pixels.withUnsafeBufferPointer { input in
                var source = Self.buffer(
                    UnsafeMutableRawPointer(mutating: input.baseAddress!), width: width, height: height, bytesPerRow: width * 4)
                var target = Self.buffer(output.baseAddress!, width: width, height: height, bytesPerRow: width * 4)
                Self.check(filter(&source, &target))
            }
            count = pixels.count
        }
        return GrayImage(width: width, height: height, pixels: output)
    }

    /// 大きさの合う入れ物を渡しているため、失敗するのは、使い方を誤ったときと、作業用のメモリーを確保できないときだけです。どちらも続けられないため、配列のメモリーを確保できないときと同じように、異常終了させます。
    private static func check(_ error: vImage_Error) {
        precondition(error == kvImageNoError, "画像の計算に失敗しました（\(error)）")
    }

    private static func buffer(_ data: UnsafeMutableRawPointer, width: Int, height: Int, bytesPerRow: Int) -> vImage_Buffer {
        vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)
    }
}

extension GrayImage {
    /// 映像の明るさを求めます。BGRAの映像でなければ、理由を投げます。
    init(_ buffer: CVPixelBuffer) throws {
        self = try buffer.withPixels(.readOnly) { colors in
            GrayImage(
                width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), colors: colors,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        }
    }

    /// この大きさに縮めた画像の、明るさを求めます。透明なところは白とみなします。
    init(_ image: CGImage, width: Int, height: Int) throws {
        let buffer = try PictureBuffers().buffer(width: width, height: height)
        try buffer.draw { context in
            let whole = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(whole)
            // `.high` で縮めると、画像の端が約0.5画素ずつ内側に寄ります。
            context.interpolationQuality = .medium
            context.draw(image, in: whole)
        }
        try self.init(buffer)
    }

    /// - Parameter colors: BGRAの画像です。
    private init(width: Int, height: Int, colors: UnsafeMutableRawPointer, bytesPerRow: Int) {
        var source = Self.buffer(colors, width: width, height: height, bytesPerRow: bytesPerRow)
        var bytes = [UInt8](repeating: 0, count: width * height)
        let pixels = [Float](unsafeUninitializedCapacity: width * height) { output, count in
            bytes.withUnsafeMutableBytes { bytes in
                var gray = Self.buffer(bytes.baseAddress!, width: width, height: height, bytesPerRow: width)
                var target = Self.buffer(output.baseAddress!, width: width, height: height, bytesPerRow: width * 4)
                // 青、緑、赤、透明度の順の重みです。
                Self.check(vImageMatrixMultiply_ARGB8888ToPlanar8(
                    &source, &gray, [18, 183, 55, 0], 256, nil, 0, vImage_Flags(kvImageDoNotTile)))
                Self.check(vImageConvert_Planar8toPlanarF(&gray, &target, 1, 0, vImage_Flags(kvImageDoNotTile)))
            }
            count = width * height
        }
        self.init(width: width, height: height, pixels: pixels)
    }
}
