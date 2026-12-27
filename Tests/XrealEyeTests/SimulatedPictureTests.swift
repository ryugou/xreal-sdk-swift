import CoreGraphics
import simd
import Testing
@testable import XrealEye

/// 模擬のメガネのまわりに置く画像が、使えない値を受け取らないことを確かめます。
struct SimulatedPictureTests {
    private static func picture(
        position: SIMD3<Float> = [0, 0, -1], orientation: simd_quatf? = nil, width: Float = 0.4
    ) throws -> SimulatedPicture {
        let image = try Poster.image(width: 4, height: 1) { _ in }
        return try SimulatedPicture(position: position, orientation: orientation, width: width, image: image)
    }

    @Test(arguments: UnusableValues.positions) func 有限の数でない場所には置けない(position: SIMD3<Float>) {
        expectError(GlassesSimulatorError.invalidPosition(position)) { try Self.picture(position: position) }
    }

    @Test(arguments: UnusableValues.lengths) func 使えない長さの幅では置けない(width: Float) {
        expectError(GlassesSimulatorError.invalidWidth(width)) { try Self.picture(width: width) }
    }

    @Test(arguments: UnusableValues.orientations) func 向きにならない値では置けない(orientation: simd_quatf) {
        expectError(GlassesSimulatorError.invalidOrientation(orientation)) { try Self.picture(orientation: orientation) }
    }

    @Test(arguments: [1e-30, 0.5, 1e30] as [Float]) func 向きの長さは1に直す(length: Float) throws {
        let turned = HeadPose.turned(left: 30, up: 20).orientation
        let picture = try Self.picture(orientation: simd_quatf(vector: turned.vector * length))
        #expect(simd_distance(try #require(picture.orientation).vector, turned.vector) < 1e-6)
    }

    @Test func 渡した場所と幅のまま置く() throws {
        let picture = try Self.picture(position: [0.1, -0.2, -3], width: 1.5)
        #expect(picture.position == [0.1, -0.2, -3])
        #expect(picture.width == 1.5)
        #expect(picture.orientation == nil)
    }
}
