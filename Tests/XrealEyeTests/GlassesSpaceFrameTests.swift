import Metal
import RealityKit
import SceneKit
import simd
import Testing
@testable import XrealEye

/// SceneKitとRealityKitで左右の目の画像を続けて描き、物体がそれぞれの目の計算どおりの位置に写ることを確かめます。
@MainActor
struct GlassesSpaceFrameTests {
    /// 1つの場面を続けて描いたときの取り違えに気づけるよう、左右の目の視点を大きく変えます。画素は縦横が同じ大きさです。
    private static let calibration = GlassesCalibration(
        leftEye: GlassesViewpoint(
            position: [-0.1, 0.02, 0], orientation: simd_quatf(angle: -0.1, axis: [0, 1, 0]),
            lens: LensModel(focalLength: [0.9, 1.6], center: [0.53, 0.46])),
        rightEye: GlassesViewpoint(
            position: [0.1, -0.02, 0], orientation: simd_quatf(angle: 0.1, axis: [0, 1, 0]),
            lens: LensModel(focalLength: [0.99, 1.76], center: [0.48, 0.52])),
        camera: nil)
    /// 続けて描いたときに、頭の向きも替わることを確かめます。
    private static let poses = [0.1, -0.08].map { HeadPose(orientation: simd_quatf(angle: $0, axis: [0, 1, 0])) }
    static let balls: [(place: SIMD3<Float>, radius: Float, color: PixelColor)] = [
        ([-0.15, 0.1, -1], 0.03, .red), ([0.3, -0.2, -2], 0.05, .blue),
    ]

    /// - Parameter isTransparent: 背景を透明にして描くときは `true` です。奥に置いた板が、物体のないところに見えることも確かめます。
    private static func check(
        isTransparent: Bool, _ draw: @escaping @MainActor (GlassesSpaceFrame) async throws -> Void
    ) async throws {
        let script = PoseScript(poses[0])
        let green = PixelColor(red: 20, green: 180, blue: 20)
        let back = try GlassesPanel(
            position: [0, 0, -1], width: 4, picture: try TestPicture.painted(width: 16, height: 9) { _, _ in green })
        (back.isFixedToHead, back.isBehindObjects) = (true, true)
        let bench = try SpaceBench(
            width: 1280, height: 360, displayMode: .stereo, calibration: calibration, pose: script,
            panels: isTransparent ? [back] : []
        ) { frame in
            do { try await draw(frame) } catch { Issue.record(error) }
        }
        for pose in poses {
            script.follow(pose)
            await bench.refresh()
            for x in [4, 636, 644, 1276] {
                #expect(bench.screen.color(x: x, y: 4) == (isTransparent ? green : .black))
            }
            for (eye, viewpoint) in [calibration.leftEye, calibration.rightEye].enumerated() {
                for ball in balls {
                    let expected = try #require(viewpoint.point(of: ball.place, for: pose))
                    let half = CGRect(x: Double(eye) / 2, y: 0, width: 0.5, height: 1)
                    let center = try #require(await bench.screen.center(of: ball.color, in: half))
                    let shift = hypot((center.x * 2 - Double(eye) - expected.x) * 640, (center.y - expected.y) * 360)
                    #expect(shift < 1, "目\(eye) 場所\(ball.place) 計算\(expected) 描いた位置\(center)")
                }
            }
        }
    }

    @Test(arguments: [false, true])
    func SceneKitで描くと左右の画面のそれぞれの位置に写る(isTransparent: Bool) async throws {
        try await Self.check(isTransparent: isTransparent, try SceneDrawer(isTransparent: isTransparent).draw)
    }

    @available(iOS 18, macOS 15, *)
    @Test(arguments: [false, true])
    func RealityKitで描くと左右の画面のそれぞれの位置に写る(isTransparent: Bool) async throws {
        try await Self.check(isTransparent: isTransparent, try RealityDrawer(isTransparent: isTransparent).draw)
    }
}

/// 両目の画像を、1つの命令の入れ物で続けて描きます。
@MainActor
private final class SceneDrawer {
    private let eye = SCNNode()
    private let renderer: SCNRenderer
    private let queue: any MTLCommandQueue
    private let clearColor: MTLClearColor

    init(isTransparent: Bool) throws {
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: isTransparent ? 0 : 1)
        let device = try SpaceCompositor.shared.get().device
        queue = try #require(device.makeCommandQueue())
        renderer = SCNRenderer(device: device, options: nil)
        let scene = SCNScene()
        for ball in GlassesSpaceFrameTests.balls {
            let node = SCNNode(ball: ball.radius, color: ball.color)
            node.simdPosition = ball.place
            scene.rootNode.addChildNode(node)
        }
        eye.camera = SCNCamera()
        scene.rootNode.addChildNode(eye)
        scene.background.contents = CGColor(gray: 0, alpha: isTransparent ? 0 : 1)
        renderer.scene = scene
        renderer.pointOfView = eye
    }

    func draw(_ frame: GlassesSpaceFrame) async throws {
        let commands = try #require(queue.makeCommandBuffer())
        for target in frame.targets {
            eye.simdTransform = target.viewpoint.transform(for: frame.pose)
            eye.camera?.projectionTransform = SCNMatrix4(try #require(target.viewpoint.projection(near: 0.1, far: 100)))
            // 呼ばないと、変える前の視点で描かれます。
            SCNTransaction.flush()
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = clearColor
            pass.colorAttachments[0].storeAction = .store
            renderer.render(
                atTime: frame.displayTime,
                viewport: CGRect(x: 0, y: 0, width: target.texture.width, height: target.texture.height),
                commandBuffer: commands, passDescriptor: pass)
        }
        await withCheckedContinuation { continuation in
            commands.addCompletedHandler { _ in continuation.resume() }
            commands.commit()
        }
    }
}

/// 片目ずつ描き、両方が終わるのを待ちます。
@available(iOS 18, macOS 15, *)
@MainActor
private final class RealityDrawer {
    private let eye = Entity()
    private let renderer: RealityRenderer

    init(isTransparent: Bool) throws {
        renderer = try RealityRenderer()
        for ball in GlassesSpaceFrameTests.balls {
            let entity = try ModelEntity(ball: ball.radius, color: ball.color)
            entity.position = ball.place
            renderer.entities.append(entity)
        }
        renderer.entities.append(eye)
        renderer.activeCamera = eye
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: isTransparent ? 0 : 1))
    }

    func draw(_ frame: GlassesSpaceFrame) async throws {
        for target in frame.targets {
            eye.transform.matrix = target.viewpoint.transform(for: frame.pose)
            eye.components.set(ProjectiveTransformCameraComponent(
                projectionMatrix: try #require(target.viewpoint.projection(near: 100, far: 0.1))))
            try await renderer.render(onto: target.texture)
        }
    }
}
