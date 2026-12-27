import Accelerate
import simd

/// 映像に写った関節に、手の骨組みを重ねます。
///
/// 1台のカメラの映像では、関節までの距離は分かりません。骨の長さが決まった骨組みを、すべての関節に合うように重ねて求めます。
struct HandFitter {
    /// 見える方向の、ばらつきの目安です。1280画素の幅の映像で、約4画素です。
    private static let blur = 4.0 / 608
    /// ばらつきの何倍までを、大きく外れていないとみなすかです。
    private static let tolerance = 3.0
    /// 動かせる範囲を超えて曲げた角度の、目安です。単位はラジアンです。
    private static let overbend = 0.05
    /// 前のコマの結果を使わないときに、合わせ始める傾きです。カメラの正面を向いた手と、奥や手前に約50度傾けた手です。
    private static let leans = [0, 0.9, -0.9]
    /// 手のひらの向きが分かる、見える長さの下限です。
    private static let leastPalm = 1e-3

    /// 直す回数の上限です。
    static let steps = 15
    /// 場所と向きだけを合わせるときと、前のコマの続きから合わせるときの、直す回数の上限です。
    static let quickSteps = 8
    /// 1回直すときに、抑える強さを変えてやり直す回数の上限です。
    private static let attempts = 5
    /// 大きく動かしすぎないように抑える強さの、始めの値です。
    private static let damping = 1e-2
    /// ずれが小さくなったときに、抑える強さに掛ける数です。
    private static let easing = 0.1
    /// ずれが小さくならないときに、抑える強さに掛ける数です。
    private static let tightening = 10.0
    /// ずれの小さくなる割合が、これより小さければ、直し終えます。
    private static let leastGain = 1e-4

    /// 曲げたときの変わり方を調べるために、少しだけ曲げる角度です。単位はラジアンです。
    private static let nudge = 1e-5

    /// 回す量とずらす量の数です。
    fileprivate static let moveCount = 6
    private static let sightCount = 2 * HandSight.joints.count

    let sight: HandSight

    /// 重ねた結果です。
    struct Fit {
        var placement: HandPlacement
        /// ずれの大きさです。小さいほど、よく合っています。
        var cost: Double
    }

    /// 前のコマの結果を使わずに、いくつかの傾きと形から始めて、いちばん合うものを選びます。
    ///
    /// - Parameters:
    ///   - isLeft: 左手かどうかです。
    ///   - scale: 骨組みの1 mmが、この手の何mにあたるかです。
    func fitted(isLeft: Bool, scale: Double) -> Fit {
        let (palm, across) = (sight.palm, sight.across)
        let up = simd_length(palm) > Self.leastPalm ? simd_normalize(palm) : [0, -1]
        // 右手の甲が見えているとき、人差し指は、指の先に向かって左にあります。
        let isIndexOnLeft = up.x * across.y - up.y * across.x < 0
        let facing = HandModel.Joint(forward: SIMD3(up, 0), back: [0, 0, isIndexOnLeft != isLeft ? -1 : 1]).orientation
        let fits = HandModel.samples.map { angles in
            let shape = HandShape(angles, isLeft: isLeft)
            // 先に場所と向きだけを合わせると、半分の時間で済みます。
            let starts = Self.leans.map { lean in
                fitted(
                    from: HandPlacement(
                        position: SIMD3(sight.direction(of: .wrist), 1) * (HandModel.palmLength * scale / sight.size),
                        orientation: simd_quatd(angle: lean, axis: [up.y, -up.x, 0]) * facing, shape: shape, scale: scale),
                    steps: Self.quickSteps, bendsJoints: false)
            }
            return fitted(from: starts.min { $0.cost < $1.cost }!.placement)
        }
        return fits.min { $0.cost < $1.cost }!
    }

