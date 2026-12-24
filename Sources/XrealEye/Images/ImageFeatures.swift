import Accelerate
import simd

/// 画像の中の目印になる角と、そのまわりの模様です。
///
/// 模様は、回っていても、明るさが変わっていても、同じ数の並びになるように表します。大きさの違いには対応しないため、いろいろな大きさの画像どうしを比べます。
struct ImageFeatures: Sendable {
    /// 似ている角の組とみなす、違いの上限です。2番目に似ている角との違いに対する割合です。
    private static let largestShare: Float = 0.7

    /// 角の場所と、まわりの模様の向きです。`axes` は、模様の向きに合わせた四角の、横と縦の向きです。
    let corners: [ImagePatch]
    /// まわりの模様を表す数です。1つの列が1つの角で、2乗の合計は1です。
    private let descriptions: [Float]

    /// - Parameter limit: 使う角の数の上限です。はっきりした角から選びます。
    init(_ image: GrayImage, limit: Int) {
        let smooth = image.blurred()
        corners = Self.turned(smooth.corners(limit: limit), in: smooth)
        descriptions = Self.describe(corners, in: smooth)
    }

    /// 似ている角の組を求めます。
    ///
    /// 2番目に似ている角とあまり変わらないものは、まちがいやすいので除きます。
    ///
    /// - Parameter other: 比べる相手の角です。
    /// - Returns: 自分の角の番号と、相手の角の番号の組です。
    func matches(in other: ImageFeatures) -> [(own: Int, other: Int)] {
        let count = other.corners.count
        guard !corners.isEmpty, count > 1 else { return [] }
        var likeness = descriptions.transposed(columns: corners.count).multiplied(by: other.descriptions, inner: Self.length)
        return likeness.withUnsafeMutableBufferPointer { likeness in
            corners.indices.compactMap { index in
                let row = likeness.baseAddress! + index * count
                var (best, place, second) = (Float.zero, vDSP_Length(0), Float.zero)
                vDSP_maxvi(row, 1, &best, &place, vDSP_Length(count))
                row[Int(place)] = -1
                vDSP_maxv(row, 1, &second, vDSP_Length(count))
                return 1 - best < Self.largestShare * (1 - second) ? (index, Int(place)) : nil
            }
        }
    }
}

extension ImageFeatures {
    /// 模様を、縦と横にいくつの場所へ分けるかです。
    private static let division = 4
    /// 分けた1つの場所の、1辺の点の数です。
    private static let cellSide = 4
    private static let cellCount = division * division
    /// 模様を表す数の個数です。変化の4つの向きと、場所の組み合わせです。
    private static let length = 4 * cellCount
    /// 模様を読む点の間隔です。単位は画素です。
    private static let spacing = 1.5
    private static let orientationGrid = PatchGrid(side: 15)
    /// 縁の点は、明るさの変化を求めるためだけに使います。
    private static let descriptionGrid = PatchGrid(side: division * cellSide + 2)
    /// 模様の向きを決められる、明るさの偏りの下限です。まわりが一様なら、向きはありません。
    private static let leastMoment = 1e-9

    /// 明るい側へ向かう方向を、横、縦の順に求める重みです。円の中だけを使います。
    private static let moments: [Float] = orientationGrid.points.flatMap { point -> [Float] in
        simd_length(point) <= Float(orientationGrid.side) / 2 ? [point.x, point.y] : [0, 0]
    }

    /// 四角をいくつかの場所に分け、となりへなめらかに移りながら合計するための重みです。中心から離れるほど、軽くします。
    private static let pools: [Float] = descriptionGrid.points.flatMap { point -> [Float] in
        let (side, half) = (Float(cellSide), Float(division * cellSide) / 2)
        return (0..<cellCount).map { cell in
            let center = (SIMD2(Float(cell % division), Float(cell / division)) + 0.5) * side - half
            let share = simd_max(1 - abs(point - center) / side, .zero)
            let isInside = max(abs(point.x), abs(point.y)) < half
            return isInside ? share.x * share.y * exp(-simd_length_squared(point) / (2 * half * half)) : 0
        }
    }

