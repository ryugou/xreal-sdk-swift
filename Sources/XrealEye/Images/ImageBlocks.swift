import Accelerate
import simd

/// 画像の模様を、映像と重ねて比べるための、小さな四角の集まりです。
struct ImageBlocks: Sendable {
    /// 四角の1辺にある、比べる点の数です。
    private static let side = 10
    /// 四角の縁の幅です。縁の点は、明るさの変化を求めるためだけに使います。
    private static let edge = 1
    private static let grid = PatchGrid(side: side + 2 * edge)
    /// 縁を除いた、中の点だけを1としたものです。
    private static let inside: [Float] = grid.points.map { max(abs($0.x), abs($0.y)) < Float(side) / 2 ? 1 : 0 }
    private static let insideCount = Float(side * side)
    private static let ones = [Float](repeating: 1, count: grid.count)
    /// 大きな画像を、縦と横にいくつへ分けるかです。分けたところから、四角を1つずつ選びます。
    private static let division = 8

    /// 登録する画像で、模様があるとみなす、明るさの広がりの下限です。これに届かなければ、雑音と見分けられません。
    private static let leastContrast: Float = 0.02
    /// 映像で、模様があるとみなす、明るさの広がりの下限です。
    private static let leastSeenContrast: Float = 0.005
    /// 使う四角の、変化の大きさの下限です。明るさがなだらかに変わるだけのところは、四角の半分ずらしても近さが0.8を下回らず、どこに重ねても合ってしまいます。
    private static let leastDetail = 0.02

    // 写っているかどうかを決める数です。半分が隠れた画像を見つけられ、写っていない画像を取り違えないように、合成した映像で決めました。
    /// よく合ったとみなす、模様の近さです。
    private static let goodLikeness = 0.8
    /// よく合った四角の数の下限です。
    private static let enough = 12
    /// 比べた四角のうち、よく合ったものの割合の下限です。
    private static let enoughShare = 0.25

    /// 横と縦の、点の間隔です。単位はmです。
    let spacing: SIMD2<Double>
    /// 四角の中心です。画像の中心を原点として、右と下へ向かう長さで表します。
    let places: [SIMD2<Double>]
    /// 四角ごとの明るさです。平均を0、2乗の合計を1にします。
    private let pattern: [Float]
    /// 右と下へ進むときの、明るさの変化です。平均を0にします。
    private let slopes: (right: [Float], below: [Float])
    /// 四角ごとの、変化の大きさです。模様がはっきりした向きほど大きくなります。
    private let details: [simd_double2x2]
    /// 四角ごとの、変化と明るさの積の合計です。
    private let offsets: [SIMD2<Double>]

    /// 写っているかどうかを決められるだけの、四角があるかどうかです。
    var isDecisive: Bool { places.count >= Self.enough }

    /// - Parameters:
    ///   - image: 比べる大きさに縮めた画像です。
    ///   - size: 画像の、実物の幅と高さです。単位はmです。
    init(_ image: GrayImage, size: SIMD2<Double>) {
        let spacing = size / [Double(image.width), Double(image.height)]
        let centers = Self.centers(in: image)
        let values = Self.grid.values(of: centers.map { ImagePatch(center: $0, axes: matrix_identity_double2x2) }, in: image)
        var (places, pattern, right, below) = ([SIMD2<Double>](), [Float](), [Float](), [Float]())
        var (details, offsets) = ([simd_double2x2](), [SIMD2<Double>]())
        for (index, center) in centers.enumerated() {
            let block = Array(values[(index * Self.grid.count)..<((index + 1) * Self.grid.count)])
            guard let normal = Self.normalized(block) else { continue }
            let changes = normal.slopes(width: Self.grid.side)
            let (across, down) = (Self.centered(changes.right), Self.centered(changes.below))
            let mixed = Double(vDSP.dot(across, down))
            let detail = simd_double2x2(
                [Double(vDSP.sumOfSquares(across)), mixed], [mixed, Double(vDSP.sumOfSquares(down))])
            guard detail[0][0] + detail[1][1] > Self.leastDetail else { continue }
            let inner = vDSP.multiply(normal, Self.inside)
            places.append((center + 0.5 - [Double(image.width) / 2, Double(image.height) / 2]) * spacing)
            pattern += inner
            right += across
            below += down
            details.append(detail)
            offsets.append([Double(vDSP.dot(across, inner)), Double(vDSP.dot(down, inner))])
        }
        (self.spacing, self.places, self.pattern, slopes) = (spacing, places, pattern, (right, below))
        (self.details, self.offsets) = (details, offsets)
    }

    /// 中の点の平均を0、2乗の合計を1にします。模様がなければ `nil` です。
    private static func normalized(_ block: [Float]) -> [Float]? {
        let inner = vDSP.multiply(block, inside)
        let mean = vDSP.sum(inner) / insideCount
        let size = max(vDSP.sumOfSquares(inner) - mean * mean * insideCount, 0).squareRoot()
        return size > leastContrast * insideCount.squareRoot() ? vDSP.multiply(1 / size, vDSP.add(-mean, block)) : nil
    }

    /// 中の点の平均を0にし、縁を0にします。
    private static func centered(_ block: [Float]) -> [Float] {
        let inner = vDSP.multiply(block, inside)
        return vDSP.add(multiplication: (inside, -vDSP.sum(inner) / insideCount), inner)
    }

