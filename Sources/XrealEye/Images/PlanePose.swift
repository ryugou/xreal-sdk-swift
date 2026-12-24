import simd

/// カメラから見た、平らな画像の場所と向きです。
///
/// 座標は、右がX、下がY、奥がZです。画像の中の位置は、中心を原点とし、右と下へ向かう長さで表します。単位はmです。
struct PlanePose: Sendable {
    /// 見える方向が決まる、奥行きの下限です。単位はmです。
    private static let leastDepth = 1e-6
    /// 模様が見える、いちばん近い奥行きです。単位はmです。
    private static let nearest = 0.01
    /// 模様が見える、傾きの上限です。75度の余弦です。これより大きく傾くと、つぶれて見分けられません。
    private static let steepest = 0.26

    /// 画像の中心の場所です。
    var position: SIMD3<Double>
    var orientation: simd_quatd

    /// 画像の中の位置が見える方向です。前へ1進む間に、右と下へ進む長さで表します。カメラの後ろなら `nil` です。
    func direction(of point: SIMD2<Double>) -> SIMD2<Double>? {
        let place = position + orientation.act(SIMD3(point, 0))
        return place.z > Self.leastDepth ? [place.x / place.z, place.y / place.z] : nil
    }

    /// 見えている形がほとんど変わらない、もう1つの傾きにしたものです。
    ///
    /// 遠くにある平らなものは、手前に傾いているのか、奥に傾いているのかを見分けにくくなります。
    var mirrored: PlanePose {
        let sight = simd_quatd(angle: .pi, axis: simd_normalize(position))
        return PlanePose(
            position: position, orientation: (sight * orientation * simd_quatd(angle: .pi, axis: [0, 0, 1])).normalized)
    }

    /// 模様が見える場所と向きかどうかです。
    var isVisible: Bool {
        position.z > Self.nearest && simd_dot(orientation.act([0, 0, 1]), simd_normalize(position)) > Self.steepest
    }

    mutating func move(by change: PlaneStep.Change) {
        position += change.shift
        orientation = (simd_quatd(rotationVector: change.turn) * orientation).normalized
    }

    /// 場所と向きを少し変えたときに、画像の中の位置が見える方向が、どう変わるかです。カメラの後ろなら `nil` です。
    func motion(of point: SIMD2<Double>) -> PlaneMotion? {
        guard let direction = direction(of: point) else { return nil }
        let arm = orientation.act(SIMD3(point, 0))
        let depth = position.z + arm.z
        let (horizontal, vertical) = (SIMD3(1, 0, -direction.x) / depth, SIMD3(0, 1, -direction.y) / depth)
        return PlaneMotion(
            direction: direction, turns: simd_double2x3(simd_cross(arm, horizontal), simd_cross(arm, vertical)),
            shifts: simd_double2x3(horizontal, vertical))
    }
}

/// 場所と向きを少し変えたときの、2つの値の変わり方です。
struct PlaneMotion {
    var direction: SIMD2<Double>
    /// 画像の中心を通る軸で回す量（ラジアン）あたりの変化です。1つの列が1つの値です。
    var turns: simd_double2x3
    /// ずらす量（m）あたりの変化です。1つの列が1つの値です。
    var shifts: simd_double2x3

    /// 2つの値を、行列を掛けた別の2つの値に直したときの変わり方です。
    func converted(by matrix: simd_double2x2) -> PlaneMotion {
        PlaneMotion(direction: direction, turns: turns * matrix.transpose, shifts: shifts * matrix.transpose)
    }
}

/// 誤差がいちばん小さくなる、場所と向きの変え方を求めます。
///
/// 値が、回す量とずらす量に比例して変わるとみなします。
struct PlaneStep {
    /// 場所と向きの変え方です。
    struct Change {
        /// 回す軸の方向に、角度（ラジアン）を長さとして表したものです。
        var turn: SIMD3<Double>
        /// ずらす量（m）です。
        var shift: SIMD3<Double>
    }

    private var turns = simd_double3x3()
    private var mixed = simd_double3x3()
    private var shifts = simd_double3x3()
    private var turnGoal = SIMD3<Double>.zero
    private var shiftGoal = SIMD3<Double>.zero

    /// 2つの値の組を加えます。
    ///
    /// - Parameters:
    ///   - motion: 値の変わり方です。
    ///   - weight: 値の確かさです。確かな向きほど大きくします。
    ///   - goal: 値に足したい量に、`weight` を掛けたものです。
    mutating func add(_ motion: PlaneMotion, weight: simd_double2x2, goal: SIMD2<Double>) {
        turns += motion.turns * weight * motion.turns.transpose
        mixed += motion.turns * weight * motion.shifts.transpose
        shifts += motion.shifts * weight * motion.shifts.transpose
        turnGoal += motion.turns * goal
        shiftGoal += motion.shifts * goal
    }

