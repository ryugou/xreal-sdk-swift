import Metal

/// 描き終えた画像を、画面に並べます。
final class SpaceCompositor: @unchecked Sendable {
    /// 1つだけ用意して、使い回します。用意できなければ、その理由です。
    static let shared = Result { try SpaceCompositor() }

    var device: any MTLDevice { context.device }
    let context: MetalContext
    private let pipeline: any MTLRenderPipelineState

    init() throws {
        context = try MetalContext(source: Self.shaders)
        pipeline = try context.pipeline(vertex: "corner", fragment: "color", format: SpacePicturePool.pixelFormat)
    }

    /// 画像を、画面の左から順に同じ幅で並べます。
    ///
    /// - Parameter present: 描く命令を送る前に、画面に出す命令を加えます。
    func compose(
        _ picture: SpacePicture, onto screen: any MTLTexture, present: (any MTLCommandBuffer) -> Void
    ) throws(MetalUnavailable) {
        let (commands, encoder) = try context.startDrawing(onto: screen)
        encoder.setRenderPipelineState(pipeline)
        let width = Double(screen.width) / Double(picture.textures.count)
        for (index, texture) in picture.textures.enumerated() {
            encoder.setViewport(MTLViewport(
                originX: Double(index) * width, originY: 0, width: width, height: Double(screen.height), znear: 0, zfar: 1))
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        present(commands)
        // GPUが読み終わるまで、次の画像に使い回されないようにします。
        commands.addCompletedHandler { _ in withExtendedLifetime(picture) {} }
        commands.commit()
    }

    /// パッケージの作り方によって、Metalのファイルを変換できないことがあるため、実行するときに変換します。
    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct Corner {
        float4 position [[position]];
        float2 place;
    };

    vertex Corner corner(uint index [[vertex_id]]) {
        float2 place = float2(index & 1, index >> 1);
        return { float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1), place };
    }

    fragment float4 color(Corner in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler linear(filter::linear);
        return float4(picture.sample(linear, in.place).rgb, 1);
    }
    """
}
