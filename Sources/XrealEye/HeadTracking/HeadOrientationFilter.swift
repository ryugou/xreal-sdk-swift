import simd

/// 角速度と加速度から、頭の向きを求めます。向きは、頭の座標から、重力の反対を上（Y）とする座標への回転です。
///
/// 角速度を足し合わせて向きを求め、前後と左右の傾きは重力に合わせます。左右の向きには基準がないため、時間とともに少しずつずれます。
struct HeadOrientationFilter {
    /// 重力の加速度です。単位はm/s²です。
    static let gravity = 9.81
    /// 加速度の大きさが重力からこれ以上外れたら、動きによる加速度とみなし、傾きの基準に使いません。単位はm/s²です。
    private static let gravityTolerance = 1.5
    /// 傾きを重力に合わせる速さ（秒）です。短いほど動きの加速度に引かれ、長いほど角速度のずれが傾きに残ります。
    private static let levelingTime = 3.0
    /// 時刻がこれより大きく飛んだら、間の動きは分からないものとして傾きを求め直します。単位は秒です。
    private static let longestStep = 0.1

    /// まだ求められていなければ `nil` です。
    private(set) var orientation: simd_quatd?
    /// 最新の角速度です。ずれは除いてあります。
    private var angularVelocity = SIMD3<Double>.zero
    private var bias = GyroBias()
    private var previous: UInt64?
    /// 傾きを求め直してからの時間（秒）です。
    private var elapsed = 0.0

    /// 値を1つ反映し、向きを進めた時間（秒）を返します。傾きを求め直したときと、使わなかったときは0です。
    @discardableResult
    mutating func update(_ sample: MotionSample) -> Double {
        guard let orientation, let previous else { return level(sample) }
        let step = Double(Int64(bitPattern: sample.timestamp &- previous)) / 1e9
        guard abs(step) <= Self.longestStep else { return level(sample) }
        // 同じ時刻の値と、順番が前後した値は使いません。
        guard step > 0 else { return 0 }
        self.previous = sample.timestamp
        bias.observe(sample.angularVelocity, step: step)
        angularVelocity = sample.angularVelocity - bias.value
        elapsed += step
        let correction = Self.tiltError(of: orientation, sample.acceleration) * (step / min(elapsed, Self.levelingTime))
        self.orientation = (orientation * simd_quatd(rotationVector: angularVelocity * step + correction)).normalized
        return step
    }

    /// 接続が途切れました。次の値から続けます。左右の向きは最後の向きを使い、傾きは求め直します。
    mutating func interrupt() {
        previous = nil
    }

    /// 向きを忘れます。角速度のずれは、同じセンサーなら変わらないため残します。
    mutating func reset() {
        interrupt()
        orientation = nil
    }

    /// 同じ速さで回り続けるとしたときの、`interval` 秒後の向きです。
    func orientation(after interval: Double) -> simd_quatd? {
        orientation.map { $0 * simd_quatd(rotationVector: angularVelocity * interval) }
    }

    /// 傾きを加速度から求めます。左右の向きは変えません。動きによる加速度が大きいときは、次の値を待ちます。
    private mutating func level(_ sample: MotionSample) -> Double {
        guard abs(simd_length(sample.acceleration) - Self.gravity) < Self.gravityTolerance else { return 0 }
        let heading = orientation?.heading ?? 0
        let tilt = simd_quatd(from: simd_normalize(sample.acceleration), to: [0, 1, 0])
        orientation = simd_quatd(heading: heading - tilt.heading) * tilt
        angularVelocity = sample.angularVelocity - bias.value
        previous = sample.timestamp
        elapsed = 0
        bias.discardWindow()
        return 0
    }

    /// 求めた上の向きを、測った上の向きに近づける回転です。頭の座標の回転ベクトルで、動きによる加速度が大きいほど小さくします。
    private static func tiltError(of orientation: simd_quatd, _ acceleration: SIMD3<Double>) -> SIMD3<Double> {
        let magnitude = simd_length(acceleration)
        let weight = 1 - abs(magnitude - gravity) / gravityTolerance
        guard weight > 0 else { return .zero }
        return simd_cross(acceleration / magnitude, orientation.inverse.act([0, 1, 0])) * weight
    }
}

extension simd_quatd {
    static let identity = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    /// 軸が決まる、回す角度（rad）の下限です。
    static let leastAngle = 1e-12
    /// 顔の方角が決まる、上下の向きの上限です。顔の方向の正弦で表した、約82度です。
    private static let steepest = 0.99

    /// 向きを軸、長さを角度（rad）とする回転です。
    init(rotationVector: SIMD3<Double>) {
        let angle = simd_length(rotationVector)
        self = angle > Self.leastAngle ? simd_quatd(angle: angle, axis: rotationVector / angle) : .identity
    }

    /// 上から見て左に回る角度（rad）だけ、左右に向ける回転です。
    init(heading: Double) {
        self.init(angle: heading, axis: [0, 1, 0])
    }

    /// 顔が向いている方角（rad）です。上から見て左回りが正です。
    var heading: Double {
        let forward = act([0, 0, -1])
        // 真上や真下を向くと顔の方角が決まらないため、頭頂の方角で代わりをします。
        let level = abs(forward.y) < Self.steepest ? forward : act([0, forward.y > 0 ? -1 : 1, 0])
        return atan2(-level.x, -level.z)
    }
}
