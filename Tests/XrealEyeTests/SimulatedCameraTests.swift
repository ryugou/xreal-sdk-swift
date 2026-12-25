import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import simd
import Testing
@testable import XrealEye

/// 模擬のEyeのカメラが描く絵です。画素ごとに視線を伸ばして求めた、見えるはずのものと比べます。
@Suite(.serialized)
struct SimulatedCameraTests {
    /// 位置と向きの計算の誤りに気づけるように、傾けて取り付けたカメラです。
    private static let viewpoint = PosterCamera.small.viewpoint
    private static let heads: [HeadPose] = [
        .front, .turned(left: 12, up: -8, tilted: 20), .turned(left: -15, up: -12, tilted: -10),
    ]
    /// 左上、右上、左下、右下の順の、画像の色です。
    private static let colors = [
        PixelColor(red: 230, green: 40, blue: 40), PixelColor(red: 40, green: 200, blue: 40),
        PixelColor(red: 40, green: 40, blue: 230), PixelColor(red: 230, green: 200, blue: 40),
    ]
    private static let sky = PixelColor(red: 153, green: 168, blue: 184)
    private static let ground = PixelColor(red: 115, green: 110, blue: 105)
    private static let line = PixelColor(red: 217, green: 217, blue: 217)
    private static let front = PixelColor(red: 242, green: 115, blue: 26)

    // MARK: - 置いた画像

    @Test(arguments: heads) func 置いた画像は近いものから順に見えるとおりの場所と形で写る(head: HeadPose) async throws {
        // 近い順です。2枚目は、1枚目の後ろに一部が隠れます。
        let boards = [
            PanelGeometry(
                position: [-0.15, 0.05, -0.8], orientation: simd_quatf(angle: 0.5, axis: simd_normalize([0.3, 1, 0])),
                size: [0.4, 0.3]),
            PanelGeometry(position: [0.25, -0.35, -0.9], orientation: simd_quatf(angle: -1.2, axis: [1, 0, 0]), size: [0.4, 0.3]),
            PanelGeometry(
                position: [0.1, 0.1, -1.4], orientation: simd_quatf(angle: -0.4, axis: simd_normalize([1, 1, 0])),
                size: [0.6, 0.45]),
        ]
        // 裏を向けた画像と、利用者の後ろにある画像です。いちばん近くにあっても、写りません。
        let hidden = ([(-0.5, .pi), (0.5, 0), (0.5, .pi)] as [(Float, Float)]).map { z, turn in
            PanelGeometry(position: [0, 0, z], orientation: simd_quatf(angle: turn, axis: [0, 1, 0]), size: [0.4, 0.3])
        }
        let image = try Self.image(height: 0.75)
        let pictures = try ([boards[2]] + hidden + [boards[0], boards[1]]).map {
            try SimulatedPicture(position: $0.position, orientation: $0.orientation, width: $0.size.x, image: image)
        }
        let frame = try await Self.frame(of: pictures, for: head)
        let seen = await Self.compare(frame, for: head) { ray, origin in
            for (index, board) in boards.enumerated() {
                guard let place = board.place(along: ray, from: origin), place.min() >= 0, place.max() < 1 else { continue }
                return Sight(what: index, color: Self.colors[(place.y < 0.5 ? 0 : 2) + (place.x < 0.5 ? 0 : 1)])
            }
            return nil
        }
        #expect(Set(seen) == [0, 1, 2])
    }

    @Test func 向きを省いた画像は表を利用者に向ける() async throws {
        let position = SIMD3<Float>(0.5, -0.3, -0.9)
        let image = try Self.image(height: 1)
        let facing = try SimulatedPicture(position: position, orientation: .facingViewer(from: position), width: 0.3, image: image)
        let frames = [
            try await Self.frame(of: [try SimulatedPicture(position: position, width: 0.3, image: image)]),
            try await Self.frame(of: [facing]), try await Self.frame(of: []),
        ]
        #expect(Self.pixels(of: frames[0]) == Self.pixels(of: frames[1]))
        #expect(Self.pixels(of: frames[0]) != Self.pixels(of: frames[2]))
    }

    /// 面を延ばした先の地平線は、仰角15度です。画像は、映像の下半分に写ります。
    @Test func 寝かせた画像は面を延ばした先の絵を変えない() async throws {
        let floor = try SimulatedPicture(
            position: [0.1, -0.35, -1], orientation: simd_quatf(angle: -75 * .pi / 180, axis: [1, 0, 0]), width: 0.4,
            image: try Self.image(height: 0.75))
        let (empty, frame) = (try await Self.frame(of: []), try await Self.frame(of: [floor]))
        let upperHalf = SimulatedCamera.width * SimulatedCamera.height / 2 * 4
        #expect(Self.pixels(of: frame).prefix(upperHalf) == Self.pixels(of: empty).prefix(upperHalf))
        #expect(Self.pixels(of: frame) != Self.pixels(of: empty))
    }

