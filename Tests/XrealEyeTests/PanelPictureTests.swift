import CoreVideo
import Metal
import simd
import Testing
import VideoToolbox
@testable import XrealEye

/// 板に映す画像を、どの形式でも受け取り、細部を残して画面に出すことを確かめます。
struct PanelPictureTests {
    /// 画面の画素と板の点がちょうど重なる視点です。
    private static let calibration = GlassesCalibration(leftEye: eye, rightEye: eye, camera: nil)
    private static let eye = GlassesViewpoint(
        position: .zero, orientation: HeadPose.front.orientation, lens: LensModel(focalLength: [1.25, 1.25 * 16 / 9], center: [0.5, 0.5]))
    private static let screen = SIMD2(160, 90)

    /// 板を、頭に固定して画面に出した結果です。
    ///
    /// - Parameters:
    ///   - step: 画像の何画素分を、画面の1画素に出すかです。
    ///   - shift: 画像を、画面の何画素分、右と下へずらすかです。
    private static func show(_ picture: CVPixelBuffer, step: Float = 1, shift: SIMD2<Float> = .zero) async throws -> TestTexture {
        // 1 m先では、画面の幅が0.8 mに当たります。
        let pixel = 0.8 / Float(screen.x)
        let panel = try GlassesPanel(
            position: [shift.x * pixel, -shift.y * pixel, -1], width: Float(CVPixelBufferGetWidth(picture)) / step * pixel,
            picture: picture)
        panel.isFixedToHead = true
        try panel.turn(to: HeadPose.front.orientation)
        let bench = try SpaceBench(
            width: screen.x, height: screen.y, displayMode: .mono, calibration: calibration, panels: [panel])
        await bench.refresh()
        return bench.screen
    }

    @Test func 等倍では元の画素のまま出す() async throws {
        let picture = try TestPicture.noise(width: Self.screen.x, height: Self.screen.y)
        // 濃さもでたらめなので、透けない画像にします。
        let opaque = try TestPicture.painted(width: Self.screen.x, height: Self.screen.y) { x, y in
            PixelProbe.color(in: picture, x: x, y: y) ?? .black
        }
        let colors = try (0..<Self.screen.x * Self.screen.y).map { index in
            try #require(PixelProbe.color(in: opaque, x: index % Self.screen.x, y: index / Self.screen.x))
        }
        await (try Self.show(opaque)).compare(tolerance: 1) { x, y in colors[y * Self.screen.x + x] }
    }

