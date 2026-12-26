/// ``SpaceCompositor`` が使う、GPUの処理です。
///
/// パッケージの作り方によって、Metalのファイルを変換できないことがあるため、実行するときに変換します。
enum SpaceShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    \(LensMesh.source)

    // 色は、どれもアルファを掛けた値で扱います。画像の中の位置は、左上を原点とし、画素を単位とします。

    constexpr sampler linear(filter::linear, address::clamp_to_zero);
    /// 平均するときに、縦と横のそれぞれで読む点の数の上限です。
    constant float mostSamples = 8;
    // 割る数が0にならないように使う、いちばん小さい値です。
    constant float leastAlpha = 1e-4;
    constant float leastStep = 1e-6;

    /// 光の強さを、画面に出す値（sRGB）に直します。
    ///
    /// 重ねるのは、直した後の値で行います。半透明の表示が、iPhoneの画面で重ねたときと同じ濃さになります。
    static float3 encoded(float3 light) {
        return select(1.055 * pow(light, 1 / 2.4) - 0.055, light * 12.92, light <= 0.0031308);
    }

    /// 画素の間の色を、まわりの4×4画素から補います（Catmull-Rom）。隣り合う2画素だけから補うより、ぼけません。
    ///
    /// `low` から `high` までの外は、端の色とみなします。
    static float4 sharp(texture2d<float> image, float2 place, float2 low, float2 high) {
        float2 size = float2(image.get_width(), image.get_height());
        float2 pixel = place - 0.5;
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
        float total = 0;
        for (int y = 0; y < 3; y++) {
            for (int x = 0; x < 3; x++) {
                // 四隅は、重みがほとんどないため省きます。
                if (x != 1 && y != 1) { continue; }
                float weight = weights[x].x * weights[y].y;
                sum += image.sample(linear, clamp(float2(offsets[x].x, offsets[y].y), low, high) / size) * weight;
                total += weight;
            }
        }
        return saturate(sum / total);
    }

    /// 画面の1画素に入る範囲の、色の平均です。縮めて出すときに平均しないと、頭を動かしたときに細かい模様がちらつきます。
    ///
    /// `across` と `down` は、画面で右と下に1画素進むと画像の中でどれだけ進むかで、`steps` はその長さです。
    static float4 averaged(
        texture2d<float> image, float2 place, float2 across, float2 down, float2 steps, float2 low, float2 high
    ) {
        float2 size = float2(image.get_width(), image.get_height());
        float2 counts = clamp(ceil(steps), 1.0, mostSamples);
        // 読む点の間隔です。画像の画素の広さと、画素の間を補うときのぼけを合わせて、画面の1画素の広さになるように決めます。
        float2 spacing = sqrt(max(steps * steps - 3, 1) / max(counts * counts - 1, 1));
        float2x2 shift = float2x2(across / steps.x * spacing.x, down / steps.y * spacing.y);
        float4 sum = 0;
        for (float y = 0; y < counts.y; y++) {
            for (float x = 0; x < counts.x; x++) {
                float2 point = place + shift * (float2(x, y) - (counts - 1) / 2);
                sum += image.sample(linear, clamp(point, low, high) / size);
            }
        }
        return sum / (counts.x * counts.y);
    }

    struct PictureCorner {
        float4 position [[position]];
        float3 place;
    };

    vertex PictureCorner pictureCorner(uint index [[vertex_id]], constant float3x3 &places [[buffer(0)]]) {
        float2 place = float2(index & 1, index >> 1);
        return { float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1), places * float3(place, 1) };
    }

    fragment float4 pictureColor(
        PictureCorner in [[stage_in]], constant bool &isOpaque [[buffer(0)]], texture2d<float> picture [[texture(0)]]
    ) {
        // 描いたときに後ろだった方向には、何も写っていません。
        if (in.place.z <= 0) { return 0; }
        float2 size = float2(picture.get_width(), picture.get_height());
        // 端の外は、透明な黒です。
        float4 color = sharp(picture, in.place.xy / in.place.z * size, -size, 2 * size);
        float alpha = isOpaque ? 1 : color.a;
        return float4(encoded(color.rgb / max(alpha, leastAlpha)) * alpha, alpha);
    }

    struct PanelShape {
        float4x4 transform;
        float2 origin;
        float2 size;
    };

    struct PanelCorner {
        float4 position [[position]];
        /// 板の中の位置です。左上が(0, 0)、右下が(1, 1)です。
        float2 place;
    };

    vertex PanelCorner panelCorner(uint index [[vertex_id]], constant PanelShape &shape [[buffer(0)]]) {
        // 端の画素を少しずつ透かせるよう、板より広く描きます。外側は透明になります。
        float2 place = float2(index & 1, index >> 1) * 1.5 - 0.25;
        return { shape.transform * float4(place.x - 0.5, 0.5 - place.y, 0, 1), place };
    }

    fragment float4 panelColor(
        PanelCorner in [[stage_in]], constant PanelShape &shape [[buffer(0)]], texture2d<float> image [[texture(0)]]
    ) {
        float2 size = float2(image.get_width(), image.get_height());
        float2 place = (shape.origin + in.place * shape.size) * size;
        // 画面で右と下に1画素進むと、画像の中でどれだけ進むかです。
        float2 across = dfdx(place);
        float2 down = dfdy(place);
        // 端の画素は、板が覆う割合だけ重ねます。
        float2 inside = min(in.place, 1 - in.place) * shape.size * size;
        float2 coverage = saturate(inside / max(sqrt(across * across + down * down), leastStep) + 0.5);
        if (coverage.x * coverage.y <= 0) { return 0; }
        // 左右の目の画像が隣り合うときに、もう一方の色を混ぜないようにします。
        float2 low = shape.origin * size + 0.5;
        float2 high = (shape.origin + shape.size) * size - 0.5;
        float2 steps = max(float2(length(across), length(down)), leastStep);
        float4 color = mix(
            sharp(image, place, low, high), averaged(image, place, across, down, steps, low, high),
            saturate(max(steps.x, steps.y) - 1));
        return float4(encoded(color.rgb), color.a) * coverage.x * coverage.y;
    }

    struct LensCorner {
        float4 position [[position]];
        /// 曲げる前の画像の中の位置です。左上が(0, 0)、右下が(1, 1)です。
        float2 place;
    };

    vertex LensCorner lensCorner(uint index [[vertex_id]], constant float2 *places [[buffer(0)]]) {
        MeshCorner corner = meshCorner(index);
        return { corner.position, places[corner.number] };
    }

    fragment float4 lensColor(LensCorner in [[stage_in]], texture2d<float> image [[texture(0)]]) {
        float2 size = float2(image.get_width(), image.get_height());
        return sharp(image, in.place * size, 0.5, size - 0.5);
    }
    """
}