    /// 角ごとに、まわりの模様の向きを求めます。
    private static func turned(_ points: [SIMD2<Double>], in image: GrayImage) -> [ImagePatch] {
        let level = points.map { ImagePatch(center: $0, axes: simd_double2x2(diagonal: [spacing, spacing])) }
        let sums = orientationGrid.values(of: level, in: image).multiplied(by: moments, inner: orientationGrid.count)
        return points.indices.map { index in
            let sum = SIMD2(Double(sums[2 * index]), Double(sums[2 * index + 1]))
            let right = simd_length(sum) > leastMoment ? simd_normalize(sum) : [1, 0]
            return ImagePatch(center: points[index], axes: simd_double2x2(right, [-right.y, right.x]))
        }
    }

    /// 角ごとに、まわりの明るさの変化を、4つの向きと場所に分けて合計します。
    private static func describe(_ corners: [ImagePatch], in image: GrayImage) -> [Float] {
        guard !corners.isEmpty else { return [] }
        let patches = corners.map { ImagePatch(center: $0.center, axes: $0.axes * spacing) }
        let (right, below) = descriptionGrid.values(of: patches, in: image).slopes(width: descriptionGrid.side)
        let parts = [right, vDSP.negative(right), below, vDSP.negative(below)].flatMap { change in
            vDSP.threshold(change, to: 0, with: .clampToThreshold)
                .multiplied(by: pools, inner: descriptionGrid.count).transposed(columns: cellCount)
        }
        return normalized(parts, columns: corners.count)
    }

    /// 列ごとに、2乗の合計を1にします。
    private static func normalized(_ parts: [Float], columns: Int) -> [Float] {
        let rows = (0..<length).map { parts[($0 * columns)..<(($0 + 1) * columns)] }
        // 模様がない角でも、0で割らないようにします。
        let almostZero: Float = 1e-12
        let sums = rows.reduce(into: [Float](repeating: almostZero, count: columns)) { sums, row in
            sums = vDSP.add(multiplication: (row, row), sums)
        }
        let scales = vDSP.divide(1, vForce.sqrt(sums))
        return rows.flatMap { vDSP.multiply($0, scales) }
    }
}

extension GrayImage {
    /// 角とみなす、明るさの変化の大きさの下限です。
    private static let leastStrength: Float = 2.5e-6
    /// 縦横にこの画素数までの範囲で、いちばんはっきりした角だけを選びます。
    private static let cornerReach = 4
    /// 角を選ばない、端の幅です。まわりの模様が画像の外にはみ出す角を除きます。
    private static let margin = 12

    /// 縦にも横にも明るさが変わる、角の場所を求めます。はっきりしたものから並べます。
    func corners(limit: Int) -> [SIMD2<Double>] {
        let margin = Self.margin
        guard min(width, height) > 2 * margin else { return [] }
        let (right, below) = pixels.slopes(width: width)
        func gathered(_ first: [Float], _ second: [Float]) -> [Float] {
            GrayImage(width: width, height: height, pixels: vDSP.multiply(first, second)).blurred().pixels
        }
        let (horizontal, vertical, mixed) = (gathered(right, right), gathered(below, below), gathered(right, below))
        // 変化がいちばん小さい向きの、変化の大きさです。
        let difference = vDSP.multiply(0.5, vDSP.subtract(horizontal, vertical))
        let spread = vForce.sqrt(vDSP.add(multiplication: (difference, difference), multiplication: (mixed, mixed)))
        let strength = vDSP.subtract(vDSP.multiply(0.5, vDSP.add(horizontal, vertical)), spread)
        // まわりでいちばん強いところだけを2とし、ほかを0とします。割って比べると、同じ値どうしでも1に届かない環境があります。
        let peaks = GrayImage(width: width, height: height, pixels: strength).peaks(reach: Self.cornerReach).pixels
        let least = vDSP.threshold(peaks, to: Self.leastStrength, with: .clampToThreshold)
        let gate = vDSP.add(1, vDSP.threshold(vDSP.subtract(strength, least), to: 0, with: .signedConstant(1)))
        let numbers = vDSP.ramp(withInitialValue: Float.zero, increment: 1, count: gate.count)
        return vDSP.compress(numbers, gatingVector: gate, nonZeroGatingCount: nil).map { Int($0) }
            .filter { place in
                (margin..<(width - margin)).contains(place % width) && (margin..<(height - margin)).contains(place / width)
            }
            .sorted { strength[$0] > strength[$1] }.prefix(limit).map { [Double($0 % width), Double($0 / width)] }
    }
}
