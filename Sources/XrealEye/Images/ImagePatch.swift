import Accelerate
import simd

/// 画像から切り出す、小さな四角の場所です。
struct ImagePatch: Sendable {
    var center: SIMD2<Double>
    /// 四角の中で横へ1つ、縦へ1つ進むときに、画像の中で動く量です。
    var axes: simd_double2x2
}

/// 小さな四角の中の、点の並びです。中心を(0, 0)として、縦横に1ずつ離れて並びます。
struct PatchGrid: Sendable {
    let side: Int
    /// 1、横の位置、縦の位置を、1行ずつ並べたものです。
    private let terms: [Float]

    init(side: Int) {
        self.side = side
        let offsets = (0..<side).map { Float($0) - Float(side - 1) / 2 }
        terms = Array(repeating: 1, count: side * side) + (0..<side).flatMap { _ in offsets }
            + offsets.flatMap { Array(repeating: $0, count: side) }
    }

    var count: Int { side * side }

    /// 点の位置です。
    var points: [SIMD2<Float>] { (0..<count).map { [terms[count + $0], terms[2 * count + $0]] } }

    /// 四角ごとに、点の明るさを並べたものです。
    func values(of patches: [ImagePatch], in image: GrayImage) -> [Float] {
        guard !patches.isEmpty else { return [] }
        let x = patches.flatMap { [Float($0.center.x), Float($0.axes.columns.0.x), Float($0.axes.columns.1.x)] }
        let y = patches.flatMap { [Float($0.center.y), Float($0.axes.columns.0.y), Float($0.axes.columns.1.y)] }
        return image.values(x: x.multiplied(by: terms, inner: 3), y: y.multiplied(by: terms, inner: 3))
    }
}

extension [Float] {
    /// 行列の積です。どちらも、上の行から並べます。
    ///
    /// - Parameter inner: 左の行列の列の数で、右の行列の行の数です。
    func multiplied(by other: [Float], inner: Int) -> [Float] {
        let (rows, columns) = (count / inner, other.count / inner)
        guard rows > 0, columns > 0 else { return [] }
        return [Float](unsafeUninitializedCapacity: rows * columns) { output, count in
            vDSP_mmul(
                self, 1, other, 1, output.baseAddress!, 1, vDSP_Length(rows), vDSP_Length(columns), vDSP_Length(inner))
            count = rows * columns
        }
    }

    /// 行と列を入れ替えた行列です。
    func transposed(columns: Int) -> [Float] {
        guard !isEmpty else { return [] }
        return [Float](unsafeUninitializedCapacity: count) { output, count in
            vDSP_mtrans(self, 1, output.baseAddress!, 1, vDSP_Length(columns), vDSP_Length(self.count / columns))
            count = self.count
        }
    }

    /// 上の行から並べた画像の、右へ進むときと下へ進むときの変化です。左右の端と、上下の端の行では、意味のない値になります。
    func slopes(width: Int) -> (right: [Float], below: [Float]) {
        func slope(_ step: Int) -> [Float] {
            let edge = [Float](repeating: 0, count: step)
            return edge + vDSP.multiply(0.5, vDSP.subtract(self[(2 * step)...], self[..<(count - 2 * step)])) + edge
        }
        return (slope(1), slope(width))
    }
}
