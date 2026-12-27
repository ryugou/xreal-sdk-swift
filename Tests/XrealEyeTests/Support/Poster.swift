import CoreGraphics
import CoreVideo
import Foundation
import simd
import Testing
@testable import XrealEye

/// 画像の追跡の試験に使う、図形を散らした画像です。番号が同じなら、どの大きさに描いても同じ模様です。
struct Poster: Sendable {
    /// 模様の種類です。
    enum Texture: Sendable {
        /// 大きさの違う図形です。
        case bold
        /// すき間のない、小さな図形です。映像がぶれると、細かいところが消えます。
        case fine
        /// 縁のぼやけた、大きな丸です。角がほとんどありません。
        case soft
    }

    let seed: UInt64
    /// 幅を1としたときの高さです。
    var height = 0.7
    /// 模様を180度回すかどうかです。
    var isTurned = false
    /// 真ん中に重ねる、別の模様の番号です。
    var emblem: UInt64?
    var texture = Texture.bold

    /// - Parameters:
    ///   - width: 描く幅です。単位は画素です。
    ///   - isClear: 図形のないところを、白く塗らずに透明にするかどうかです。
    func image(width: Int, isClear: Bool = false) throws -> CGImage {
        try Self.image(width: width, height: height) { context in
            let whole = CGRect(x: 0, y: 0, width: 1, height: height)
            if !isClear { context.fill(whole) }
            context.saveGState()
            if isTurned {
                context.translateBy(x: 1, y: height)
                context.rotate(by: .pi)
            }
            switch texture {
            case .bold: Self.scatter(40, seed: seed, in: whole, of: context)
            case .fine: Self.scatter(1500, sizes: 0.015...0.05, seed: seed, in: whole, of: context)
            case .soft: Self.scatter(40, sizes: 0.3...0.8, isSoft: true, seed: seed, in: whole, of: context)
            }
            context.restoreGState()
            guard let emblem else { return }
            let middle = CGRect(x: 0.35, y: height / 2 - 0.15, width: 0.3, height: 0.3)
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(middle)
            Self.scatter(12, seed: emblem, in: middle, of: context)
        }
    }

    /// 幅が1、高さが `height` になる座標で、画像の端まで描きます。はじめの色は白です。
    static func image(width: Int, height: Double, _ draw: (CGContext) -> Void) throws -> CGImage {
        let rows = (Double(width) * height).rounded()
        let context = try #require(CGContext(
            data: nil, width: width, height: Int(rows), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: Double(width), y: rows / height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        draw(context)
        return try #require(context.makeImage())
    }

    /// 範囲の中に、色も形も大きさも違う図形を散らします。
    private static func scatter(
        _ count: Int, sizes: ClosedRange<Double> = 0.05...0.25, isSoft: Bool = false, seed: UInt64, in area: CGRect,
        of context: CGContext
    ) {
        var random = SeededRandom(seed: seed)
        func number(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &random) }
        context.saveGState()
        context.clip(to: area)
        for index in 0..<count {
            let color = CGColor(srgbRed: number(0...1), green: number(0...1), blue: number(0...1), alpha: 1)
            context.setFillColor(color)
            let size = number(sizes) * area.width
            let box = CGRect(x: -size / 2, y: -size / 2, width: size, height: size * number(0.4...1))
            context.saveGState()
            context.translateBy(x: number(area.minX...area.maxX), y: number(area.minY...area.maxY))
            context.rotate(by: number(0...6.28))
            switch index % 3 {
            case _ where isSoft:
                let colors = [color, color.copy(alpha: 0)!] as CFArray
                context.drawRadialGradient(
                    CGGradient(colorsSpace: nil, colors: colors, locations: nil)!, startCenter: .zero, startRadius: 0,
                    endCenter: .zero, endRadius: size / 2, options: [])
            case 0: context.fill(box)
            case 1: context.fillEllipse(in: box)
            default:
                context.addLines(between: [
                    CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.midX, y: box.maxY),
                ])
                context.fillPath()
            }
            context.restoreGState()
        }
        context.restoreGState()
    }
}

/// いつも同じ順に値が出る乱数です。
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = (state ^ (state >> 29)) &* 0xBF58_476D_1CE4_E5B9 &+ 0x9E37_79B9_7F4A_7C15
        return state
    }
}

/// カメラの代わりです。現実に置いた画像を、レンズのゆがみも含めて、見えるとおりの映像にします。
///
/// 画素ごとに視線を伸ばして、画像のどこに当たるかを求めます。追跡の計算とは、逆の向きの求め方です。
struct PosterCamera: Sendable {
    /// 現実に置いた画像です。
    struct Sheet: Sendable {
        var poster: Poster
        /// 中心の場所です。
        var position: SIMD3<Float>
        /// 画像の右がX、上がY、表側の手前がZです。
        var orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        /// 実物の幅です。単位はmです。
        var width: Float = 0.3
        /// 左端から、この割合までを隠します。
        var hidden: Float = 0
    }

    /// 1SのEyeと同じレンズで、画素数を約4分の1にしたカメラです。位置と向きの計算の誤りに気づけるように、傾けて取り付けています。
    static let small = PosterCamera(
        GlassesViewpoint(
            position: [0.02, 0.01, -0.03], orientation: simd_quatf(angle: 0.1, axis: simd_normalize([1, 0.5, 0.3])),
            lens: GlassesCalibration.typical.camera!.lens),
        width: 648, height: 360)

    let viewpoint: GlassesViewpoint
    private let width: Int
    private let height: Int
    private let sight: Sight