    @Test func 透ける画像は後ろの絵と混ざる() async throws {
        let half = try Poster.image(width: 100, height: 1) { context in
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.5))
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let white = try Poster.image(width: 100, height: 1) { $0.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        let frame = try await Self.frame(of: [
            try SimulatedPicture(position: [0, 0, -1], width: 0.3, image: half),
            try SimulatedPicture(position: [0, 0, -2], width: 1, image: white),
        ])
        let color = try Self.color(of: [0, 0, -1], in: frame)
        #expect(color.isClose(to: PixelColor(red: 255, green: 127, blue: 127), tolerance: 2), "\(color)")
    }

    /// 1画素に、約8つの升目が入ります。
    @Test func 縮んで写る細かい模様は平均の色になる() async throws {
        let image = try Poster.image(width: 1024, height: 1) { context in
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.setFillColor(gray: 0, alpha: 1)
            for index in 0..<1024 * 1024 where (index / 1024 + index % 1024).isMultiple(of: 2) {
                context.fill(CGRect(x: Double(index % 1024) / 1024, y: Double(index / 1024) / 1024, width: 1.0 / 1024, height: 1.0 / 1024))
            }
        }
        let frame = try await Self.frame(of: [try SimulatedPicture(position: [0, 0, -1], width: 0.2, image: image)])
        for x in stride(from: Float(-0.08), through: 0.08, by: 0.02) {
            let color = try Self.color(of: [x, x / 2, -1], in: frame)
            #expect(color.isClose(to: PixelColor(red: 127, green: 127, blue: 127), tolerance: 6), "\(color)")
        }
    }

