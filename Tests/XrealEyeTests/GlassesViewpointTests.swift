import CoreGraphics
import Foundation
import Metal
import RealityKit
import SceneKit
import simd
import Testing
@testable import XrealEye

/// 画像の中の位置と現実の場所の対応を、計算と、SceneKitとRealityKitで実際に描いた画像の両方で確かめます。
struct GlassesViewpointTests {
    /// 左に30度、上に10度向き、少し傾けた姿勢です。
    private static let turned = HeadPose(orientation: simd_quatf(angle: 0.52, axis: [0, 1, 0]) * simd_quatf(angle: 0.17, axis: [1, 0, 0])
        * simd_quatf(angle: 0.1, axis: [0, 0, 1]))

    private static func viewpoints() throws -> [GlassesViewpoint] {
        let typical = GlassesCalibration.typical
        let measured = try GlassesCalibration(factoryRecord: TestCalibration.record)
        return [typical.leftEye, typical.rightEye, typical.centerEye, try #require(typical.camera)]
            + [measured.leftEye, measured.rightEye, measured.centerEye, try #require(measured.camera)]
    }

    @Test func 画像の中の位置から求めた場所は同じ位置に写り距離も合う() throws {
        for viewpoint in try Self.viewpoints() {
            for pose in [HeadPose.front, Self.turned] {
                let eye = viewpoint.transform(for: pose).columns.3
                for (x, y) in [(0.02, 0.03), (0.3, 0.8), (0.5, 0.5), (0.75, 0.1), (0.98, 0.97)] {
                    let point = CGPoint(x: x, y: y)
                    let place = try #require(viewpoint.place(at: point, distance: 3, for: pose))
                    #expect(try #require(viewpoint.point(of: place, for: pose)).isClose(to: point, within: 1e-4))
                    #expect(abs(simd_distance(place, SIMD3(eye.x, eye.y, eye.z)) - 3) < 1e-4)
                }
            }
        }
    }

    @Test func 右上にあるものは右上に写り頭を左に向けると右へ動く() throws {
        let camera = try #require(GlassesCalibration.typical.camera)
        let place = SIMD3<Float>(0.4, 0.3, -2)
        let point = try #require(camera.point(of: place))
        #expect(point.x > 0.55 && point.y > 0.55)
        let left = HeadPose(orientation: simd_quatf(angle: 0.2, axis: [0, 1, 0]))
        #expect(try #require(camera.point(of: place, for: left)).x > point.x + 0.08)
        let up = HeadPose(orientation: simd_quatf(angle: 0.2, axis: [1, 0, 0]))
        #expect(try #require(camera.point(of: place, for: up)).y < point.y - 0.1)
    }

    @Test func 近いものほど左右の目で写る位置が違う() throws {
        let typical = GlassesCalibration.typical
        func shift(_ distance: Float) throws -> Double {
            try #require(typical.leftEye.point(of: [0, 0, -distance])).x - #require(typical.rightEye.point(of: [0, 0, -distance])).x
        }
        // 左目には右寄りに、右目には左寄りに写ります。画面は約4 m先で重なるため、それより遠いと逆になります。
        #expect(try shift(1) > 0.05)
        #expect(abs(try shift(4.156)) < 1e-4)
        #expect(try shift(100) < -0.01)
    }

    @Test func 後ろと画像の外にある場所は写らない() throws {
        for viewpoint in try Self.viewpoints() {
            let forward = viewpoint.orientation
            // ゆがみの式だけでは、横へ62度の方向も画像の中に入ります。
            for direction in [[0, 0, 1], [0, 0, 0], [1.9, 0, -1], [0, 1.9, -1], [-5, 2, -1], [.nan, 0, -1]] as [SIMD3<Float>] {
                #expect(viewpoint.point(of: viewpoint.position + forward.act(direction)) == nil)
            }
        }
    }

    @Test func 画像の外の位置と0より大きい数でない距離には場所を返さない() throws {
        for viewpoint in try Self.viewpoints() {
            for (x, y) in [(1.01, 0.4), (-0.01, 0.4), (0.4, 1.01), (0.4, -0.01), (.nan, 0.4), (0.4, .nan)] {
                #expect(viewpoint.place(at: CGPoint(x: x, y: y), distance: 1) == nil)
            }
            for distance in UnusableValues.lengths {
                #expect(viewpoint.place(at: CGPoint(x: 0.5, y: 0.5), distance: distance) == nil)
            }
            #expect(viewpoint.place(at: CGPoint(x: 1, y: 0), distance: 1) != nil)
        }
    }

    @Test func 投影行列は近い面から遠い面までを0から1の奥行きにする() throws {
        let projection = try #require(GlassesCalibration.typical.leftEye.projection(near: 0.5, far: 20))
        func depth(_ projection: simd_float4x4, _ distance: Float) -> Float {
            let clip = projection * SIMD4<Float>(0, 0, -distance, 1)
            return clip.z / clip.w
        }
        #expect(abs(depth(projection, 0.5)) < 1e-6)
        #expect(abs(depth(projection, 20) - 1) < 1e-6)
        #expect(depth(projection, 2) < depth(projection, 3))
        // 近い距離と遠い距離を入れ替えると、奥行きの向きだけが逆になります。
        let reversed = try #require(GlassesCalibration.typical.leftEye.projection(near: 20, far: 0.5))
        #expect(abs(depth(reversed, 0.5) - 1) < 1e-6)
        #expect(abs(depth(reversed, 20)) < 1e-6)
        #expect((0..<2).allSatisfy { projection[$0] == reversed[$0] })
    }

    @Test func 投影行列は0より大きく互いに違う距離でだけ返す() {
        let eye = GlassesCalibration.typical.leftEye
        for distance in UnusableValues.lengths {
            #expect(eye.projection(near: distance, far: 20) == nil)
            #expect(eye.projection(near: 0.5, far: distance) == nil)
        }
        #expect(eye.projection(near: 2, far: 2) == nil)
    }

    // MARK: - SceneKitとRealityKitで描く

    /// 中心の外れた、傾いた視点です。左右、上下、傾きの取り違えに気づけます。ゆがみはありません。
    private static func viewpoint(focalLength: SIMD2<Double>) -> GlassesViewpoint {
        GlassesViewpoint(
            position: [0.05, -0.03, 0.02],
            orientation: simd_quatf(angle: 0.12, axis: [0, 1, 0]) * simd_quatf(angle: -0.08, axis: [1, 0, 0]),
            lens: LensModel(focalLength: focalLength, center: [0.56, 0.41]))
    }

    private static let pose = HeadPose(
        orientation: simd_quatf(angle: -0.3, axis: [0, 1, 0]) * simd_quatf(angle: 0.15, axis: [0, 0, 1]))

    /// 画像の中の位置に写る球です。
    private struct Ball {
        let point: CGPoint
        let distance: Float
        let radius: Float
        let color: PixelColor
    }

    private static let red = PixelColor(red: 255, green: 0, blue: 0)
    private static let green = PixelColor(red: 0, green: 255, blue: 0)
    private static let blue = PixelColor(red: 0, green: 0, blue: 255)

    /// 1つずつ離れた球と、重なる球です。重なる球は、遠いほうを先に並べた組と、後に並べた組を入れます。
    private static let balls = [
        Ball(point: CGPoint(x: 0.2, y: 0.25), distance: 2, radius: 0.05, color: red),
        Ball(point: CGPoint(x: 0.8, y: 0.75), distance: 9, radius: 0.2, color: red),
        Ball(point: CGPoint(x: 0.2, y: 0.75), distance: 5, radius: 0.4, color: green),
        Ball(point: CGPoint(x: 0.2, y: 0.75), distance: 1, radius: 0.02, color: blue),
        Ball(point: CGPoint(x: 0.8, y: 0.25), distance: 1, radius: 0.02, color: blue),
        Ball(point: CGPoint(x: 0.8, y: 0.25), distance: 5, radius: 0.4, color: green),
        // 描く範囲より近い球と、遠い球です。どちらも描かれません。
        Ball(point: CGPoint(x: 0.5, y: 0.5), distance: 0.3, radius: 0.02, color: red),
        Ball(point: CGPoint(x: 0.5, y: 0.8), distance: 12, radius: 0.3, color: red),
    ]
    private static let near: Float = 0.5
    private static let far: Float = 10

    private static func check(_ picture: Picture) throws {
        for (ball, isDrawn) in zip(balls, [true, true, false, true, true, false, false, false]) {
            let x = Int(ball.point.x * Double(Picture.width)), y = Int((1 - ball.point.y) * Double(Picture.height))
            let expected = isDrawn ? ball.color : ball.distance == 5 ? blue : .black
            // RealityKitは、広い色域に直して描くため、元の色と少し違います。
            #expect(picture.color(x: x, y: y).isClose(to: expected, tolerance: 64), "\(ball)")
        }
        // 赤い球の中心は、計算した位置から1画素も離れません。
        for ball in balls.prefix(2) {
            let area = CGRect(x: ball.point.x - 0.1, y: ball.point.y - 0.1, width: 0.2, height: 0.2)
            let center = try #require(picture.center(of: red, in: area))
            #expect(hypot((center.x - ball.point.x) * Double(Picture.width), (center.y - ball.point.y) * Double(Picture.height)) < 1)
        }
    }

    @Test func SceneKitで描くと計算した位置に正しい前後で写る() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = SCNRenderer(device: device, options: nil)
        let viewpoint = Self.viewpoint(focalLength: [0.6, 1.1])
        let scene = SCNScene()
        scene.background.contents = CGColor(gray: 0, alpha: 1)
        for ball in Self.balls {
            let node = SCNNode(ball: ball.radius, color: ball.color)
            node.simdPosition = try #require(viewpoint.place(at: ball.point, distance: ball.distance, for: Self.pose))
            scene.rootNode.addChildNode(node)
        }
        let eye = SCNNode()
        let camera = SCNCamera()
        camera.projectionTransform = SCNMatrix4(try #require(viewpoint.projection(near: Self.near, far: Self.far)))
        eye.camera = camera
        eye.simdTransform = viewpoint.transform(for: Self.pose)
        scene.rootNode.addChildNode(eye)
        renderer.scene = scene
        renderer.pointOfView = eye
        let picture = try Picture(device)
        let commands = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = picture.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        renderer.render(
            atTime: 0, viewport: CGRect(x: 0, y: 0, width: Picture.width, height: Picture.height), commandBuffer: commands,
            passDescriptor: pass)
        commands.commit()
        commands.waitUntilCompleted()
        try Self.check(picture)
    }

    @available(iOS 18, macOS 15, *)
    @MainActor @Test func RealityKitで近い距離と遠い距離を入れ替えて描くと計算した位置に正しい前後で写る() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try RealityRenderer()
        // 縦横の画素の大きさが違うと、RealityKitは横を伸び縮みさせます。同じ大きさにして確かめます。
        let viewpoint = Self.viewpoint(focalLength: [0.6, 0.6 * 16 / 9])
        for ball in Self.balls {
            let entity = try ModelEntity(ball: ball.radius, color: ball.color)
            entity.position = try #require(viewpoint.place(at: ball.point, distance: ball.distance, for: Self.pose))
            renderer.entities.append(entity)
        }
        let eye = Entity()
        eye.components.set(ProjectiveTransformCameraComponent(
            projectionMatrix: try #require(viewpoint.projection(near: Self.far, far: Self.near))))
        eye.transform.matrix = viewpoint.transform(for: Self.pose)
        renderer.entities.append(eye)
        renderer.activeCamera = eye
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 1))
        let picture = try Picture(device)
        for _ in 0..<3 { try await renderer.render(onto: picture.texture) }
        try Self.check(picture)
    }
}

/// 描いた結果です。
private struct Picture {
    static let width = 640
    static let height = 360
    let texture: any MTLTexture

    init(_ device: any MTLDevice) throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb, width: Self.width, height: Self.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        texture = try #require(device.makeTexture(descriptor: descriptor))
    }

    func color(x: Int, y: Int) -> PixelColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4 * Self.width, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return PixelColor(red: pixel[2], green: pixel[1], blue: pixel[0])
    }

    /// 範囲の中の、この色の画素の中心です。左下を(0, 0)、右上を(1, 1)とします。
    func center(of color: PixelColor, in area: CGRect) -> CGPoint? {
        var (sum, count) = (SIMD2<Double>.zero, 0.0)
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let point = CGPoint(x: (Double(x) + 0.5) / Double(Self.width), y: 1 - (Double(y) + 0.5) / Double(Self.height))
                guard area.contains(point), self.color(x: x, y: y).isClose(to: color, tolerance: 64) else { continue }
                sum += [point.x, point.y]
                count += 1
            }
        }
        return count > 0 ? CGPoint(x: sum.x / count, y: sum.y / count) : nil
    }
}
