import AVFoundation
import Metal
import simd

/// 模擬のEyeのカメラです。まわりの方角の目盛りと、置いた画像を描きます。1つの直列キューからだけ使います。
final class SimulatedCamera {
    /// 受け取る映像の大きさです。
    static let width = 1280
    static let height = 720
    /// GPUに渡す画像の、長い辺の上限（画素）です。
    private static let longestSide = 2048
    private static let format = MTLPixelFormat.bgra8Unorm

    private let viewpoint: GlassesViewpoint
    let context: MetalContext
    private let surroundings: any MTLRenderPipelineState
    private let placed: any MTLRenderPipelineState
    /// 升目の角に写る、カメラから見た方向です。
    private let directions: any MTLBuffer
    private let frames = PictureBuffers()
    private let copies = PictureBuffers()
    /// GPUに渡した画像です。使っている間は、作り直しません。
    private var textures: [CGImage: any MTLTexture] = [:]
    private var fitted: (image: CGImage, frame: CVPixelBuffer)?

    /// - Parameter viewpoint: カメラの位置と視野です。
    init(_ viewpoint: GlassesViewpoint) throws {
        let (columns, rows) = (SimulatedCameraShaders.columns, SimulatedCameraShaders.rows)
        let corners = (0...rows).flatMap { row in
            (0...columns).map { column in
                SIMD2<Float>(viewpoint.lens.direction(at: SIMD2(Double(column), Double(row)) / SIMD2(Double(columns), Double(rows))))
            }
        }
        let context = try MetalContext(source: SimulatedCameraShaders.source)
        guard let directions = context.device.makeBuffer(
            bytes: corners, length: MemoryLayout<SIMD2<Float>>.stride * corners.count) else { throw MetalUnavailable() }
        self.viewpoint = viewpoint
        self.directions = directions
        self.context = context
        surroundings = try context.overlay(vertex: "corner", fragment: "surroundings", format: Self.format)
        placed = try context.overlay(vertex: "corner", fragment: "placed", format: Self.format)
    }

    /// 頭がこの向きのときに、カメラに写る絵です。描き終わるまで待ちます。
    func frame(of pictures: [SimulatedPicture], for head: HeadPose) throws -> CVPixelBuffer {
        let used = Set(pictures.map(\.image))
        textures = textures.filter { used.contains($0.key) }
        for image in used where textures[image] == nil { textures[image] = try texture(of: image) }

        let sight = CameraSight(of: viewpoint, for: head)
        let camera = SIMD3<Float>(sight.place(at: .zero))
        var rotation = simd_float3x3(simd_quatf(sight.rotation))
        let frame = try blankFrame()
        let target = try context.device.makeTexture(sharing: frame, format: Self.format, usage: .renderTarget)
        let (commands, encoder) = try context.startDrawing(onto: target)
        encoder.setVertexBuffer(directions, offset: 0, index: 0)
        encoder.setVertexBytes(&rotation, length: MemoryLayout.size(ofValue: rotation), index: 1)
        encoder.setRenderPipelineState(surroundings)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: SimulatedCameraShaders.vertexCount)
        encoder.setRenderPipelineState(placed)
        // 遠いものから重ねます。
        for picture in pictures.sorted(by: { simd_distance($0.position, camera) > simd_distance($1.position, camera) }) {
            var shape = Shape(picture, from: camera)
            // 裏からは見えません。
            guard simd_dot(shape.center, shape.front) < 0 else { continue }
            encoder.setFragmentBytes(&shape, length: MemoryLayout.size(ofValue: shape), index: 0)
            encoder.setFragmentTexture(textures[picture.image], index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: SimulatedCameraShaders.vertexCount)
        }
        encoder.endEncoding()
        try commands.finish()
        return frame
    }

    /// 画像の全体を収め、余白を黒にした絵です。同じ画像の間は、作り直しません。
    func frame(fitting image: CGImage) throws -> CVPixelBuffer {
        if let fitted, fitted.image === image { return fitted.frame }
        let frame = try blankFrame()
        let bounds = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        let area = AVMakeRect(aspectRatio: CGSize(width: image.width, height: image.height), insideRect: bounds)
        try frame.draw { canvas in
            canvas.setFillColor(gray: 0, alpha: 1)
            canvas.fill(bounds)
            // 縮めるときに、画素の色を平均します。
            canvas.interpolationQuality = .medium
            canvas.draw(image, in: area)
        }
        fitted = (image, frame)
        return frame
    }

    /// 映像の大きさの入れ物です。色の値の意味（sRGB）を付けます。
    private func blankFrame() throws -> CVPixelBuffer {
        let frame = try frames.buffer(width: Self.width, height: Self.height)
        let meaning = [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_sRGB,
        ]
        CVBufferSetAttachments(frame, meaning as CFDictionary, .shouldPropagate)
        return frame
    }

    /// 縮小した画像も持つテクスチャです。遠くに置いた画像が、ちらつかないようにします。
    private func texture(of image: CGImage) throws -> any MTLTexture {
        let scale = min(1, Double(Self.longestSide) / Double(max(image.width, image.height)))
        let (width, height) = (max(Int(Double(image.width) * scale), 1), max(Int(Double(image.height) * scale), 1))
        let copy = try copies.buffer(width: width, height: height)
        try copy.draw { canvas in
            canvas.interpolationQuality = .medium
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let source = try context.device.makeTexture(sharing: copy, format: Self.format, usage: .shaderRead)
        let texture = try context.device.makeTexture(
            Self.format, width: width, height: height, usage: .shaderRead, isMipmapped: true)
        guard let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder() else {
            throw MetalUnavailable()
        }
        encoder.copy(
            from: source, sourceSlice: 0, sourceLevel: 0, to: texture, destinationSlice: 0, destinationLevel: 0,
            sliceCount: 1, levelCount: 1)
        if texture.mipmapLevelCount > 1 { encoder.generateMipmaps(for: texture) }
        encoder.endEncoding()
        try commands.finish()
        return texture
    }

    /// GPUに渡す、置いた画像の形です。``SimulatedCameraShaders`` の `Shape` と同じ並びです。
    private struct Shape {
        /// カメラから見た、中心の場所です。
        let center: SIMD3<Float>
        /// 画像の右と上の方向を、幅と高さで割ったものです。
        let side: SIMD3<Float>
        let up: SIMD3<Float>
        /// 画像の表の方向です。
        let front: SIMD3<Float>

        init(_ picture: SimulatedPicture, from camera: SIMD3<Float>) {
            let facing = simd_float3x3(picture.orientation ?? .facingViewer(from: picture.position))
            center = picture.position - camera
            side = facing.columns.0 / picture.width
            up = facing.columns.1 / (picture.width * Float(picture.image.height) / Float(picture.image.width))
            front = facing.columns.2
        }
    }
}
