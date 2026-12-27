import CoreVideo
import Foundation
import simd
import Vision

/// 映像のコマから、手の関節が写っているところを調べます。
struct HandDetector {
    /// 1コマから見つける手の数の上限です。
    static let handLimit = 2

    /// 映像を回して調べる向きです。
    ///
    /// Visionは、同じ手でも、回した映像でだけ見つけることがあります。指を曲げて、甲を見せた手では、とくに多くなります。
    enum Turn: CaseIterable, Sendable {
        case none, left, right

        /// 次に調べる向きです。
        var next: Turn {
            switch self {
            case .none: .left
            case .left: .right
            case .right: .none
            }
        }
    }

    let lens: LensModel

    /// 映像を1つずつ調べるための錠です。
    ///
    /// Visionは、違う向きに回した映像を同時に調べると、誤りを知らせずに、片方の手を見落とします。
    private static let lock = NSLock()

    /// ``HandSight/joints`` の順に並べた、Visionの関節の名前です。
    private static let names: [VNHumanHandPoseObservation.JointName] = [
        .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip, .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip, .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]

    /// 写っている手です。調べられなければ、Visionの誤りを投げます。
    func hands(in picture: CVPixelBuffer, turned turn: Turn) throws -> [HandFinder.Sighting] {
        let request = VNDetectHumanHandPoseRequest()
        request.maximumHandCount = Self.handLimit
        let orientation: CGImagePropertyOrientation = switch turn {
        case .none: .up
        case .left: .left
        case .right: .right
        }
        let handler = VNImageRequestHandler(cvPixelBuffer: picture, orientation: orientation)
        try Self.lock.withLock { try handler.perform([request]) }
        return try (request.results ?? []).compactMap { try sighting($0, turned: turn) }
    }

    /// 関節がそろっていない手には `nil` を返します。
    private func sighting(_ hand: VNHumanHandPoseObservation, turned turn: Turn) throws -> HandFinder.Sighting? {
        let points = try hand.recognizedPoints(.all)
        var sight = HandSight(directions: [], confidences: [])
        for name in Self.names {
            guard let point = points[name] else { return nil }
            // Visionの位置は、回した映像の左下が(0, 0)です。回す前の、左上が(0, 0)の位置に直します。
            let (x, y) = (point.location.x, point.location.y)
            let place: SIMD2<Double> = switch turn {
            case .none: [x, 1 - y]
            case .left: [y, x]
            case .right: [1 - y, 1 - x]
            }
            sight.directions.append(lens.direction(at: place))
            sight.confidences.append(Double(point.confidence))
        }
        let isLeft: Bool? = switch hand.chirality {
        case .left: true
        case .right: false
        default: nil
        }
        return HandFinder.Sighting(sight: sight, isLeft: isLeft, isTurned: turn != .none)
    }
}