    @Test func 端の画素は板が覆う割合だけ重ねる() async throws {
        // 画面の100.5×50.5画素に出すので、上下左右の端の画素は、4分の1だけ覆われます。
        let picture = try TestPicture.painted(width: 201, height: 101) { _, _ in .white }
        let screen = try await Self.show(picture, step: 2)
        let quarter = PixelColor(red: 64, green: 64, blue: 64)
        for (x, y) in [(29, 45), (130, 45), (80, 19), (80, 70)] {
            #expect(screen.color(x: x, y: y).isClose(to: quarter, tolerance: 1), "(\(x), \(y)) \(screen.color(x: x, y: y))")
        }
        for (x, y) in [(30, 45), (129, 45), (80, 20), (80, 69)] { #expect(screen.color(x: x, y: y) == .white) }
        for (x, y) in [(28, 45), (131, 45), (80, 18), (80, 71)] { #expect(screen.color(x: x, y: y) == .black) }
    }

    @Test func 拡大したときに細かい模様をぼかさない() async throws {
        // 左右と上下に8画素ごとの波で明るさを変えます。隣り合う2画素だけから補うと、明るさの差が小さくなります。
        @Sendable func color(_ pixel: SIMD2<Double>) -> PixelColor {
            PixelColor(red: Self.level(0.5 + 0.4 * sin(pixel.x * .pi / 4)), green: Self.level(0.5 + 0.4 * sin(pixel.y * .pi / 4)), blue: 0)
        }
        let picture = try TestPicture.painted(width: 120, height: 68) { x, y in color([Double(x) + 0.5, Double(y) + 0.5]) }
        let screen = try await Self.show(picture, step: 0.7, shift: [0.3, 0.2])
        await screen.compare(tolerance: 4) { x, y in
            let place = SIMD2(Double(x), Double(y)) + 0.5 - [80.3, 45.2]
            return color(place * 0.7 + [60, 34])
        }
    }

    @Test(arguments: [(Float(1.6), 30), (2, 40), (2.5, 20), (3, 10), (4, 5)])
    func 縮めたときに頭を動かしてもちらつかせない(step: Float, limit: Double) async throws {
        // 1画素ごとに、白か黒かが違う模様です。画面の1画素に入る範囲の平均と比べます。
        let (width, height) = (Int(Float(Self.screen.x) * step) + 16, Int(Float(Self.screen.y) * step) + 16)
        let dots = (0..<width * height).map { _ in Bool.random() }
        let picture = try TestPicture.painted(width: width, height: height) { x, y in dots[y * width + x] ? .white : .black }
        for shift in [SIMD2<Float>(0, 0), [0.25, 0.4], [0.5, 0.7]] {
            let screen = try await Self.show(picture, step: step, shift: shift)
            let error = await PixelWork.checking.run {
                Self.error(of: screen.colors) { x, y in
                    let middle = (SIMD2(Float(x), Float(y)) + 0.5 - SIMD2(Float(Self.screen.x), Float(Self.screen.y)) / 2 - shift) * step
                    let place = middle + SIMD2(Float(width), Float(height)) / 2
                    return Self.average(dots, width: width, from: place - step / 2, to: place + step / 2)
                }
            }
            // 平均しないと、差は50から130ほどになります。
            #expect(error < limit, "縮める割合 \(step)、ずらす量 \(shift)、差 \(error)")
        }
    }

    @Test(arguments: [2, 2.5, 3, 4], [0, 0.25, 0.5])
    func 縮めても画面の1画素より広くはぼかさない(step: Double, shift: Double) async throws {
        // 画面の1画素ごとに山と谷が入れ替わる、明るさの波です。左右の波を赤、上下の波を緑で表します。
        // 幅がwの範囲で平均した波の高さは、sin(πw/2)/(πw/2)倍です。画像の画素には、その範囲で平均した明るさを入れます。
        @Sendable func light(_ place: Double, width: Double) -> UInt8 {
            Self.level(0.5 + 0.4 * sin(.pi * width / 2) / (.pi * width / 2) * cos(.pi * place))
        }
        // 画像を、画像の画素の何個分ずらすかを変え、山と谷の場所はそのままにします。
        let colors = [Self.screen.x, Self.screen.y].map { length in
            let count = Int(Double(length) * step) + 16
            return (0..<count).map { index in
                light((Double(index) + 0.5 - Double(count) / 2 + shift) / step + Double(length) / 2 - 0.5, width: 1 / step)
            }
        }
        let picture = try TestPicture.painted(width: colors[0].count, height: colors[1].count) { x, y in
            PixelColor(red: colors[0][x], green: colors[1][y], blue: 0)
        }
        let screen = try await Self.show(picture, step: Float(step), shift: SIMD2(repeating: Float(shift / step)))
        await screen.compare(tolerance: 5) { x, y in
            PixelColor(red: light(Double(x), width: 1), green: light(Double(y), width: 1), blue: 0)
        }
    }

    /// 明るさ（0〜255）の差の、二乗平均の平方根です。縦と横に3画素ごとに比べます。
    private static func error(of colors: [PixelColor], from expected: (_ x: Int, _ y: Int) -> Double) -> Double {
        var differences: [Double] = []
        for y in stride(from: 0, to: screen.y, by: 3) {
            for x in stride(from: 0, to: screen.x, by: 3) {
                differences.append(Double(colors[y * screen.x + x].red) - Double(level(expected(x, y))))
            }
        }
        return (differences.reduce(0) { $0 + $1 * $1 } / Double(differences.count)).squareRoot()
    }

    /// 範囲の中の、白い画素が占める割合です。
    private static func average(_ dots: [Bool], width: Int, from low: SIMD2<Float>, to high: SIMD2<Float>) -> Double {
        var (light, area) = (Float(0), Float(0))
        for y in Int(low.y)...Int(high.y) {
            for x in Int(low.x)...Int(high.x) {
                let part = max(min(high.x, Float(x) + 1) - max(low.x, Float(x)), 0) * max(min(high.y, Float(y) + 1) - max(low.y, Float(y)), 0)
                area += part
                if dots[y * width + x] { light += part }
            }
        }
        return Double(light / area)
    }

    /// 光の強さ（0〜1）を、画面の値に直します。
    private static func level(_ light: Double) -> UInt8 {
        UInt8((255 * (light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055)).rounded())
    }

    @Test(arguments: [
        kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_32ARGB,
    ], [true, false])
    func 動画やカメラの形式の画像も出す(format: OSType, usesSurface: Bool) async throws {
        let attributes = usesSurface ? [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] : [:]
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, format, attributes as CFDictionary, &created)
        let picture = try #require(created)
        #expect((CVPixelBufferGetIOSurface(picture) != nil) == usesSurface)
        var converter: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &converter)
        let source = try TestPicture.split(width: 640, height: 360)
        #expect(VTPixelTransferSessionTransferImage(try #require(converter), from: source, to: picture) == noErr)
        let screen = try await Self.show(picture, step: 4)
        for (x, color) in [(40, PixelColor.red), (120, .blue)] {
            #expect(screen.color(x: x, y: 45).isClose(to: color, tolerance: 4), "\(screen.color(x: x, y: 45))")
        }
    }

