/// カメラの映像を、レンズのゆがみに合わせて描くための升目です。
///
/// 映像の全体を升目に分け、角に写る方向を求めます。升目の中は、GPUが間を補います。1280×720の映像では、1つの升目が10画素になり、ずれは0.5画素より小さくなります。
enum LensMesh {
    /// 升目の数です。
    static let columns = 128
    static let rows = 72
    /// 1つの升目を、2つの三角形で描きます。
    static let vertexCount = columns * rows * 6

    /// 升目の角に写る、カメラから見た方向です。左上から右へ、行ごとに並びます。
    static func directions(through lens: LensModel) -> [SIMD2<Double>] {
        (0...rows).flatMap { row in
            (0...columns).map { column in
                lens.direction(at: SIMD2(Double(column), Double(row)) / SIMD2(Double(columns), Double(rows)))
            }
        }
    }

    /// 頂点の番号から、升目の角を求める、GPUの処理です。
    static let source = """
    struct MeshCorner {
        /// 描く先の中の場所です。
        float4 position;
        /// 角の番号です。左上から右へ、行ごとに数えます。
        uint number;
    };

    static MeshCorner meshCorner(uint index) {
        constexpr uint2 corners[6] = { uint2(0, 0), uint2(1, 0), uint2(0, 1), uint2(0, 1), uint2(1, 0), uint2(1, 1) };
        uint cell = index / 6;
        uint2 corner = uint2(cell % \(columns), cell / \(columns)) + corners[index % 6];
        float2 place = float2(corner) / float2(\(columns), \(rows));
        return { float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1), corner.y * \(columns + 1) + corner.x };
    }
    """
}