    /// 四角の中心を選びます。
    private static func centers(in image: GrayImage) -> [SIMD2<Double>] {
        let (columns, rows) = ((image.width - 2 * edge) / side, (image.height - 2 * edge) / side)
        guard columns > 0, rows > 0 else { return [] }
        if columns * rows <= division * division {
            // 小さな画像では、全体にすき間なく並べます。
            let rest = SIMD2(Double(image.width - columns * side), Double(image.height - rows * side))
            let start = rest / 2 + Double(side - 1) / 2
            return (0..<(columns * rows)).map { start + SIMD2(Double($0 % columns), Double($0 / columns)) * Double(side) }
        }
        // 大きな画像では、分けたそれぞれから、いちばんはっきりした角を選びます。
        var taken = Set<Int>()
        return image.blurred().corners(limit: .max).filter { corner in
            taken.insert(Int(corner.x) * division / image.width + Int(corner.y) * division / image.height * division).inserted
        }
    }
}

extension ImageBlocks {
    /// 映像と重ねて比べた結果です。
    struct Comparison {
        /// 映像に写っている四角ごとの、模様の近さです。同じなら1、関係がなければ0に近くなります。
        fileprivate(set) var likenesses: [Double] = []
        /// 重なりがよくなる向きへ、場所と向きを変えるためのものです。
        fileprivate(set) var step = PlaneStep()

        /// よく合う四角ほど重く数えた、近さの合計です。隠れているところの、偶然の似方に引っぱられません。
        var fit: Double { likenesses.reduce(0) { $0 + $1 * Self.weight(of: $1) } }

        /// 重なりのよさです。すべての四角が同じ模様なら1です。
        var likeness: Double { likenesses.isEmpty ? 0 : fit / Double(likenesses.count) }

        /// 場所と向きを直すときに、四角ごとの違いを数える重みです。`fit` が大きくなる向きに合わせます。
        fileprivate static func weight(of likeness: Double) -> Double {
            let square = likeness * likeness
            return likeness > 0 ? square * square : 0
        }

        /// 登録した画像が写っているとみなせるかどうかです。
        var isMatching: Bool {
            let count = likenesses.count { $0 > goodLikeness }
            return count >= enough && Double(count) >= enoughShare * Double(likenesses.count)
        }
    }

    /// 映像の、この場所と向きに見えるはずのところを、模様と比べます。
    func compared(with picture: CameraPicture, level: Int, at pose: PlanePose) -> Comparison {
        var (patches, seen) = ([ImagePatch](), [(index: Int, motion: PlaneMotion)]())
        for index in places.indices {
            guard let (patch, motion) = projected(index, at: pose, in: picture, level: level) else { continue }
            patches.append(patch)
            seen.append((index, motion))
        }
        guard !patches.isEmpty else { return Comparison() }
        let count = Self.grid.count
        let values = Self.grid.values(of: patches, in: picture.levels[level])
        func sums(_ rows: [Float]) -> [Float] { rows.multiplied(by: Self.ones, inner: count) }
        func products(_ all: [Float]) -> [Float] {
            sums(vDSP.multiply(values, seen.count == places.count ? all : seen.flatMap { all[($0.index * count)..<(($0.index + 1) * count)] }))
        }
        let inner = vDSP.multiply(values, [Float](repeating: 1, count: patches.count).multiplied(by: Self.inside, inner: 1))
        let (totals, squares) = (sums(inner), sums(vDSP.square(inner)))
        let (likeness, right, below) = (products(pattern), products(slopes.right), products(slopes.below))
        var result = Comparison()
        for (row, block) in seen.enumerated() {
            let size = max(squares[row] - totals[row] * totals[row] / Self.insideCount, 0).squareRoot()
            // 映像に模様がないところは、比べられません。
            guard size > Self.leastSeenContrast * Self.insideCount.squareRoot() else {
                result.likenesses.append(0)
                continue
            }
            let near = Double(likeness[row] / size)
            result.likenesses.append(near)
            guard near > 0 else { continue }
            let weight = Comparison.weight(of: near)
            result.step.add(
                block.motion, weight: details[block.index] * weight,
                goal: (offsets[block.index] - SIMD2(Double(right[row] / size), Double(below[row] / size))) * weight)
        }
        return result
    }

    /// 四角が写るはずのところと、場所と向きを変えたときの動き方です。動く量は、四角の中の点いくつ分かで表します。
    private func projected(
        _ index: Int, at pose: PlanePose, in picture: CameraPicture, level: Int
    ) -> (ImagePatch, PlaneMotion)? {
        let steps = Double(Self.side)
        let (across, down) = (SIMD2(steps / 2 * spacing.x, 0), SIMD2(0, steps / 2 * spacing.y))
        guard let motion = pose.motion(of: places[index]),
              let center = picture.place(toward: motion.direction, level: level),
              let right = pose.direction(of: places[index] + across), let left = pose.direction(of: places[index] - across),
              let below = pose.direction(of: places[index] + down), let above = pose.direction(of: places[index] - down),
              let rightPlace = picture.place(toward: right, level: level), let leftPlace = picture.place(toward: left, level: level),
              let belowPlace = picture.place(toward: below, level: level), let abovePlace = picture.place(toward: above, level: level)
        else { return nil }
        let patch = ImagePatch(
            center: center, axes: simd_double2x2((rightPlace - leftPlace) / steps, (belowPlace - abovePlace) / steps))
        return (patch, motion.converted(by: simd_double2x2((right - left) / steps, (below - above) / steps).inverse))
    }
}
