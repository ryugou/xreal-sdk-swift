import Foundation
import simd

/// 映像の中の手を、コマをまたいで追います。
struct HandFinder {
    /// 見えなくなってから、最後の場所を知らせ続ける時間です。単位は秒です。
    static let patience: TimeInterval = 0.3

    /// 映像の1コマに写った手です。
    struct Sighting: Sendable {
        var sight: HandSight
        /// 映像から判定した左右です。左手なら `true`、分からなければ `nil` です。
        var isLeft: Bool?
        /// 映像を回して見つけたかどうかです。
        var isTurned = false
    }

    private let camera: GlassesViewpoint
    /// 骨組みの1 mmが、この手の何mにあたるかです。
    private let scale: Double
    private var tracks: [HandTrack] = []
    private var lastSight: CameraSight?
    /// 先に調べる向きです。最後に手が見つかった向きにします。
    private var turn = HandDetector.Turn.none

    /// - Parameters:
    ///   - camera: 映像を撮るカメラです。
    ///   - handLength: 手首のしわから中指の先までの長さです。単位はmです。
    init(camera: GlassesViewpoint, handLength: Double) {
        self.camera = camera
        scale = handLength / HandModel.length
    }

    /// コマに写った手から、左右の手の場所と形を求めます。
    ///
    /// - Parameters:
    ///   - head: コマを撮影したときの頭の姿勢です。
    ///   - time: コマを撮影した時刻です。単位は秒です。
    ///   - look: コマを渡した向きに回して、写っている手を調べる処理です。
    mutating func find(for head: HeadPose, at time: TimeInterval, look: (HandDetector.Turn) -> [Sighting]) -> TrackedHands {
        let sight = CameraSight(of: camera, for: head)
        if let lastSight { for index in tracks.indices { tracks[index].turn(from: lastSight, to: sight) } }
        lastSight = sight
        // メガネの時計で測るため、メガネを差し直すと、前のコマより戻ることがあります。
        tracks.removeAll { time < $0.time || time - $0.time > Self.patience }
        let seen = search(look)
        let used = follow(seen, at: time)
        for index in seen.indices where tracks.count < HandDetector.handLimit && !used.contains(index) {
            if let track = HandTrack(seen[index], scale: scale, at: time) { tracks.append(track) }
        }
        return TrackedHands(left: hand(isLeft: true, from: sight), right: hand(isLeft: false, from: sight))
    }

    /// 追っている手がすべて見つかるまで、映像を回しながら調べます。
    private mutating func search(_ look: (HandDetector.Turn) -> [Sighting]) -> [Sighting] {
        var seen: [Sighting] = []
        let first = turn
        for next in [first] + HandDetector.Turn.allCases.filter({ $0 != first }) {
            // 両手が近いときや、回して調べ直したときは、同じ手が2つ見つかることがあります。
            for sighting in look(next) where sighting.isUsable && !seen.contains(where: { $0.isSame(as: sighting) }) {
                seen.append(sighting)
                turn = next
            }
            if tracks.allSatisfy({ track in seen.contains { track.gap(to: $0) < HandTrack.reach } }) { break }
        }
        // 手を追っていない間は、コマごとに、回す向きを替えます。
        if seen.isEmpty, tracks.isEmpty { turn = turn.next }
        return seen
    }

    /// 追っている手の近くに見えるものを、同じ手とみなして追います。
    ///
    /// - Returns: 同じ手とみなしたものの番号です。
    private mutating func follow(_ sightings: [Sighting], at time: TimeInterval) -> Set<Int> {
        let pairs = tracks.indices.flatMap { track in
            sightings.indices.map { (track: track, sighting: $0, gap: tracks[track].gap(to: sightings[$0])) }
        }
        var (followed, used) = (Set<Int>(), Set<Int>())
        // 片方の手が見えないときに、もう片方と取り違えないように、近い組から決めます。
        for pair in pairs.sorted(by: { $0.gap < $1.gap }) where pair.gap < HandTrack.reach {
            guard !followed.contains(pair.track), !used.contains(pair.sighting) else { continue }
            followed.insert(pair.track)
            used.insert(pair.sighting)
            tracks[pair.track].follow(sightings[pair.sighting], at: time)
        }
        return used
    }

    /// 2つとも同じ側の手に見えるときは、確かなほうを選びます。
    private func hand(isLeft: Bool, from sight: CameraSight) -> TrackedHand? {
        tracks.filter { $0.placement.isLeft == isLeft }.max { abs($0.leftness) < abs($1.leftness) }.map {
            TrackedHand($0.placement, isPinching: $0.isPinching, from: sight)
        }
    }
}

