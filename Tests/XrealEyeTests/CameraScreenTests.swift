import simd
import Testing
@testable import XrealEye

struct CameraScreenTests {
    private static let cameras = [GlassesCalibration.typicalCamera, GlassesCalibration.uneven.camera!]
    private static let size = SIMD2(1280.0, 720)

    @Test(arguments: cameras)
    func 映像の全体を映像の中央と同じ細かさで写す(camera: GlassesViewpoint) {
        let screen = CameraScreen(camera: camera, width: Int(Self.size.x), height: Int(Self.size.y))
        #expect((screen.viewpoint.position, screen.viewpoint.orientation) == (camera.position, camera.orientation))
        let density = screen.viewpoint.lens.focalLength * screen.size
        #expect(abs(density.x - density.y) < 1e-6)
        #expect(abs(density.x - (camera.lens.focalLength * Self.size).max()) < 1e-6)
        // 映像の端は、画面の端に合います。1画素より小さい端数だけが余ります。
        let low = screen.places.reduce([1, 1], simd_min)
        let high = screen.places.reduce([0, 0], simd_max)
        #expect(simd_length(low) < 1e-6)
        let spare = (SIMD2(1, 1) - high) * SIMD2<Float>(screen.size)
        #expect(spare.min() > -1e-3 && spare.max() < 1)
    }
}