    @Test(arguments: [(1, 1), (6000, 40), (1, 5000)]) func 小さすぎる画像と大きすぎる画像も写る(width: Int, height: Int) async throws {
        let ratio = Double(height) / Double(width)
        let image = try Poster.image(width: width, height: ratio) { context in
            context.setFillColor(PixelColor.blue.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: ratio))
        }
        let position = SIMD3<Float>(0.1, 0.1, -1)
        let frame = try await Self.frame(of: [
            try SimulatedPicture(position: position, width: Float(min(1, 1 / ratio)) * 0.8 + 0.02, image: image),
        ])
        #expect(try Self.color(of: position, in: frame).isClose(to: .blue, tolerance: 2))
    }

    // MARK: - まわりの景色

    @Test(arguments: heads) func 景色は水平線の上と下で色が違う(head: HeadPose) async throws {
        let frame = try await Self.frame(of: [], for: head)
        let seen = await Self.compare(frame, for: head) { ray, _ in
            let direction = simd_normalize(ray)
            // 10度ごとの線の上は、別の試験で確かめます。
            let angles = SIMD2(atan2(direction.x, -direction.z), asin(direction.y)) * 180 / .pi
            let away = abs(angles / 10 - (angles / 10).rounded(.toNearestOrEven)) * 10 * SIMD2(cos(angles.y * .pi / 180), 1)
            guard away.min() > 0.4 else { return nil }
            return angles.y > 0 ? Sight(what: 1, color: Self.sky) : Sight(what: 0, color: Self.ground)
        }
        #expect(Set(seen) == [0, 1])
    }

    /// - Parameters:
    ///   - heading: 正面から右への角度（度）です。
    ///   - elevation: 水平から上への角度（度）です。
    @Test(arguments: [
        (0, 5, front), (0, -5, front), (0, 79, front), (10, 5, line), (-10, 5, line), (5, 10, line), (-5, -10, line), (5, 0, line), (170, 5, line),
        (5, 5, sky), (95, 5, sky), (5, -5, ground), (10, 85, sky), (10, -85, ground), (180, 5, line),
    ] as [(Float, Float, PixelColor)]) func 方角の線は10度ごとに引き正面だけ色を変える(heading: Float, elevation: Float, color: PixelColor) async throws {
        let turn = HeadPose.turned(left: -heading, up: elevation)
        // その方角のものが、映像の真ん中から少し外れたところに写る向きです。
        let head = HeadPose.turned(left: 8 - heading, up: elevation - 6)
        let frame = try await Self.frame(of: [], for: head)
        let seen = try Self.color(of: turn.orientation.act([0, 0, -10000]), in: frame, for: head)
        #expect(seen.isClose(to: color, tolerance: 40), "\(seen)")
    }

    // MARK: - コマ

    @Test func GPUの資源が足りなければ理由を投げ足りれば描く() async throws {
        let sheet = try SimulatedPicture.sheet(at: [0, 0, -1])
        let camera = try Self.camera.camera.get()
        // 置いた画像を渡すところと、描くところで、1回だけ足りません。
        for pictures in [[sheet], []] {
            _ = ExhaustedQueue(camera.context.queue, isOnce: true)
            await #expect(throws: MetalUnavailable.self) { try await Self.frame(of: pictures) }
        }
        let frame = try await Self.frame(of: [sheet])
        #expect(try Self.color(of: sheet.position, in: frame).isClose(to: SimulatedPicture.sheetColor, tolerance: 2))
    }

    @Test func 次のコマを描いても持っているコマは変わらない() async throws {
        let first = try await Self.frame(of: [], for: Self.heads[1])
        let kept = Self.pixels(of: first)
        for head in Self.heads {
            let next = try await Self.frame(of: [], for: head)
            #expect(next !== first)
        }
        #expect(Self.pixels(of: first) == kept)
    }

    @Test func コマは実機と同じ大きさと形式で写真や録画にしても色が変わらない() async throws {
        let image = try Self.image(height: 1)
        let frames = [(try await Self.frame(of: []), Self.sky), (try await Self.frame(fitting: image), Self.colors[0])]
        for (frame, color) in frames {
            #expect(CVPixelBufferGetWidth(frame) == 1280)
            #expect(CVPixelBufferGetHeight(frame) == 720)
            #expect(CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA)
            #expect(Self.isOpaque(frame))
            // 録画は、この値がなければ、明るさが変わります。
            let curve = CVBufferCopyAttachment(frame, kCVImageBufferTransferFunctionKey, nil) as? String
            #expect(curve == kCVImageBufferTransferFunction_sRGB as String)
            let primaries = CVBufferCopyAttachment(frame, kCVImageBufferColorPrimariesKey, nil) as? String
            #expect(primaries == kCVImageBufferColorPrimaries_ITU_R_709_2 as String)
            let photo = try EyeFrame(pixelBuffer: frame, receivedAt: .now, sequence: 1).photo(as: .png)
            let source = try #require(CGImageSourceCreateWithData(photo as CFData, nil))
            let picture = try TestPicture.drawing(of: try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)))
            let seen = try [frame, picture].map { try #require(PixelProbe.color(in: $0, x: 560, y: 170)) }
            #expect(seen.allSatisfy { $0.isClose(to: color, tolerance: 2) }, "\(seen)")
        }
    }

    // MARK: - そのまま流す画像

    /// - Parameters:
    ///   - height: 幅を1としたときの、画像の高さです。
    ///   - area: 画像が写る範囲です。左上を原点とし、単位は画素です。
    @Test(arguments: [
        (0.25, CGRect(x: 0, y: 200, width: 1280, height: 320)), (1.5, CGRect(x: 400, y: 0, width: 480, height: 720)),
        (0.5625, CGRect(x: 0, y: 0, width: 1280, height: 720)),
    ]) func 画像の全体を収めて余白を黒にする(height: Double, area: CGRect) async throws {
        let image = try Self.image(height: height)
        let frame = try await Self.frame(fitting: image)
        for y in stride(from: 1, to: 720, by: 13) {
            for x in stride(from: 1, to: 1280, by: 13) {
                let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                // 余白との境と、色の境の画素は、混ざった色になります。
                let isMixed = [area.minX, area.midX, area.maxX].contains { abs($0 - point.x) < 3 }
                    || [area.minY, area.midY, area.maxY].contains { abs($0 - point.y) < 3 }
                guard !isMixed else { continue }
                let quarter = (point.y < area.midY ? 0 : 2) + (point.x < area.midX ? 0 : 1)
                let expected = area.contains(point) ? Self.colors[quarter] : .black
                let color = try #require(PixelProbe.color(in: frame, x: x, y: y))
                try #require(color.isClose(to: expected, tolerance: 2), "(\(x), \(y)) \(color)")
            }
        }
    }

    @Test func そのまま流す画像は替えたときだけ作り直す() async throws {
        let images = [try Self.image(height: 1), try Self.image(height: 0.5)]
        var buffers: [CVPixelBuffer] = []
        for image in [images[0], images[0], images[1], images[0]] { buffers.append(try await Self.frame(fitting: image)) }
        #expect(buffers[0] === buffers[1])
        #expect(buffers[1] !== buffers[2])
        #expect(Self.pixels(of: buffers[2]) != Self.pixels(of: buffers[3]))
        #expect(Self.pixels(of: buffers[0]) == Self.pixels(of: buffers[3]))
    }
}

extension SimulatedCameraTests {
    /// 決めたスレッドの中だけで使うカメラです。
    private struct SharedCamera: @unchecked Sendable {
        let camera = Result { try SimulatedCamera(SimulatedCameraTests.viewpoint) }
    }

    private static let camera = SharedCamera()

    private static func frame(of pictures: [SimulatedPicture], for head: HeadPose = .front) async throws -> CVPixelBuffer {
        try await film { try $0.frame(of: pictures, for: head) }
    }