/// 追っている手です。
struct HandTrack {
    /// 同じ手とみなす、見える方向の差の上限です。
    static let reach = 0.35
    /// これよりずれが大きければ、見まちがいとみなして使いません。描いた手の映像では、見つけた約33,000回の99%が、これより小さくなりました。
    private static let limit = 60.0
    /// これよりずれが大きければ、前のコマの結果から離れて、最初から探し直します。描いた手の映像では、追っているコマの約1〜3割が、これより大きくなりました。
    private static let doubt = 30.0
    /// 左右の見当が、これだけ片方へ寄れば、はっきりしたとみなします。
    private static let certainty = 12.0
    /// 探し直した結果に替える、ずれの大きさの上限です。前のコマの続きから合わせたときのずれに対する割合です。
    private static let restartShare = 0.7
    /// 左右も替えるときの、ずれの大きさの上限です。
    private static let switchShare = 0.9
    /// 揺れをならすときの、コマの間隔の下限です。同じ時刻のコマが続いても、0で割らないようにします。単位は秒です。
    private static let shortestInterval = 1e-3
    /// つまんだとみなす、指の先の間隔の上限です。骨組みの長さ（mm）で表します。
    ///
    /// 指の太さと、奥行きの求めにくさのため、つまんでいても、間隔は約20 mmになります。離したとみなす間隔とともに、手の3Dモデルを動かした映像で決めました。
    private static let pinchGap = 30.0
    /// 離したとみなす、指の先の間隔の下限です。細かく切り替わらないように、つまみ始めより広くします。
    private static let releaseGap = 36.0

    /// 揺れをならした、カメラから見た置かれ方です。
    private(set) var placement: HandPlacement
    /// 左右の見当を足し合わせたものです。左手らしければ正です。
    private(set) var leftness: Double
    /// 最後に見えた時刻です。
    private(set) var time: TimeInterval
    /// 親指と人差し指でつまんでいるかどうかです。
    private(set) var isPinching = false
    private var smoother = HandSmoother()

    /// 新しく見つけた手を追い始めます。手とみなせなければ `nil` です。
    init?(_ sighting: HandFinder.Sighting, scale: Double, at time: TimeInterval) {
        let fits = HandFits(sighting.sight, scale: scale)
        // 追っている間は、手のひらを見せることもあるため、甲が見えるかどうかは、見え始めだけに使います。
        leftness = fits.backLeftness + fits.leftness(of: sighting)
        let fit = leftness > 0 ? fits.left : fits.right
        guard fit.cost < Self.limit else { return nil }
        (placement, self.time) = (fit.placement, time)
        judgePinch()
    }

    /// 頭が動いた分だけ、カメラから見た場所と向きを直します。
    mutating func turn(from last: CameraSight, to sight: CameraSight) {
        placement.position = sight.seen(at: last.place(at: placement.position))
        placement.orientation = (sight.rotation.inverse * last.rotation * placement.orientation).normalized
    }

    /// 次のコマに写った同じ手に合わせます。
    mutating func follow(_ sighting: HandFinder.Sighting, at time: TimeInterval) {
        let fit = HandFitter(sight: sighting.sight).fitted(from: placement, steps: HandFitter.quickSteps)
        // 左右がはっきりしないか、映像からの判定と食い違うか、うまく合わないときは、最初から探し直します。
        if abs(leftness) < Self.certainty || sighting.isLeft == !placement.isLeft || fit.cost >= Self.doubt {
            let fits = HandFits(sighting.sight, scale: placement.scale)
            leftness = min(max(leftness + fits.leftness(of: sighting), -Self.certainty), Self.certainty)
            let best = leftness > 0 ? fits.left : fits.right
            // 左右の見当が反対へ変わっても、反対の手のほうがよく合うまでは、替えません。
            let share = best.placement.isLeft == placement.isLeft ? Self.restartShare : Self.switchShare
            if best.cost < share * fit.cost { return restart(from: best, at: time) }
        }
        guard fit.cost < Self.limit else { return }
        placement = smoother.smoothed(placement, toward: fit.placement, after: max(time - self.time, Self.shortestInterval))
        self.time = time
        judgePinch()
    }

    /// 前の置かれ方とは、つなげずに替えます。手とみなせなければ、替えません。
    private mutating func restart(from fit: HandFitter.Fit, at time: TimeInterval) {
        guard fit.cost < Self.limit else { return }
        (placement, self.time, smoother) = (fit.placement, time, HandSmoother())
        judgePinch()
    }

