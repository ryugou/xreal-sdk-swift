import simd

/// 追い方と正面を合わせて、利用側に渡す姿勢を決めます。
struct HeadPoseModel {
    /// 揺れを抑えるときに、頭を追いかける速さ（秒）です。長いほど、ゆっくりした揺れまで抑えます。
    private static let followingTime = 1.0
    /// 頭からこの角度（rad）離れると、追いかける速さを2倍にします。離れるほど速く追い、画面の外へ外れないようにします。
    private static let softAngle = 0.035

    /// 切り替えると、描いたものは頭の正面から付いて動き始めます。
    var mode: HeadTrackingMode {
        didSet { if mode != oldValue { follower = filter.orientation } }
    }
    private var filter = HeadOrientationFilter()
    /// 正面とする向きです。
    private var front = simd_quatd.identity
    /// 揺れを抑えるときに、ゆっくり頭を追いかける向きです。
    private var follower: simd_quatd?
    private var history = HeadHistory()

    init(mode: HeadTrackingMode) {
        self.mode = mode
    }

    /// 向きを求められていれば `true` です。
    var hasPose: Bool { filter.orientation != nil }

    mutating func update(_ sample: MotionSample) {
        let step = filter.update(sample)
        guard let head = filter.orientation else { return }
        if mode == .stabilizedZeroDoF {
            let current = follower ?? head
            let behind = (current.inverse * head).shortestAngle / Self.softAngle
            follower = simd_slerp(current, head, min(step / Self.followingTime * (1 + behind * behind), 1))
        }
        history.record(head: head, follower: mode == .stabilizedZeroDoF ? follower : nil, at: sample.timestamp)
    }

    /// いま向いている方を正面にします。水平を保つときは、左右の向きだけを合わせます。
    mutating func recenter(keepsHorizon: Bool) {
        guard let head = filter.orientation else { return }
        front = keepsHorizon ? simd_quatd(heading: head.heading) : head
        follower = head
    }

    /// 接続が途切れました。次の値から、最後の左右の向きの続きとして追います。
    mutating func interrupt() {
        filter.interrupt()
    }

    /// 向きと正面を忘れます。次の値のときに向いている方が正面になります。
    mutating func reset() {
        filter.reset()
        front = .identity
        follower = nil
        history = HeadHistory()
    }

    /// 最新の値から `interval` 秒後の姿勢です。
    func pose(after interval: Double) -> HeadPose? {
        filter.orientation(after: interval).map { pose(head: $0, follower: follower) }
    }

    /// メガネの時計の時刻での姿勢です。記録が残っていない時刻と、先すぎる時刻には `nil` を返します。
    func pose(at timestamp: UInt64) -> HeadPose? {
        guard let latest = history.latest else { return nil }
        if timestamp <= latest { return history.orientation(at: timestamp).map { pose(head: $0.head, follower: $0.follower) } }
        let ahead = Double(timestamp - latest) / 1e9
        return ahead <= HeadTracker.longestPrediction ? pose(after: ahead) : nil
    }

    private func pose(head: simd_quatd, follower: simd_quatd?) -> HeadPose {
        let relative = switch mode {
        case .threeDoF: front.inverse * head
        case .stabilizedZeroDoF: (follower ?? head).inverse * head
        case .zeroDoF: simd_quatd.identity
        }
        return HeadPose(orientation: simd_quatf(relative))
    }
}

extension simd_quatd {
    /// 近い方に回ったときの角度（rad）です。
    var shortestAngle: Double { 2 * asin(min(simd_length(imag), 1)) }

    init(_ value: simd_quatf) {
        self.init(vector: SIMD4<Double>(value.vector))
    }
}

extension simd_quatf {
    init(_ value: simd_quatd) {
        self.init(vector: SIMD4<Float>(value.vector))
    }
}
