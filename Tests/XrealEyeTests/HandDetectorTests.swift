// シミュレータでは、Visionが手を見つけません。
#if os(macOS)
import CoreGraphics
import CoreVideo
import Foundation
import simd
import Testing
import Vision
@testable import XrealEye

/// 映像に写った手をVisionで調べ、関節の見える方向に直せることを確かめます。
///
/// 違う向きの映像を同時に調べると、手を見落とすことがあるため、1つずつ動かします。
@Suite(.serialized) struct HandDetectorTests {
    private static let camera = GlassesCalibration.typical.camera!
    private static let detector = HandDetector(lens: camera.lens)

    private static func hand(isLeft: Bool = false) -> SyntheticHand {
        SyntheticHand(isLeft: isLeft, wrist: [isLeft ? -0.05 : 0.05, -0.12, -0.42])
    }

    /// 見つけた関節と本当の関節の、見える方向の差の平均です。
    private static func gap(_ found: HandSight, _ hand: SyntheticHand) -> Double {
        let gaps = zip(found.directions, hand.sighting(from: camera).sight.directions).map { simd_distance($0, $1) }
        return gaps.reduce(0, +) / Double(gaps.count)
    }

    @Test(arguments: [false, true], HandDetector.Turn.allCases) func 描いた手の関節の見える方向が分かる(isLeft: Bool, turn: HandDetector.Turn) throws {
        let hand = Self.hand(isLeft: isLeft)
        let picture = try SyntheticHand.picture(of: hand, from: Self.camera)
        let sighting = try #require(try Self.detector.hands(in: picture, turned: turn).first)
        let (found, truth) = (sighting.sight, hand.sighting(from: Self.camera).sight)
        #expect(Self.gap(found, hand) < 0.04)
        // 関節の名前を取り違えていれば、別の指の先に近くなります。
        let tips = [HandJoint.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip].map { HandSight.joints.firstIndex(of: $0)! }
        for tip in tips {
            #expect(tips.min { simd_distance(found.directions[tip], truth.directions[$0]) < simd_distance(found.directions[tip], truth.directions[$1]) } == tip)
        }
        #expect(sighting.isTurned == (turn != .none))
        // 描いた手の左右の判定と確からしさは、Visionの答えのとおりであることだけを確かめます。
        let request = VNDetectHumanHandPoseRequest()
        let orientations: [HandDetector.Turn: CGImagePropertyOrientation] = [.none: .up, .left: .left, .right: .right]
        try VNImageRequestHandler(cvPixelBuffer: picture, orientation: orientations[turn]!).perform([request])
        let answer = try #require(request.results?.first)
        #expect(sighting.isLeft == (answer.chirality == .left))
        #expect(found.confidences.first == Double(try answer.recognizedPoint(.wrist).confidence))
        #expect(found.confidences.last == Double(try answer.recognizedPoint(.littleTip).confidence))
    }

