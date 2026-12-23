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

    private static func check(_ draw: @escaping @MainActor (GlassesSpaceFrame) async throws -> Void) async throws {
        let requests = SharedPose(poses[0])
        let bench = try SpaceBench(
            width: 1280, height: 360, displayMode: .stereo, calibration: calibration, pose: { _ in requests.pose }
        ) { frame in
            do { try await draw(frame) } catch { Issue.record(error) }
        }
        for pose in poses {
            requests.pose = pose
            #expect(await bench.refresh())
            for (eye, viewpoint) in [calibration.leftEye, calibration.rightEye].enumerated() {
                for ball in balls {
                    let expected = try #require(viewpoint.point(of: ball.place, for: pose))
                    let half = CGRect(x: Double(eye) / 2, y: 0, width: 0.5, height: 1)
                    let center = try #require(bench.screen.center(of: ball.color, in: half))
                    let shift = hypot((center.x * 2 - Double(eye) - expected.x) * 640, (center.y - expected.y) * 360)
                    #expect(shift < 1, "目\(eye) 場所\(ball.place) 計算\(expected) 描いた位置\(center)")
                }
            }
        }
    }

    @Test func SceneKitで描くと左右の画面のそれぞれの位置に写る() async throws {
        try await Self.check(try SceneDrawer().draw)
    }

    @available(iOS 18, macOS 15, *)
    @Test func RealityKitで描くと左右の画面のそれぞれの位置に写る() async throws {
        try await Self.check(try RealityDrawer().draw)
    }
}

/// 両目の画像を、1つの命令の入れ物で続けて描きます。
@MainActor
private final class SceneDrawer {
    private let eye = SCNNode()
    private let renderer: SCNRenderer
    private let queue: any MTLCommandQueue

    init() throws {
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
        scene.background.contents = CGColor(gray: 0, alpha: 1)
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

    init() throws {
        renderer = try RealityRenderer()
        for ball in GlassesSpaceFrameTests.balls {
            let entity = try ModelEntity(ball: ball.radius, color: ball.color)
            entity.position = ball.place
            renderer.entities.append(entity)
        }
        renderer.entities.append(eye)
        renderer.activeCamera = eye
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 1))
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

/// 途中で替えられる、頭の姿勢です。
private final class SharedPose: @unchecked Sendable {
    private let lock = NSLock()
    private var current: HeadPose
    var pose: HeadPose {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    init(_ pose: HeadPose) { current = pose }
}