    /// 誤差がいちばん小さくなる変え方です。値が足りなくて決まらなければ `nil` です。
    ///
    /// - Parameter damping: 大きく動かしすぎないように抑える強さです。
    func change(damping: Double) -> Change? {
        func damped(_ matrix: simd_double3x3) -> simd_double3x3 {
            matrix + simd_double3x3(diagonal: SIMD3(matrix[0][0], matrix[1][1], matrix[2][2]) * damping)
        }
        let shiftInverse = damped(shifts).inverse
        let left = damped(turns) - mixed * shiftInverse * mixed.transpose
        let turn = left.inverse * (turnGoal - mixed * (shiftInverse * shiftGoal))
        let shift = shiftInverse * (shiftGoal - mixed.transpose * turn)
        return (simd_length_squared(turn) + simd_length_squared(shift)).isFinite ? Change(turn: turn, shift: shift) : nil
    }
}

/// 画像の中の位置と、それが見えた方向の組です。
struct PlanePoint: Sendable {
    var place: SIMD2<Double>
    var direction: SIMD2<Double>
}

extension PlanePose {
    /// 外れているとみなす差を小さくするまでに、直す回数です。
    private static let stepsPerTolerance = 4
    /// 直すときに、大きく動かしすぎないように抑える強さです。
    private static let damping = 1e-3

    /// 組がなるべく合うように、場所と向きを直します。大きく外れた組は使いません。
    ///
    /// - Parameters:
    ///   - points: 画像の中の位置と、見えた方向の組です。
    ///   - tolerances: 外れているとみなす、方向の差です。順に小さくします。
    func fitted(to points: [PlanePoint], tolerances: [Double]) -> PlanePose? {
        var pose = self
        for tolerance in tolerances {
            for _ in 0..<Self.stepsPerTolerance {
                var step = PlaneStep()
                for point in points {
                    guard let motion = pose.motion(of: point.place) else { return nil }
                    let error = point.direction - motion.direction
                    let share = simd_length_squared(error) / (tolerance * tolerance)
                    guard share < 1 else { continue }
                    let weight = (1 - share) * (1 - share)
                    step.add(motion, weight: simd_double2x2(diagonal: [weight, weight]), goal: error * weight)
                }
                guard let change = step.change(damping: Self.damping) else { return nil }
                pose.move(by: change)
            }
        }
        return pose.isVisible ? pose : nil
    }

    /// 見えた方向の差が、この大きさより小さい組です。
    func agreeing(with points: [PlanePoint], tolerance: Double) -> [PlanePoint] {
        points.filter { point in
            direction(of: point.place).map { simd_distance($0, point.direction) < tolerance } ?? false
        }
    }
}

extension PlanePose {
    /// 右と下と奥へ向かう座標と、右と上と手前へ向かう座標を、互いに直す回転です。
    private static let flip = simd_quatd(angle: .pi, axis: [1, 0, 0])

    /// 正面を基準にした場所と向きを、この視点から見たものに直します。
    init(position: SIMD3<Float>, orientation: simd_quatf, from viewpoint: GlassesViewpoint, for head: HeadPose) {
        let (origin, sight) = Self.sight(of: viewpoint, for: head)
        self.init(
            position: sight.inverse.act(SIMD3(position) - origin),
            orientation: sight.inverse * simd_quatd(orientation) * Self.flip)
    }

    /// 正面を基準にした場所と向きです。
    ///
    /// - Parameters:
    ///   - viewpoint: 見ていたカメラです。
    ///   - head: 見たときの頭の姿勢です。
    func placed(from viewpoint: GlassesViewpoint, for head: HeadPose) -> (position: SIMD3<Float>, orientation: simd_quatf) {
        let (origin, sight) = Self.sight(of: viewpoint, for: head)
        let turned = (sight * orientation * Self.flip.inverse).normalized
        return (SIMD3(origin + sight.act(position)), simd_quatf(turned))
    }

    /// 視点の場所と、視点の座標を正面の座標に直す回転です。
    private static func sight(of viewpoint: GlassesViewpoint, for head: HeadPose) -> (SIMD3<Double>, simd_quatd) {
        (SIMD3(head.orientation.act(viewpoint.position)), simd_quatd(viewpoint.facing(head)) * flip)
    }
}