    /// ずれがいちばん小さくなるように直します。
    ///
    /// - Parameter bendsJoints: 手の形も変えるかどうかです。変えないときは、場所と向きだけを合わせます。
    func fitted(from start: HandPlacement, steps: Int = Self.steps, bendsJoints: Bool = true) -> Fit {
        var errors = errors(of: start, bendsJoints: bendsJoints)
        var fit = Fit(placement: start, cost: cost(of: errors))
        var damping = Self.damping
        for _ in 0..<steps {
            let (matrix, goal) = slope(of: fit.placement, errors: errors, bendsJoints: bendsJoints)
            var gain = 0.0
            for _ in 0..<Self.attempts where gain == 0 {
                if let change = Self.solved(matrix, goal, damping: damping) {
                    let placement = fit.placement.moved(by: change)
                    let next = self.errors(of: placement, bendsJoints: bendsJoints)
                    let cost = cost(of: next)
                    if cost < fit.cost {
                        gain = 1 - cost / fit.cost
                        (fit, errors) = (Fit(placement: placement, cost: cost), next)
                    }
                }
                damping *= gain > 0 ? Self.easing : Self.tightening
            }
            guard gain > Self.leastGain else { break }
        }
        return fit
    }

    /// 見える方向の差と、手の形の無理の大きさです。どれも、目安に対する倍率で表します。
    private func errors(of placement: HandPlacement, bendsJoints: Bool) -> [Double] {
        var errors: [Double] = []
        for (index, place) in placement.landmarks.enumerated() {
            let miss = HandPlacement.direction(toward: place) - sight.directions[index]
            let gap = miss / Self.blur * sight.confidences[index].squareRoot()
            errors.append(gap.x)
            errors.append(gap.y)
        }
        guard bendsJoints else { return errors }
        for (index, angle) in placement.shape.angles.enumerated() {
            errors.append((angle - HandModel.rest[index]) / HandModel.variation[index])
            errors.append((min(angle - HandModel.lowest[index], 0) + max(angle - HandModel.highest[index], 0)) / Self.overbend)
        }
        return errors
    }

    /// ずれごとの、曲げると変わる指の番号です。どの指を曲げても変わらないずれは `nil` です。
    private static let digits: [Int?] = {
        let sights: [Int?] = HandSight.joints.indices.map { $0 > 0 ? ($0 - 1) / HandSight.jointsPerDigit : nil }
        let angles: [Int?] = (0..<HandModel.angleCount).map { $0 / HandModel.anglesPerDigit }
        return (sights + angles).flatMap { [$0, $0] }
    }()

    /// 大きく外れた関節を軽く数えた、ずれの大きさです。
    private func cost(of errors: [Double]) -> Double {
        let sight = stride(from: 0, to: Self.sightCount, by: 2).reduce(0) { cost, index in
            cost + Self.tolerance * Self.tolerance * log1p(Self.excess(of: errors, at: index))
        }
        return errors[Self.sightCount...].reduce(sight) { $0 + $1 * $1 }
    }

    /// 関節の見える方向の差が、`tolerance` の何倍かを、2乗で表したものです。
    ///
    /// - Parameter index: 右への差の番号です。次の番号が、下への差です。
    private static func excess(of errors: [Double], at index: Int) -> Double {
        (errors[index] * errors[index] + errors[index + 1] * errors[index + 1]) / (tolerance * tolerance)
    }

    /// 少し変えたときのずれの変わり方から、ずれを小さくするための連立方程式を作ります。
    private func slope(
        of placement: HandPlacement, errors: [Double], bendsJoints: Bool
    ) -> (matrix: [Double], goal: [Double]) {
        // 大きく外れた関節は、軽く数えます。
        var weights = [Double](repeating: 1, count: errors.count)
        for index in stride(from: 0, to: Self.sightCount, by: 2) {
            let weight = (1 / (1 + Self.excess(of: errors, at: index))).squareRoot()
            (weights[index], weights[index + 1]) = (weight, weight)
        }
        let count = Self.moveCount + (bendsJoints ? HandModel.angleCount : 0)
        // ずれごとに1行ずつ並べます。
        var slopes = [Double](repeating: 0, count: errors.count * count)
        let middle = placement.place(of: HandPlacement.pivot)
        for (joint, place) in placement.landmarks.enumerated() {
            let depth = HandPlacement.depth(of: place)
            let share = weights[2 * joint] * sight.confidences[joint].squareRoot() / (depth * Self.blur)
            let sides = [SIMD3(share, 0, -share * place.x / depth), SIMD3(0, share, -share * place.y / depth)]
            for (side, toward) in sides.enumerated() {
                let (turn, shift) = (simd_cross(place - middle, toward), toward * placement.position.z)
                let first = (2 * joint + side) * count
                for axis in 0..<3 { (slopes[first + axis], slopes[first + 3 + axis]) = (turn[axis], shift[axis]) }
            }
        }
        if bendsJoints {
            for joint in 0..<HandModel.anglesPerDigit {
                // ほかの指のずれは変わらないため、5本の指の同じ関節を、一度に曲げて調べます。
                var change = [Double](repeating: 0, count: count)
                for digit in 0..<HandModel.digitCount { change[Self.moveCount + digit * HandModel.anglesPerDigit + joint] = Self.nudge }
                let moved = self.errors(of: placement.moved(by: change), bendsJoints: true)
                let changes = vDSP.multiply(weights, vDSP.divide(vDSP.subtract(moved, errors), Self.nudge))
                for (row, digit) in Self.digits.enumerated() {
                    guard let digit else { continue }
                    slopes[row * count + Self.moveCount + digit * HandModel.anglesPerDigit + joint] = changes[row]
                }
            }
        }
        let columns = Self.filled(slopes.count) { vDSP_mtransD(slopes, 1, $0, 1, vDSP_Length(count), vDSP_Length(errors.count)) }
        let matrix = Self.filled(count * count) {
            vDSP_mmulD(columns, 1, slopes, 1, $0, 1, vDSP_Length(count), vDSP_Length(count), vDSP_Length(errors.count))
        }
        let goals = vDSP.multiply(-1, vDSP.multiply(weights, errors))
        let goal = Self.filled(count) {
            vDSP_mmulD(columns, 1, goals, 1, $0, 1, vDSP_Length(count), 1, vDSP_Length(errors.count))
        }
        return (matrix, goal)
    }

