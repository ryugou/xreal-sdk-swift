import Metal
import RealityKit
import SceneKit
import Testing
@testable import XrealEye

// SceneKitとRealityKitで描いて確かめるときに使います。球は、光の当たり方で色が変わりません。

extension SCNNode {
    convenience init(ball radius: Float, color: PixelColor) {
        let sphere = SCNSphere(radius: CGFloat(radius))
        sphere.firstMaterial?.lightingModel = .constant
        sphere.firstMaterial?.diffuse.contents = color.cgColor
        self.init(geometry: sphere)
    }
}

@available(iOS 18, macOS 15, *)
extension ModelEntity {
    convenience init(ball radius: Float, color: PixelColor) throws {
        // 失敗することがあるのは、macOSだけです。
        let color: UnlitMaterial.Color? = UnlitMaterial.Color(cgColor: color.cgColor)
        let material = UnlitMaterial(color: try #require(color), applyPostProcessToneMap: false)
        self.init(mesh: .generateSphere(radius: radius), materials: [material])
    }
}

@available(iOS 18, macOS 15, *)
extension RealityRenderer {
    /// 描き終わるまで待ちます。
    @MainActor
    func render(onto texture: any MTLTexture) async throws {
        let output = try CameraOutput(.singleProjection(colorTexture: texture))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            do {
                try updateAndRender(deltaTime: 0, cameraOutput: output, onComplete: { _ in continuation.resume() })
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

extension PixelColor {
    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}