    private static func frame(fitting image: CGImage) async throws -> CVPixelBuffer {
        try await film { try $0.frame(fitting: image) }
    }

    private static func film(_ draw: @escaping @Sendable (SimulatedCamera) throws -> CVPixelBuffer) async throws -> CVPixelBuffer {
        try await PixelWork.filming.run { Result { SharedPicture(buffer: try draw(try camera.camera.get())) } }.get().buffer
    }

    /// 4つに塗り分けた画像です。
    private static func image(height: Double) throws -> CGImage {
        try Poster.image(width: 400, height: height) { context in
            for (index, color) in colors.enumerated() {
                context.setFillColor(color.cgColor)
                context.fill(CGRect(
                    x: index.isMultiple(of: 2) ? 0 : 0.5, y: index < 2 ? height / 2 : 0, width: 0.5, height: height / 2))
            }
        }
    }

    /// すべての画素の値です。
    private static func pixels(of frame: CVPixelBuffer) -> Data {
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let (base, rowBytes) = (CVPixelBufferGetBaseAddress(frame)!, CVPixelBufferGetBytesPerRow(frame))
        return (0..<CVPixelBufferGetHeight(frame)).reduce(into: Data()) {
            $0.append(base.advanced(by: $1 * rowBytes).assumingMemoryBound(to: UInt8.self), count: CVPixelBufferGetWidth(frame) * 4)
        }
    }

    /// どの画素も透けていないかどうかです。97画素おきに調べます。
    private static func isOpaque(_ frame: CVPixelBuffer) -> Bool {
        let pixels = pixels(of: frame)
        return stride(from: 3, to: pixels.count, by: 4 * 97).allSatisfy { pixels[$0] == 255 }
    }

    /// この場所が写る画素の色です。
    private static func color(of place: SIMD3<Float>, in frame: CVPixelBuffer, for head: HeadPose = .front) throws -> PixelColor {
        let point = try #require(viewpoint.point(of: place, for: head))
        let (width, height) = (CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame))
        return try #require(PixelProbe.color(in: frame, x: Int(point.x * Double(width)), y: Int((1 - point.y) * Double(height))))
    }

    /// 視線の先にあるはずのものです。
    private struct Sight: Equatable {
        /// 見えるものの番号です。
        let what: Int
        let color: PixelColor
    }

    /// 調べる画素と、その中心と四隅の外側の視線です。視線は、カメラから見た方向です。
    private static let samples: [(x: Int, y: Int, rays: [SIMD3<Float>])] = {
        let offsets: [SIMD2<Double>] = [.zero, [-1.5, -1.5], [1.5, -1.5], [-1.5, 1.5], [1.5, 1.5]]
        return stride(from: 6, to: 720, by: 13).flatMap { y in
            stride(from: 6, to: 1280, by: 13).map { x in
                (x, y, offsets.map { offset in
                    let seen = viewpoint.lens.direction(at: (SIMD2(Double(x), Double(y)) + 0.5 + offset) / [1280, 720])
                    return viewpoint.orientation.act([Float(seen.x), Float(-seen.y), -1])
                })
            }
        }
    }()

    /// 視線の先にあるはずのものと、画素の色を比べます。境に近い画素は比べません。
    ///
    /// - Parameter sight: 視線とカメラの場所を渡すと、見えるはずのものを返します。`nil` を返した画素は比べません。
    /// - Returns: 比べた画素に見えたものの番号です。
    private static func compare(
        _ frame: CVPixelBuffer, for head: HeadPose, sourceLocation: SourceLocation = #_sourceLocation,
        _ sight: @escaping @Sendable (_ ray: SIMD3<Float>, _ origin: SIMD3<Float>) -> Sight?
    ) async -> [Int] {
        let frame = SharedPicture(buffer: frame)
        let origin = head.orientation.act(viewpoint.position)
        let (seen, wrong) = await PixelWork.checking.run {
            var (seen, wrong) = ([Int](), [String]())
            for (x, y, rays) in samples {
                let sights = rays.map { sight(head.orientation.act($0), origin) }
                guard let expected = sights[0], sights.allSatisfy({ $0 == expected }),
                      let color = PixelProbe.color(in: frame.buffer, x: x, y: y) else { continue }
                seen.append(expected.what)
                if !color.isClose(to: expected.color, tolerance: 2) {
                    wrong.append("(\(x), \(y)) \(color)、正しくは\(expected.color)")
                }
            }
            return (seen, wrong)
        }
        #expect(seen.count > 300, sourceLocation: sourceLocation)
        #expect(wrong.isEmpty, "違う画素が\(wrong.count)個あります。\(wrong.first ?? "")", sourceLocation: sourceLocation)
        return seen
    }
}
