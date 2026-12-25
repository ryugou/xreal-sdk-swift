/// ``SimulatedCamera`` が使う、GPUの処理です。
///
/// レンズのゆがみに合わせるため、絵の全体を升目に分け、升目の角に写る方向を渡して、間を補います。色は、画像の値のまま扱います。
enum SimulatedCameraShaders {
    /// 升目の数です。
    static let columns = 64
    static let rows = 36
    static let vertexCount = columns * rows * 6

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Corner {
        float4 position [[position]];
        /// 写る方向です。右がX、上がY、手前がZで、長さは決まっていません。
        float3 direction;
    };

    /// `directions` は、升目の角に写る、カメラから見た方向です。`rotation` は、それを ``Corner/direction`` の座標に直します。
    vertex Corner corner(
        uint index [[vertex_id]], constant float2 *directions [[buffer(0)]], constant float3x3 &rotation [[buffer(1)]]
    ) {
        constexpr uint2 corners[6] = { uint2(0, 0), uint2(1, 0), uint2(0, 1), uint2(0, 1), uint2(1, 0), uint2(1, 1) };
        uint cell = index / 6;
        uint2 corner = uint2(cell % \(columns), cell / \(columns)) + corners[index % 6];
        float2 place = float2(corner) / float2(\(columns), \(rows));
        float3 seen = float3(directions[corner.y * \(columns + 1) + corner.x], 1);
        return { float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1), rotation * seen };
    }

    /// 方角の目盛りです。水平線の上と下を塗り分け、10度ごとに線を引きます。正面の方角の線は、色を変えます。
    fragment float4 surroundings(Corner in [[stage_in]]) {
        constexpr float degree = M_PI_F / 180;
        float3 direction = normalize(in.direction);
        float elevation = asin(clamp(direction.y, -1.0, 1.0));
        float heading = atan2(direction.x, -direction.z);
        // いちばん近い線までの角度です。方角の線は、真上と真下に近づくほど混み合うため、手前で止めます。
        float2 lines = float2(heading, elevation) / (10 * degree);
        float2 away = abs(lines - rint(lines)) * 10 * degree * float2(cos(elevation), 1);
        if (abs(elevation) > 80 * degree) { away.x = 1; }
        // 線の太さは0.2度で、水平線と正面の線は0.4度です。1画素は約0.1度です。
        bool isFront = abs(heading) < 5 * degree;
        bool isHorizon = abs(elevation) < 5 * degree;
        float2 widths = float2(isFront ? 0.4 : 0.2, isHorizon ? 0.4 : 0.2) * degree;
        float2 strength = saturate((widths / 2 - away) / (0.1 * degree) + 0.5);
        float3 color = elevation > 0 ? float3(0.60, 0.66, 0.72) : float3(0.45, 0.43, 0.41);
        color = mix(color, float3(0.85), strength.y);
        color = mix(color, isFront ? float3(0.95, 0.45, 0.10) : float3(0.85), strength.x);
        return float4(color, 1);
    }

    /// 置いた画像です。`side` と `up` は、画像の右と上の方向を、幅と高さで割ったものです。
    struct Shape {
        float3 center;
        float3 side;
        float3 up;
        float3 front;
    };

    fragment float4 placed(
        Corner in [[stage_in]], constant Shape &shape [[buffer(0)]], texture2d<float> image [[texture(0)]]
    ) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
        // カメラからの線が画像の面に当たる位置（左上が(0, 0)、右下が(1, 1)）を求めます。`depth` は、面が前にある方向で正です。
        float depth = -dot(in.direction, shape.front);
        float3 hit = -in.direction * dot(shape.center, shape.front) - shape.center * depth;
        float2 offset = float2(dot(hit, shape.side), -dot(hit, shape.up));
        float2 place = 0.5 + offset / depth;
        float4 color = image.sample(smooth, place, gradient2d(dfdx(place), dfdy(place)));
        // 端の画素は、画像が覆う割合だけ重ねます。4辺までの画素の数は、`depth` で割る前の値から求めます。割った後の値は、面と平行な方向で急に変わるためです。
        float4 edges = float4(0.5 * depth + offset, 0.5 * depth - offset);
        float4 slopes = sqrt(dfdx(edges) * dfdx(edges) + dfdy(edges) * dfdy(edges));
        float4 inside = saturate(edges / slopes + 0.5);
        float coverage = inside.x * inside.y * inside.z * inside.w;
        return coverage > 0 ? color * coverage : 0;
    }
    """
}