    init(_ viewpoint: GlassesViewpoint, width: Int, height: Int) {
        (self.viewpoint, self.width, self.height) = (viewpoint, width, height)
        sight = Sight(viewpoint, width: width, height: height)
    }

    /// 置いた画像が写った映像です。画素には、少しずつ雑音を加えます。
    ///
    /// - Parameters:
    ///   - sheets: 置いた画像です。先に並べたものほど手前に写します。
    ///   - head: 撮影したときの頭の姿勢です。
    ///   - light: 明るさです。1なら、もとの画像と同じです。
    func frame(_ sheets: [Sheet], for head: HeadPose = .front, light: Float = 1) async throws -> CVPixelBuffer {
        let picture = await PixelWork.filming.run {
            Result {
                let (rays, background) = (sight.rays, sight.background)
                let targets = sheets.map { Target($0, seenFrom: viewpoint, for: head, width: width) }
                var random = SeededRandom(seed: 5)
                let noise = (0..<1009).map { _ in Float.random(in: -4...4, using: &random) }
                return SharedPicture(buffer: try TestPicture.painted(width: width, height: height) { x, y in
                    let index = y * width + x
                    let color = targets.lazy.compactMap { $0.color(along: rays[index]) }.first ?? background.values[index]
                    let level = simd_clamp(color * light + noise[index % noise.count], .zero, SIMD3(repeating: 255))
                    return PixelColor(red: UInt8(level.x), green: UInt8(level.y), blue: UInt8(level.z))
                })
            }
        }
        return try picture.get().buffer
    }
}

extension PosterCamera {
    /// 正面を向いているときに、画素ごとに見えるものです。
    ///
    /// 求めるのに時間がかかります。並んで動く試験を待たせないように、`PixelWork.filming` の中で、初めて使うときに求めます。
    private final class Sight: @unchecked Sendable {
        private let viewpoint: GlassesViewpoint
        private let width: Int
        private let height: Int

        /// 画素ごとの視線です。
        lazy var rays: [SIMD3<Float>] = (0..<width * height).map { index in
            let (y, x) = index.quotientAndRemainder(dividingBy: width)
            let point = CGPoint(x: (Double(x) + 0.5) / Double(width), y: 1 - (Double(y) + 0.5) / Double(height))
            return viewpoint.place(at: point, distance: 1)! - viewpoint.position
        }
        /// 後ろに見える模様です。
        lazy var background = Texels(Poster(seed: 900, height: Double(height) / Double(width)), width: width)

        init(_ viewpoint: GlassesViewpoint, width: Int, height: Int) {
            (self.viewpoint, self.width, self.height) = (viewpoint, width, height)
        }
    }

    /// 画素の色です。赤、緑、青の順で、最大は255です。
    private struct Texels {
        let width: Int
        let height: Int
        let values: [SIMD3<Float>]

        init(_ poster: Poster, width: Int) {
            let image = try! poster.image(width: width)
            (self.width, height) = (image.width, image.height)
            let (data, rowBytes) = (image.dataProvider!.data! as Data, image.bytesPerRow)
            values = (0..<image.width * image.height).map { index in
                let start = index / image.width * rowBytes + index % image.width * 4
                return [Float(data[start]), Float(data[start + 1]), Float(data[start + 2])]
            }
        }

        /// 画素の間を補った色です。位置は、左上を(0, 0)、右下を(1, 1)とします。
        func color(at place: SIMD2<Float>) -> SIMD3<Float> {
            let point = simd_clamp(place * [Float(width), Float(height)] - 0.5, .zero, [Float(width) - 1.01, Float(height) - 1.01])
            let (column, row) = (Int(point.x), Int(point.y))
            let (start, right, below) = (row * width + column, point.x - Float(column), point.y - Float(row))
            return simd_mix(
                simd_mix(values[start], values[start + 1], SIMD3(repeating: right)),
                simd_mix(values[start + width], values[start + width + 1], SIMD3(repeating: right)), SIMD3(repeating: below))
        }
    }

    /// 視線の先の色を読めるようにした、置いた画像です。
    private struct Target {
        private let texels: Texels
        private let hidden: Float
        /// 視線から、画像の中の位置を求める行列です。
        private let inverse: simd_float3x3

        init(_ sheet: Sheet, seenFrom viewpoint: GlassesViewpoint, for head: HeadPose, width: Int) {
            let turn = head.orientation.inverse
            let (center, orientation) = (turn.act(sheet.position), turn * sheet.orientation)
            let right = orientation.act([sheet.width, 0, 0])
            let down = orientation.act([0, -sheet.width * Float(sheet.poster.height), 0])
            inverse = simd_float3x3(right, down, center - (right + down) / 2 - viewpoint.position).inverse
            hidden = sheet.hidden
            // 写る大きさに合わせて描くと、縮めたときのちらつきが出ません。
            let apparent = Float(viewpoint.lens.focalLength.x) * Float(width) * sheet.width / simd_length(center)
            texels = Texels(sheet.poster, width: Int(apparent.rounded(.up)))
        }

        /// 視線が画像に当たらなければ `nil` です。
        func color(along ray: SIMD3<Float>) -> SIMD3<Float>? {
            let hit = inverse * ray
            guard hit.z > 0 else { return nil }
            let place = SIMD2(hit.x, hit.y) / hit.z
            return place.x >= hidden && place.y >= 0 && place.x < 1 && place.y < 1 ? texels.color(at: place) : nil
        }
    }
}