    private static func filled(_ count: Int, by work: (UnsafeMutablePointer<Double>) -> Void) -> [Double] {
        [Double](unsafeUninitializedCapacity: count) { buffer, filled in
            work(buffer.baseAddress!)
            filled = count
        }
    }

    /// 対称な行列の連立方程式を解きます。解けなければ `nil` です。
    ///
    /// - Parameter damping: 大きく動かしすぎないように抑える強さです。
    private static func solved(_ matrix: [Double], _ goal: [Double], damping: Double) -> [Double]? {
        let count = goal.count
        var (lower, result) = (matrix, goal)
        let isSolved = lower.withUnsafeMutableBufferPointer { lower in
            let lower = lower.baseAddress!
            for a in 0..<count {
                let row = lower + a * count
                for b in 0..<a { row[b] = (row[b] - dot(row, lower + b * count, b)) / lower[b * count + b] }
                let square = row[a] * (1 + damping) - dot(row, row, a)
                guard square > 0 else { return false }
                row[a] = square.squareRoot()
            }
            return result.withUnsafeMutableBufferPointer { result in
                let result = result.baseAddress!
                for a in 0..<count { result[a] = (result[a] - dot(lower + a * count, result, a)) / lower[a * count + a] }
                for a in (0..<count).reversed() {
                    // 最後の行より後には、足すものがありません。
                    let rest = a + 1 < count ? dot(lower + (a + 1) * count + a, result + a + 1, count - a - 1, stride: count) : 0
                    result[a] = (result[a] - rest) / lower[a * count + a]
                }
                return true
            }
        }
        return isSolved ? result : nil
    }

    /// 同じ順番のものを掛けて、足し合わせたものです。
    private static func dot(
        _ a: UnsafePointer<Double>, _ b: UnsafePointer<Double>, _ count: Int, stride: Int = 1
    ) -> Double {
        var sum = 0.0
        vDSP_dotprD(a, stride, b, 1, &sum, vDSP_Length(count))
        return sum
    }
}

private extension HandPlacement {
    /// 骨組みの中の、手のひらの真ん中です。
    static let pivot = SIMD3<Double>(0, 0, -55)

    /// 少し変えたものです。
    ///
    /// - Parameter change: 手のひらの真ん中を通る軸で回す量（ラジアン）、手までの距離に対するずらす量、関節の曲げ方の順に並べます。
    func moved(by change: [Double]) -> HandPlacement {
        var next = self
        let rotation = simd_quatd(rotationVector: SIMD3(change[0], change[1], change[2]))
        let arm = orientation.act(Self.pivot * scale)
        next.orientation = (rotation * orientation).normalized
        next.position += arm - rotation.act(arm)
        next.position += SIMD3(change[3], change[4], change[5]) * position.z
        let bends = change[HandFitter.moveCount...]
        if !bends.isEmpty { next.shape = HandShape(vDSP.add(shape.angles, bends), isLeft: isLeft) }
        return next
    }
}
