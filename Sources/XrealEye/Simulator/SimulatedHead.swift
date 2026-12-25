import simd

/// 模擬の頭です。向ける先を変えると、人の頭のように滑らかに回り、1Sのセンサーと同じ値を出します。
struct SimulatedHead: Sendable {
    /// 値を出す間隔です。1Sと同じ1 msで、単位はナノ秒です。
    static let interval: UInt64 = 1_000_000
    private static let step = Double(interval) / 1e9
    /// 向き直る速さを決める時間（秒）です。残りの角度は、この5倍の時間で約4%になります。
    private static let turningTime = 0.05
    /// 回る速さの上限（rad/s）です。
    private static let fastestTurn = 8.0

    /// 向ける先です。
    var target = simd_quatd.identity
    /// いまの向きです。頭の座標から、上をYとする座標への回転です。
    var orientation = simd_quatd.identity
    /// メガネの時計の時刻です。単位はナノ秒です。
    var timestamp: UInt64 = 1_000_000_000
    private var angularVelocity = SIMD3<Double>.zero

    /// 回さずに、向ける先をすぐに向きます。
    mutating func settle() {
        orientation = target
        angularVelocity = .zero
    }

    /// 向ける先へ1 ms回し、センサーの値を返します。
    mutating func turnTowardTarget() -> MotionSample {
        // 行き過ぎずに止まる、ばねの動きです。
        let pull = (orientation.inverse * target).rotationVector / Self.turningTime - 2 * angularVelocity
        angularVelocity += pull / Self.turningTime * Self.step
        let speed = simd_length(angularVelocity)
        if speed > Self.fastestTurn { angularVelocity *= Self.fastestTurn / speed }
        return turn(angularVelocity)
    }

    /// 頭の座標の角速度で1 ms回し、センサーの値を返します。
    mutating func turn(_ angularVelocity: SIMD3<Double>) -> MotionSample {
        timestamp += Self.interval
        orientation = (orientation * simd_quatd(rotationVector: angularVelocity * Self.step)).normalized
        return MotionSample(
            timestamp: timestamp, angularVelocity: angularVelocity,
            acceleration: orientation.inverse.act([0, HeadOrientationFilter.gravity, 0]))
    }
}

/// 過ぎた時間を、``SimulatedHead`` が出す値の数に直します。時刻の単位はナノ秒です。
struct SimulatedClock: Sendable {
    /// これより遅れたら、間の動きは省きます。アプリが止まっていた間の分を、まとめて送らないようにします。
    private static let longestDelay: UInt64 = 100_000_000
    /// 値を出し終えた時刻です。
    private var finishedAt: UInt64 = 0

    /// 前に呼んでから過ぎた分の、値の数です。最初に呼んだときと、長く止まっていた後は0です。
    mutating func samples(until time: UInt64) -> Int {
        if time - finishedAt > Self.longestDelay { finishedAt = time }
        let count = (time - finishedAt) / SimulatedHead.interval
        finishedAt += count * SimulatedHead.interval
        return Int(count)
    }
}

extension simd_quatd {
    /// 近い方に回る、回転ベクトルです。向きが軸、長さが角度（rad）です。
    fileprivate var rotationVector: SIMD3<Double> {
        let sine = simd_length(imag)
        guard sine > Self.leastAngle else { return .zero }
        return imag / sine * (real < 0 ? -shortestAngle : shortestAngle)
    }
}
