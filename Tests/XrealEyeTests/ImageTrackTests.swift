import Foundation
import simd
import Testing
@testable import XrealEye

/// 前のコマまでの動きから、次の場所と向きを見込むことを確かめます。
struct ImageTrackTests {
    private static func image(x: Float, angle: Float) -> TrackedImage {
        TrackedImage(
            name: "カード", position: [x, 0, -1], orientation: simd_quatf(angle: angle, axis: [0, 1, 0]), width: 0.3, height: 0.2)
    }

    private static let start = ImageTrack(index: 0, image: image(x: 0, angle: 0), time: 1, after: nil)

    private static func check(
        _ expected: (position: SIMD3<Float>, orientation: simd_quatf), x: Float, angle: Float,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(simd_distance(expected.position, [x, 0, -1]) < 1e-5, sourceLocation: sourceLocation)
        let orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
        #expect(simd_length(expected.orientation.vector - orientation.vector) < 1e-5, sourceLocation: sourceLocation)
    }

    @Test func 同じ速さで動き続けると見込む() {
        let track = ImageTrack(index: 0, image: Self.image(x: 0.02, angle: 0.1), time: 1.03, after: Self.start)
        Self.check(track.expected(at: 1.045), x: 0.03, angle: 0.15)
        Self.check(track.expected(at: 1.06), x: 0.04, angle: 0.2)
        // 途切れたときは、2コマ分までしか進めません。
        Self.check(track.expected(at: 1.4), x: 0.06, angle: 0.3)
    }

    @Test(arguments: [
        // 間が空いたとき、別の画像に替わったとき、傾きの取り違えを直したときです。
        (index: 0, angle: 0.1, time: 1.2), (index: 1, angle: 0.1, time: 1.03), (index: 0, angle: 0.4, time: 1.03),
    ] as [(index: Int, angle: Float, time: TimeInterval)])
    func 続けて動いてきたとみなせなければ止まっていると見込む(index: Int, angle: Float, time: TimeInterval) {
        let track = ImageTrack(index: index, image: Self.image(x: 0.02, angle: angle), time: time, after: Self.start)
        Self.check(track.expected(at: time + 0.03), x: 0.02, angle: angle)
    }
}
