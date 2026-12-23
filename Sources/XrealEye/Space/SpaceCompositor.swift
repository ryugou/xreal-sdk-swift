import Metal
import simd

/// 描き終えた画像を、いまの頭の向きに合わせてずらし、画面に並べます。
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
    /// - Parameters:
    ///   - pose: 画面に出るときの、頭の姿勢です。画像を描いたときから動いた分だけ、画像をずらします。
    ///   - present: 描く命令を送る前に、画面に出す命令を加えます。
    func compose(
        _ picture: SpacePicture, for pose: HeadPose, onto screen: any MTLTexture, present: (any MTLCommandBuffer) -> Void
    ) throws(MetalUnavailable) {
        let (commands, encoder) = try context.startDrawing(onto: screen)
        encoder.setRenderPipelineState(pipeline)
        let width = Double(screen.width) / Double(picture.textures.count)
        for (index, texture) in picture.textures.enumerated() {
            encoder.setViewport(MTLViewport(
                originX: Double(index) * width, originY: 0, width: width, height: Double(screen.height), znear: 0, zfar: 1))
            var places = picture.layout.screens[index].places(for: pose, in: picture.layout.viewpoints[index], drawnFor: picture.pose)
            encoder.setVertexBytes(&places, length: MemoryLayout.size(ofValue: places), index: 0)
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
        float3 place;
    };

    vertex Corner corner(uint index [[vertex_id]], constant float3x3 &places [[buffer(0)]]) {
        float2 place = float2(index & 1, index >> 1);
        return { float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1), places * float3(place, 1) };
    }

    /// 画素の間の色を、まわりの4×4画素から補います（Catmull-Rom）。隣り合う2画素だけから補うより、ぼけません。
    fragment float4 color(Corner in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
        // 描いたときに後ろだった方向には、何も写っていません。
        if (in.place.z <= 0) { return float4(0, 0, 0, 1); }
        constexpr sampler linear(filter::linear, address::clamp_to_zero);
        float2 size = float2(picture.get_width(), picture.get_height());
        float2 pixel = in.place.xy / in.place.z * size - 0.5;
        float2 t = fract(pixel);
        float2 left = -t * (1 - t) * (1 - t) / 2;
        float2 right = -t * t * (1 - t) / 2;
        float2 middle = 1 - left - right;
        // 真ん中の2画素は、間を1回で読みます。
        float2 between = t * (0.5 + t * (2 - 1.5 * t)) / middle;
        float2 base = pixel - t + 0.5;
        float2 offsets[3] = { base - 1, base + between, base + 2 };
        float2 weights[3] = { left, middle, right };
        float4 sum = 0;
        for (int y = 0; y < 3; y++) {
            for (int x = 0; x < 3; x++) {
                // 四隅は、重みがほとんどないため省きます。
                if (x != 1 && y != 1) { continue; }
                float3 sample = picture.sample(linear, float2(offsets[x].x, offsets[y].y) / size).rgb;
                sum += float4(sample, 1) * weights[x].x * weights[y].y;
            }
        }
        return float4(sum.rgb / sum.a, 1);
    }
    """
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