    /// 指の先の間隔から、つまんでいるかどうかを決めます。
    private mutating func judgePinch() {
        let joints = placement.joints
        let gap = simd_distance(joints[HandJoint.thumbTip.index].position, joints[HandJoint.indexTip.index].position)
        isPinching = gap / placement.scale < (isPinching ? Self.releaseGap : Self.pinchGap)
    }

    /// 中指の付け根が見える方向の差です。
    func gap(to sighting: HandFinder.Sighting) -> Double {
        let place = placement.joints[HandJoint.middleProximal.index].position
        return simd_distance(HandPlacement.direction(toward: place), sighting.middle)
    }
}

/// 左手と右手の骨組みを、それぞれ重ねたものです。
private struct HandFits {
    /// 左右の見当の重みです。手の3Dモデルを描いた映像と、手の写真で決めました。
    private enum Weight {
        /// 甲が見えることです。
        static let back = 1.4
        /// 映像からの判定です。判定は右手に偏るため、「左手」のほうを重く数えます。
        static let guess = (left: 2.0, right: 0.5)
        /// 回した映像からの「左手」の判定です。偏り方が変わるため、軽く数えます。
        static let turnedLeft = 0.5
        /// 骨組みを重ねたときの、ずれの差です。
        static let cost = 0.1
        /// ずれの差だけで決める見当の、大きさの上限です。
        static let costLimit = 1.5
        /// 指の傾きです。
        static let lean = 3.0
    }

    var left: HandFitter.Fit
    var right: HandFitter.Fit

    /// 前のコマの結果を使わずに、両方を重ねます。
    init(_ sight: HandSight, scale: Double) {
        let fitter = HandFitter(sight: sight)
        (left, right) = (fitter.fitted(isLeft: true, scale: scale), fitter.fitted(isLeft: false, scale: scale))
    }

    /// 甲が見えているとしたときの、左右の見当です。自分の手は、甲から見え始めることが多くなります。
    var backLeftness: Double {
        Weight.back * ((left.placement.showsBack ? 1 : 0) - (right.placement.showsBack ? 1 : 0))
    }

    /// 1コマから分かる、左右の見当です。左手らしければ正です。
    func leftness(of sighting: HandFinder.Sighting) -> Double {
        var leftness = sighting.isLeft.map { isLeft in
            isLeft ? (sighting.isTurned ? Weight.turnedLeft : Weight.guess.left) : -Weight.guess.right
        } ?? 0
        leftness += min(max((right.cost - left.cost) * Weight.cost, -Weight.costLimit), Weight.costLimit)
        // 左手の指は右へ、右手の指は左へ傾いて見えることが多くなります。
        let palm = sighting.middle - sighting.sight.direction(of: .wrist)
        let length = simd_length(palm)
        return length > 0 ? leftness + Weight.lean * palm.x / length : leftness
    }
}

private extension HandFinder.Sighting {
    /// 利用者の手とみなす、関節の確からしさの平均の下限です。風景を手とまちがえたときは0.28以下、描いた手では99%が0.48以上でした。
    static let leastConfidence = 0.3
    /// 利用者の手とみなす、見える大きさの下限です。甲や手のひらが正面を向いた手では、約1.4 m先にあたります。どの向きに傾けても、75 cm先までの手は、これより大きく見えます。
    static let leastSize = 0.06
    /// 同じ手とみなす、関節の見える方向の差の平均の上限です。手のひらの見える長さに対する割合です。
    static let largestGap = 0.3

    /// 中指の付け根が見える方向です。
    var middle: SIMD2<Double> { sight.direction(of: .middleProximal) }

    /// 利用者の手とみなせるほど、関節の確からしさがあり、大きく見えるかどうかです。
    var isUsable: Bool {
        sight.confidences.reduce(0, +) >= Self.leastConfidence * Double(sight.confidences.count) && sight.size > Self.leastSize
    }

    /// 同じ手とみなせるほど、関節の見える方向が重なっているかどうかです。
    func isSame(as other: HandFinder.Sighting) -> Bool {
        let gaps = sight.directions.indices.filter { sight.confidences[$0] > 0 && other.sight.confidences[$0] > 0 }
            .map { simd_distance(sight.directions[$0], other.sight.directions[$0]) }
        let size = simd_distance(middle, sight.direction(of: .wrist))
        return gaps.reduce(0, +) < Self.largestGap * size * Double(gaps.count)
    }
}
