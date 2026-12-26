import Metal
import simd

/// 描き終えた画像と板を、いまの頭の向きに合わせて画面に並べます。
final class SpaceCompositor: @unchecked Sendable {
    /// 画面の画素の形式です。画面に出す値のまま重ねるため、光の強さには直さない形式を使います。
    static let screenFormat = MTLPixelFormat.bgra8Unorm
    /// 1つだけ用意して、使い回します。用意できなければ、その理由です。
    static let shared = Result { try SpaceCompositor() }
    /// 板を描く奥行きの範囲です。単位はmです。
    private static let depths: (near: Float, far: Float) = (0.01, 1000)

    var device: any MTLDevice { context.device }
    let context: MetalContext
    private let picturePipeline: any MTLRenderPipelineState
    private let panelPipeline: any MTLRenderPipelineState
    private let lensPipeline: any MTLRenderPipelineState

    init() throws {
        context = try MetalContext(source: SpaceShaders.source)
        picturePipeline = try context.overlay(vertex: "pictureCorner", fragment: "pictureColor", format: Self.screenFormat)
        panelPipeline = try context.overlay(vertex: "panelCorner", fragment: "panelColor", format: Self.screenFormat)
        lensPipeline = try context.overlay(vertex: "lensCorner", fragment: "lensColor", format: Self.screenFormat)
    }

    /// 画像と板を重ね、画面の左から順に、目ごとに同じ幅で並べます。
    ///
    /// - Parameters:
    ///   - picture: 描き終えた画像です。描いたときから頭が動いた分だけ、ずらします。
    ///   - panels: 奥から順に重ねる板です。
    ///   - screens: 画面に並べる順の、画面の視点です。
    ///   - pose: 画面に出るときの、頭の姿勢です。
    ///   - isOpaque: 何も重ねないところを、黒にするかどうかです。`false` では透明にします。
    /// - Returns: 描く命令の入れ物です。まだGPUに送っていないので、続きの命令を加えてから送ります。
    func compose(
        _ picture: SpacePicture?, _ panels: [PanelPicture], on screens: [GlassesViewpoint], for pose: HeadPose,
        onto target: any MTLTexture, isOpaque: Bool = true
    ) throws(MetalUnavailable) -> any MTLCommandBuffer {
        let (commands, encoder) = try context.startDrawing(onto: target, isOpaque: isOpaque)
        let width = Double(target.width) / Double(screens.count)
        let behind = panels.filter(\.placement.isBehindObjects)
        let inFront = panels.filter { !$0.placement.isBehindObjects }
        for (eye, screen) in screens.enumerated() {
            encoder.setViewport(MTLViewport(
                originX: Double(eye) * width, originY: 0, width: width, height: Double(target.height), znear: 0, zfar: 1))
            for panel in behind { draw(panel, eye, on: screen, for: pose, with: encoder) }
            if let picture { draw(picture, isOpaque: isOpaque && behind.isEmpty, eye, on: screen, for: pose, with: encoder) }
            for panel in inFront { draw(panel, eye, on: screen, for: pose, with: encoder) }
        }
        encoder.endEncoding()
        // GPUが読み終わるまで、次の画像に使い回されないようにします。
        commands.addCompletedHandler { _ in withExtendedLifetime((picture, panels)) {} }
        return commands
    }

    /// - Parameter isOpaque: 奥に何も見えなければ `true` です。画像のアルファを使わないので、アルファを書かない描き方でも、描いたとおりに出ます。
    private func draw(
        _ picture: SpacePicture, isOpaque: Bool, _ eye: Int, on screen: GlassesViewpoint, for pose: HeadPose,
        with encoder: any MTLRenderCommandEncoder
    ) {
        // 見せ方を変えた直後は、枚数が違います。次の画像を描き終えるまで、あるほうの画像で間に合わせます。
        let index = min(eye, picture.textures.count - 1)
        var places = screen.places(for: pose, in: picture.layout.viewpoints[index], drawnFor: picture.pose)
        encoder.setRenderPipelineState(picturePipeline)
        encoder.setVertexBytes(&places, length: MemoryLayout.size(ofValue: places), index: 0)
        var isOpaque = isOpaque
        encoder.setFragmentBytes(&isOpaque, length: MemoryLayout.size(ofValue: isOpaque), index: 0)
        encoder.setFragmentTexture(picture.textures[index], index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func draw(
        _ panel: PanelPicture, _ eye: Int, on screen: GlassesViewpoint, for pose: HeadPose,
        with encoder: any MTLRenderCommandEncoder
    ) {
        let view = screen.transform(for: panel.placement.isFixedToHead ? .front : pose).inverse
        let area = panel.placement.area(for: eye)
        let projection = screen.projection(from: Self.depths.near, to: Self.depths.far)
        var shape = PanelShape(transform: projection * view * panel.transform, origin: area.origin, size: area.size)
        encoder.setRenderPipelineState(panelPipeline)
        encoder.setVertexBytes(&shape, length: MemoryLayout.size(ofValue: shape), index: 0)
        encoder.setFragmentBytes(&shape, length: MemoryLayout.size(ofValue: shape), index: 0)
        encoder.setFragmentTexture(panel.content.texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// ゆがみのない画面の画像を、カメラのレンズに合わせて曲げる命令を加えます。
    ///
    /// - Parameters:
    ///   - image: ``CameraScreen`` に描いた画像です。
    ///   - places: ``CameraScreen/places`` です。
    ///   - target: 描く先です。カメラの映像と同じ範囲になります。
    func bend(
        _ image: any MTLTexture, _ places: any MTLBuffer, onto target: any MTLTexture, with commands: any MTLCommandBuffer
    ) throws(MetalUnavailable) {
        let encoder = try commands.startDrawing(onto: target, isOpaque: false)
        encoder.setRenderPipelineState(lensPipeline)
        encoder.setVertexBuffer(places, offset: 0, index: 0)
        encoder.setFragmentTexture(image, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: LensMesh.vertexCount)
        encoder.endEncoding()
    }

    /// GPUに渡す、板の形です。``SpaceShaders`` の `PanelShape` と同じ並びです。
    private struct PanelShape {
        /// 板の中の位置を、画面の中の位置に直す行列です。
        var transform: simd_float4x4
        /// 画像の中の、映す範囲です。
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
    }
}

extension GlassesViewpoint {
    /// 画面の中の位置を、`drawing` の視点で描いた画像の中の位置に直す行列です。描いた後に、頭が `drawn` から `pose` へ回った分を合わせます。
    ///
    /// 位置は、左上を(0, 0)、右下を(1, 1)とします。3つ目の値を1にして掛け、答えを3つ目の値で割ります。3つ目の値が0以下になるのは、描いたときに後ろだった方向です。
    fileprivate func places(for pose: HeadPose, in drawing: GlassesViewpoint, drawnFor drawn: HeadPose) -> simd_float3x3 {
        let turn = drawing.facing(drawn).inverse * facing(pose)
        // 目の座標は上がYで手前がZ、画像の中の位置は下がYで奥がZです。
        let flip = simd_float3x3(diagonal: [1, -1, -1])
        return drawing.lens.matrix * flip * simd_float3x3(turn) * flip * lens.matrix.inverse
    }
}

extension LensModel {
    /// 方向を、画像の中の位置に直す行列です。方向の3つ目の値は1です。ゆがみは入りません。
    fileprivate var matrix: simd_float3x3 {
        let (focalLength, center) = (SIMD2<Float>(focalLength), SIMD2<Float>(center))
        return simd_float3x3(columns: ([focalLength.x, 0, 0], [0, focalLength.y, 0], [center.x, center.y, 1]))
    }
}