    @Test(arguments: HandDetector.Turn.allCases) func 両手を見つける(turn: HandDetector.Turn) throws {
        let (left, right) = (SyntheticHand(isLeft: true, wrist: [-0.15, -0.12, -0.48]), SyntheticHand(wrist: [0.15, -0.12, -0.48]))
        let found = try Self.detector.hands(in: SyntheticHand.picture(of: left, right, from: Self.camera), turned: turn)
        #expect(found.count == 2)
        for hand in [left, right] { #expect(found.contains { Self.gap($0.sight, hand) < 0.04 }) }
    }

    @Test func 違う向きを同時に調べても見落とさない() async throws {
        let picture = SharedPicture(buffer: try SyntheticHand.picture(of: Self.hand(), from: Self.camera))
        let counts = try await withThrowingTaskGroup(of: Int.self) { group in
            for turn in HandDetector.Turn.allCases + HandDetector.Turn.allCases {
                group.addTask { try Self.detector.hands(in: picture.buffer, turned: turn).count }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(counts == [1, 1, 1, 1, 1, 1])
    }

    /// 手の長さは、省くか、渡します。渡した分だけ、近くにあるものとします。
    @Test(arguments: [(nil, 1), (0.1335, 0.75)] as [(Float?, Float)])
    func コマを渡すと手の場所が分かる(handLength: Float?, share: Float) async throws {
        let hand = Self.hand()
        let log = LockedBox<[TrackedHands]>([])
        let record: @Sendable (TrackedHands) -> Void = { hands in log.mutate { $0.append(hands) } }
        let tracker = try handLength.map { try HandTracker(camera: Self.camera, handLength: $0, onUpdate: record) }
            ?? HandTracker(camera: Self.camera, onUpdate: record)
        tracker.update(EyeFrame(pixelBuffer: try SyntheticHand.picture(of: hand, from: Self.camera), receivedAt: .now, sequence: 0))
        try #require(await waitUntil { !log.value.isEmpty })
        let found = try #require(log.value[0].right)
        for joint in HandJoint.allCases {
            let place = Self.camera.position + (hand.position(of: joint) - Self.camera.position) * share
            #expect(simd_distance(found.position(of: joint), place) < 0.07 * share)
        }
    }

    @Test(arguments: HandDetector.Turn.allCases) func 手の写っていない映像では見つけない(turn: HandDetector.Turn) throws {
        #expect(try Self.detector.hands(in: TestPicture.blank(width: 1280, height: 720), turned: turn).isEmpty)
        #expect(try Self.detector.hands(in: TestPicture.blank(width: 16, height: 16), turned: turn).isEmpty)
    }

    @Test func 調べられない形式の映像ならVisionの誤りを投げる() throws {
        do {
            _ = try Self.detector.hands(in: TestPicture.unreadable(width: 1280, height: 720), turned: .none)
            Issue.record("誤りを投げませんでした。")
        } catch {
            #expect((error as NSError).domain == VNErrorDomain)
        }
    }
}

extension SyntheticHand {
    /// カメラで撮った映像です。手と腕を、太い線で描きます。
    fileprivate static func picture(of hands: SyntheticHand..., from camera: GlassesViewpoint) throws -> CVPixelBuffer {
        let picture = try TestPicture.blank(width: 1280, height: 720)
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        let context = try #require(CGContext(
            data: CVPixelBufferGetBaseAddress(picture), width: 1280, height: 720, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(picture), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(CGColor(gray: 0.35, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for hand in hands { hand.draw(in: context, from: camera) }
        return picture
    }

    private func draw(in context: CGContext, from camera: GlassesViewpoint) {
        func color(_ light: Double) -> CGColor { CGColor(srgbRed: 0.85 * light, green: 0.64 * light, blue: 0.52 * light, alpha: 1) }
        func point(_ place: SIMD3<Float>) -> CGPoint {
            let point = camera.point(of: place) ?? .zero
            return CGPoint(x: point.x * 1280, y: point.y * 720)
        }
        /// 手の1 mmが写る画素数です。
        let pixel = Double(camera.lens.focalLength.x) * 1280 * 0.001 / Double(simd_distance(wrist, camera.position))
        /// 点をつなぐ太い線に、暗い縁と明るい真ん中を付けます。
        func draw(_ points: [CGPoint], width: Double) {
            for (share, light) in [(1.0, 0.7), (0.88, 0.95), (0.5, 1.05)] {
                context.setStrokeColor(color(light))
                context.setLineWidth(width * share * pixel)
                context.addLines(between: points)
                context.strokePath()
            }
        }
        // 腕は、映像の端の外まで伸ばします。
        let (end, near) = (point(wrist), point(wrist + orientation.act([0, 0, 0.02])))
        draw([CGPoint(x: end.x + (near.x - end.x) * 40, y: end.y + (near.y - end.y) * 40), end], width: 50)
        let palm = [HandJoint.wrist, .indexProximal, .middleProximal, .ringProximal, .littleProximal].map(position)
        for (width, light) in [(37.0, 0.7), (34, 0.95), (17, 1.02)] {
            context.setStrokeColor(color(light))
            context.setFillColor(color(light))
            context.setLineWidth(width * pixel)
            context.addLines(between: palm.map(point))
            context.closePath()
            context.drawPath(using: .fillStroke)
        }
        for (joints, width) in [
            ([.thumbMetacarpal, .thumbProximal, .thumbDistal, .thumbTip], 21),
            ([.indexProximal, .indexIntermediate, .indexDistal, .indexTip], 17),
            ([.middleProximal, .middleIntermediate, .middleDistal, .middleTip], 17.5),
            ([.ringProximal, .ringIntermediate, .ringDistal, .ringTip], 16.5),
            ([.littleProximal, .littleIntermediate, .littleDistal, .littleTip], 14.5),
        ] as [([HandJoint], Double)] {
            draw(joints.map { point(position(of: $0)) }, width: width)
        }
    }
}
#endif