    @Test func 大きさが変わっても最後の画像を出し出せない画像なら理由をログに出して前の画像を残す() async throws {
        let log = PackageLog("GlassesPanel")
        let pictures = [
            try Self.converted(.red, width: 32, height: 18), try Self.converted(.blue, width: 32, height: 36),
            try TestPicture.unreadable(width: 16, height: 9), try Self.converted(.red, width: 32, height: 18),
            try TestPicture.painted(width: 16_385, height: 1) { _, _ in .blue },
        ].map(SharedPicture.init)
        let count = LockedBox(0)
        let panel = try GlassesPanel.centered { _ in
            defer { count.mutate { $0 += 1 } }
            return pictures[count.value].buffer
        }
        let bench = try SpaceBench(width: 64, height: 36, displayMode: .mono, panels: [panel])
        // 青い画像は縦が2倍なので、板も縦に2倍になり、画面の上まで届きます。
        for (middle, above) in [(PixelColor.red, PixelColor.black), (.blue, .blue), (.blue, .blue), (.red, .black), (.red, .black)] {
            await bench.refresh()
            #expect(bench.screen.color(x: 32, y: 18).isClose(to: middle, tolerance: 4))
            #expect(bench.screen.color(x: 32, y: 4).isClose(to: above, tolerance: 4))
        }
        let expected = [
            "NSOSStatusErrorDomain \(kVTPixelTransferNotSupportedErr)", "\(UnsupportedTextureSize(width: 16_385, height: 1))",
        ].map { LoggedEvent(.error, "failed to show picture: \($0)") }
        #expect(try await log.events(including: expected) == expected)
    }

    @Test func 同じ画像を受け取り続ける間は形式を直し直さない() throws {
        let device = try SpaceCompositor.shared.get().device
        let panel = try GlassesPanel(position: [0, 0, -1], width: 0.4, picture: try Self.converted(.red, width: 32, height: 18))
        let first = try #require(panel.picture(at: 0, device: device))
        let second = try #require(panel.picture(at: 1, device: device))
        #expect(first.content.texture === second.content.texture)
    }

    @Test func いくつものスレッドから同時に求めても画像とテクスチャが混ざらない() async throws {
        let device = try SpaceCompositor.shared.get().device
        let pictures = try [PixelColor.red, .blue].map { color in
            SharedPicture(buffer: try TestPicture.painted(width: 16, height: 9) { _, _ in color })
        }
        let panel = try GlassesPanel.centered { time in pictures[Int(time) % 2].buffer }
        let mixed = LockedBox(0)
        await repeatConcurrently(20_000) { index in
            guard let content = panel.picture(at: Double(index), device: device)?.content,
                  content.texture.iosurface === CVPixelBufferGetIOSurface(content.buffer)?.takeUnretainedValue() else {
                return mixed.mutate { $0 += 1 }
            }
        }
        #expect(mixed.value == 0)
    }

    /// 形式を直さないと出せない、一色の画像です。
    private static func converted(_ color: PixelColor, width: Int, height: Int) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &created)
        let picture = try #require(created)
        let source = try TestPicture.painted(width: width, height: height) { _, _ in color }
        var converter: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &converter)
        #expect(VTPixelTransferSessionTransferImage(try #require(converter), from: source, to: picture) == noErr)
        return picture
    }

    @Test func GPUが読み終わるまで画像を手放さない() async throws {
        let compositor = try SpaceCompositor.shared.get()
        let blocker = try #require(compositor.device.makeSharedEvent())
        let target = try TestTexture(width: 64, height: 36, pixelFormat: SpaceCompositor.screenFormat)
        weak var kept: Marker?
        do {
            let (picture, marker) = (try TestPicture.split(), Marker())
            // 画像がなくなると、付けたものもなくなります。
            CVBufferSetAttachment(picture, "test" as CFString, marker, .shouldNotPropagate)
            kept = marker
            let panel = try GlassesPanel(position: [0, 0, -1], width: 0.4, picture: picture)
            let shown = try #require(panel.picture(at: 0, device: compositor.device))
            let commands = try compositor.compose(
                nil, [shown], on: [GlassesCalibration.typical.centerEye], for: .front, onto: target.texture)
            commands.encodeWaitForEvent(blocker, value: 1)
            commands.commit()
        }
        #expect(kept != nil)
        blocker.signaledValue = 1
        #expect(await waitUntil { kept == nil })
    }
}

private final class Marker {}

extension PixelColor {
    fileprivate static let white = PixelColor(red: 255, green: 255, blue: 255)
}
