import Foundation
import simd
import Testing
@testable import XrealEye

/// 映像に写った関節から、手の場所と形を求め、追えることを確かめます。
///
/// 計算が続くため、ほかの試験を待たせないように、1つずつ動かします。
@Suite(.serialized) struct HandFinderTests {
    /// 位置と向きの計算の誤りに気づけるように、傾けて取り付けたカメラです。
    private static let camera = PosterCamera.small.viewpoint

    private static func finder(handLength: Double = 0.178) -> HandFinder {
        HandFinder(camera: camera, handLength: handLength)
    }

    private static func turn(_ angle: Float, _ axis: SIMD3<Float>) -> simd_quatf {
        simd_quatf(angle: angle * .pi / 180, axis: simd_normalize(axis))
    }

    /// 求めた関節の場所の、置いた場所からのずれのうち、いちばん大きいものです。単位はmです。
    private static func shift(_ found: TrackedHand, _ hand: SyntheticHand) -> Float {
        HandJoint.allCases.map { simd_distance(found.position(of: $0), hand.position(of: $0)) }.max()!
    }

    /// 両手とも、置いた場所に見つけたことを確かめます。
    private static func check(
        _ hands: TrackedHands, _ left: SyntheticHand, _ right: SyntheticHand, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        #expect(shift(try #require(hands.left, sourceLocation: sourceLocation), left) < 0.012, sourceLocation: sourceLocation)
        #expect(shift(try #require(hands.right, sourceLocation: sourceLocation), right) < 0.012, sourceLocation: sourceLocation)
    }

    /// 左右を正しく判定できた、1コマに写った手です。
    private static func sightings(_ hands: SyntheticHand..., for head: HeadPose = .front) -> [HandFinder.Sighting] { sightings(hands, for: head) }

    private static func sightings(_ hands: [SyntheticHand], for head: HeadPose = .front) -> [HandFinder.Sighting] {
        hands.map { $0.sighting(from: camera, for: head, guess: $0.isLeft) }
    }

    private static let hands = [
        SyntheticHand(),
        SyntheticHand(isLeft: true, wrist: [-0.15, -0.12, -0.4], shape: .open),
        SyntheticHand(wrist: [0.05, -0.05, -0.3], orientation: turn(-40, [1, 0, 0]) * SyntheticHand.raised, shape: .pinching),
        SyntheticHand(isLeft: true, wrist: [-0.05, 0, -0.45], orientation: turn(30, [0, 1, 0]) * SyntheticHand.raised, shape: .pointing),
        // 手のひらを見せる手です。
        SyntheticHand(wrist: [0.1, -0.1, -0.4], orientation: turn(180, [0, 1, 0]) * SyntheticHand.raised, shape: .open),
        SyntheticHand(isLeft: true, wrist: [0, -0.1, -0.35], orientation: turn(35, [0, 0, 1]) * SyntheticHand.raised),
    ]

    @Test(arguments: hands) func 手の場所と向きと形が分かる(hand: SyntheticHand) throws {
        var finder = Self.finder()
        // 手のひらを見せる手は、1コマだけでは、反対の手と見分けられないことがあります。
        for step in 0..<3 { _ = finder.find(Self.sightings(hand), for: .front, at: Double(step) / 30) }
        let hands = finder.find(Self.sightings(hand), for: .front, at: 0.1)
        #expect((hand.isLeft ? hands.right : hands.left) == nil)
        let found = try #require(hand.isLeft ? hands.left : hands.right)
        // 奥や手前へ曲げた指の先は、1台のカメラでは分かりにくいため、力を抜いた形へ寄ります。
        #expect(Self.shift(found, hand) < 0.03)
        #expect(simd_distance(found.position(of: .wrist), hand.wrist) < 0.006)
        #expect(found.orientation(of: .palm).angle(to: hand.orientation) < 4)
        #expect(found.isPinching == (hand.shape.angles == SyntheticHand.Shape.pinching.angles))
    }

    @Test func 伝えた手の長さの分だけ遠くにあるとみなす() throws {
        let hand = SyntheticHand()
        var (same, longer) = (Self.finder(), Self.finder(handLength: 0.178 * 1.1))
        let hands = [same.find(Self.sightings(hand), for: .front, at: 0), longer.find(Self.sightings(hand), for: .front, at: 0)]
        // 距離は、目の間ではなく、カメラから測ります。
        let distances = try hands.map { simd_distance(try #require($0.right).position(of: .palm), Self.camera.position) }
        #expect(abs(distances[1] / distances[0] - 1.1) < 0.002)
    }

    @Test func 頭を動かしても手の場所は変わらない() throws {
        var finder = Self.finder()
        let hand = SyntheticHand()
        for step in 0..<20 {
            let head = HeadPose.turned(left: Float(step), up: -Float(step) / 2, tilted: Float(step))
            let hands = finder.find(Self.sightings(hand, for: head), for: head, at: Double(step) / 30)
            #expect(Self.shift(try #require(hands.right), hand) < 0.012)
        }
        // 見えない間も、頭が動いた分を直します。
        let head = HeadPose.turned(left: 60, up: -20)
        let hands = finder.find([], for: head, at: 0.8)
        #expect(Self.shift(try #require(hands.right), hand) < 0.012)
    }

    @Test func 見えなくなった手は少しの間だけ知らせ続ける() {
        var finder = Self.finder()
        let seen = Self.sightings(SyntheticHand())
        #expect(finder.find([], for: .front, at: 10).right == nil)
        #expect(finder.find(seen, for: .front, at: 10.1).right != nil)
        #expect(finder.find([], for: .front, at: 10.39).right != nil)
        #expect(finder.find([], for: .front, at: 10.41).right == nil)
        #expect(finder.find(seen, for: .front, at: 10.5).right != nil)
        // メガネの時計が最初から数え直したら、前の場所は使いません。
        #expect(finder.find([], for: .front, at: 0.1).right == nil)
    }

    @Test func 手とみなせない見え方は使わない() throws {
        let hand = SyntheticHand()
        var random = SeededRandom(seed: 1)
        // 関節の並びを入れ替えて、手の形ではなくします。
        var scrambled = Self.sightings(hand)
        scrambled[0].sight.directions.shuffle(using: &random)
        var finder = Self.finder()
        #expect(finder.find(scrambled, for: .front, at: 0).right == nil)
        #expect(finder.find(scrambled, for: .front, at: 0.03).left == nil)
        _ = finder.find(Self.sightings(hand), for: .front, at: 0.1)
        let hands = finder.find(scrambled, for: .front, at: 0.2)
        #expect(Self.shift(try #require(hands.right), hand) < 0.012)
        #expect(finder.find(scrambled, for: .front, at: 0.41).right == nil)
        // 手のひらに返して、指の付け根を見まちがえると、前のコマの向きよりは合っても、手の形にはなりません。
        _ = finder.find(Self.sightings(hand), for: .front, at: 0.5)
        var turned = Self.sightings(SyntheticHand(orientation: Self.turn(180, [0, 1, 0]) * SyntheticHand.raised))
        let roots = [HandJoint.indexProximal, .littleProximal].map { HandSight.joints.firstIndex(of: $0)! }
        turned[0].sight.directions.swapAt(roots[0], roots[1])
        #expect(Self.shift(try #require(finder.find(turned, for: .front, at: 0.53).right), hand) < 0.012)
    }

    @Test func 急に向きが変わってもすぐに合わせ直す() throws {
        // 横へ倒した手と、手のひらに返した手です。返した手は、前のコマの向きから合わせると、甲を見せたままの置き方に落ち着きます。
        for turn in [Self.turn(-60, [0, 0, 1]), Self.turn(150, [0, 1, 0]), Self.turn(180, [0, 1, 0])] {
            var finder = Self.finder()
            var hand = SyntheticHand()
            for step in 0..<10 { _ = finder.find(Self.sightings(hand), for: .front, at: Double(step) / 30) }
            hand.orientation = turn * hand.orientation
            let hands = finder.find(Self.sightings(hand), for: .front, at: 0.34)
            #expect(try #require(hands.right).orientation(of: .palm).angle(to: hand.orientation) < 6)
        }
    }

    @Test func 腕の届かない遠くに見える手は使わない() {
        // 近くの手は、指の先を奥へ倒して短く見えるときも、横から見て細く見えるときも使います。
        for (distance, turn, isUsed) in [
            (Float(1.5), Self.turn(0, [1, 0, 0]), false), (0.75, Self.turn(0, [1, 0, 0]), true),
            (0.6, Self.turn(-85, [1, 0, 0]), true), (0.6, Self.turn(90, [0, 1, 0]), true),
        ] {
            var finder = Self.finder()
            let hand = SyntheticHand(wrist: [0.1, -0.1, -distance], orientation: turn * SyntheticHand.raised)
            let hands = finder.find(Self.sightings(hand), for: .front, at: 0)
            #expect((hands.left != nil || hands.right != nil) == isUsed)
        }
    }

    @Test func 一部の関節が映像の外にあっても分かる() throws {
        let hand = SyntheticHand(wrist: [0.08, -0.2, -0.3])
        let sightings = Self.sightings(hand)
        try #require((3...8).contains(sightings[0].sight.confidences.count { $0 == 0 }))
        var finder = Self.finder()
        let hands = finder.find(sightings, for: .front, at: 0)
        #expect(Self.shift(try #require(hands.right), hand) < 0.02)
    }
}

extension HandFinder {
    /// どの向きに回しても同じように見えるコマから、手を求めます。
    fileprivate mutating func find(_ sightings: [Sighting], for head: HeadPose, at time: TimeInterval) -> TrackedHands {
        find(for: head, at: time) { _ in sightings }
    }
}

extension HandFinder.Sighting {
    /// 関節の見える方向を、それぞれ `width` までの幅でずらします。
    fileprivate mutating func blur(by width: Double, using random: inout SeededRandom) {
        for index in sight.directions.indices {
            sight.directions[index] += SIMD2(.random(in: -width...width, using: &random), .random(in: -width...width, using: &random))
        }
    }
}

/// 映像を回して調べ直す順番と、使わない見え方を確かめます。
extension HandFinderTests {
    /// 決めた向きに回したときだけ見える手です。
    private struct Shown {
        var hand: SyntheticHand
        var turns: [HandDetector.Turn]
    }

    /// 1コマを調べて、求めた手と、調べた向きを返します。
    private static func look(_ finder: inout HandFinder, _ shown: Shown..., at time: Double) -> (hands: TrackedHands, turns: [HandDetector.Turn]) {
        var turns: [HandDetector.Turn] = []
        let hands = finder.find(for: .front, at: time) { turn in
            turns.append(turn)
            return sightings(shown.filter { $0.turns.contains(turn) }.map(\.hand))
        }
        return (hands, turns)
    }

    @Test func 追っている手が見えなければ回して調べ直し次はその向きから調べる() throws {
        var finder = Self.finder()
        var hand = SyntheticHand()
        // 見えている間は、1つの向きだけを調べます。
        for step in 0..<3 {
            #expect(Self.look(&finder, Shown(hand: hand, turns: [.none, .left, .right]), at: Double(step) / 30).turns == [.none])
        }
        for (step, (turns, looked)) in [
            ([.right], [.none, .left, .right]), ([.right], [.right]), ([.left], [.right, .none, .left]), ([], [.left, .none, .right]), ([.left], [.left]),
        ].enumerated() as EnumeratedSequence<[([HandDetector.Turn], [HandDetector.Turn])]> {
            hand.wrist.x += 0.01
            let found = Self.look(&finder, Shown(hand: hand, turns: turns), at: Double(step + 3) / 30)
            #expect(found.turns == looked)
            if !turns.isEmpty { #expect(Self.shift(try #require(found.hands.right), hand) < 0.02) }
        }
    }

    @Test func 手を追っていなければコマごとに向きを替えて探す() {
        var finder = Self.finder()
        let looks = (0..<4).map { Self.look(&finder, at: Double($0) / 30).turns }
        #expect(looks == [[.none], [.left], [.right], [.none]])
        // 右に回したときだけ見える手は、右に回す番が来たときに見つかります。
        let found = (4..<7).map { Self.look(&finder, Shown(hand: SyntheticHand(), turns: [.right]), at: Double($0) / 30) }
        #expect(found.map(\.turns) == [[.left], [.right], [.right]])
        #expect(found.map { $0.hands.right != nil } == [false, true, true])
    }

    @Test func 両手が別々の向きで見えるときもどちらも追う() throws {
        let (left, right) = SyntheticHand.pair(apart: 0.06)
        var finder = Self.finder()
        _ = Self.look(&finder, Shown(hand: left, turns: [.none]), Shown(hand: right, turns: [.none]), at: 0)
        for step in 1..<30 {
            let hands = Self.look(&finder, Shown(hand: left, turns: [.left]), Shown(hand: right, turns: [.none]), at: Double(step) / 30).hands
            try Self.check(hands, left, right)
        }
    }

    /// 回した映像の判定は、回さない映像の判定ほど当てになりません。
    @Test func 回した映像で左右を判定し続けてまちがえても替えない() {
        var (finder, random) = (Self.finder(), SeededRandom(seed: 7))
        for step in 0..<30 {
            var sighting = SyntheticHand(shape: .open).sighting(from: Self.camera, guess: true)
            sighting.isTurned = true
            sighting.blur(by: 0.003, using: &random)
            let hands = finder.find([sighting], for: .front, at: Double(step) / 30)
            #expect(hands.right != nil)
            #expect(hands.left == nil)
        }
    }

    @Test func 関節の確からしさが低い見え方は使わない() {
        for (confidence, isUsed) in [(0.25, false), (0.35, true)] {
            var (finder, seen) = (Self.finder(), Self.sightings(SyntheticHand()))
            seen[0].sight.confidences = seen[0].sight.confidences.map { _ in confidence }
            #expect((finder.find(seen, for: .front, at: 0).right != nil) == isUsed)
        }
    }
}

/// 左右の手の見分け方を確かめます。
extension HandFinderTests {
    @Test func 左手を右手と判定した映像でも左手と分かる() throws {
        let hand = SyntheticHand(isLeft: true, wrist: [-0.1, -0.1, -0.35])
        var finder = Self.finder()
        for step in 0..<10 {
            let hands = finder.find([hand.sighting(from: Self.camera, guess: false)], for: .front, at: Double(step) / 30)
            #expect(hands.left != nil)
            #expect(hands.right == nil)
        }
    }

    /// 1コマ目は、映像からの判定のほかに、手の甲が見えること、指の傾き、骨組みの合い方からも決めます。
    @Test func 見え始めた手の左右が1コマで分かる() {
        for hand in [
            SyntheticHand(orientation: Self.turn(10, [0, 0, 1]) * SyntheticHand.raised),
            SyntheticHand(isLeft: true, wrist: [-0.1, -0.1, -0.35], orientation: Self.turn(180, [0, 1, 0]) * SyntheticHand.raised),
        ] {
            var finder = Self.finder()
            // 甲を見せた右手は、「左手」と判定されても、右手と分かります。
            let hands = finder.find([hand.sighting(from: Self.camera, guess: true)], for: .front, at: 0)
            #expect((hands.left != nil) == hand.isLeft)
            #expect((hands.right != nil) == !hand.isLeft)
        }
    }

    /// 手のひらは、反対の手の甲とよく似て見えます。
    @Test(arguments: [true, false]) func 手のひらを見せて現れた手を取り違えてもすぐに直す(isLeft: Bool) throws {
        let hand = SyntheticHand(
            isLeft: isLeft, wrist: [isLeft ? -0.1 : 0.1, -0.1, -0.35], orientation: Self.turn(180, [0, 1, 0]) * SyntheticHand.raised, shape: .open)
        var finder = Self.finder()
        let found = (0..<10).map { finder.find([hand.sighting(from: Self.camera)], for: .front, at: Double($0) / 30) }
        try #require((found[0].left != nil) != isLeft)
        #expect((found[9].left != nil) == isLeft)
        #expect((found[9].right != nil) != isLeft)
    }

    @Test func 見分けた後は判定をしばらくまちがえても替えない() {
        var (finder, random) = (Self.finder(), SeededRandom(seed: 7))
        for step in 0..<25 {
            var sighting = SyntheticHand(shape: .open).sighting(from: Self.camera, guess: (15..<20).contains(step))
            // 見える方向がばらつくと、反対の手のほうがよく合うコマもあります。
            sighting.blur(by: 0.01, using: &random)
            let hands = finder.find([sighting], for: .front, at: Double(step) / 30)
            #expect(hands.right != nil)
            #expect(hands.left == nil)
        }
    }

    @Test func まちがった判定が続いて取り違えても正しい判定が続けば直す() {
        // 指を体の外側へ傾けて、手のひらを見せた左手は、右手とよく似て見えます。
        let palm = SyntheticHand(
            isLeft: true, wrist: [-0.1, -0.1, -0.35], orientation: Self.turn(30, [0, 0, 1]) * Self.turn(180, [0, 1, 0]) * SyntheticHand.raised)
        // 見える方向のばらつきが小さければ、取り違えていても、骨組みはよく合います。大きければ、左右の合い方の差が小さくなります。
        for (hand, blur, seed) in [(palm, 0.003, 7), (palm, 0.01, 7), (SyntheticHand(shape: .pinching), 0.014, 8)] as [(SyntheticHand, Double, UInt64)] {
            var (finder, sides, random): (HandFinder, [Bool], SeededRandom) = (Self.finder(), [], SeededRandom(seed: seed))
            for step in 0..<60 {
                var sighting = hand.sighting(from: Self.camera, guess: (step >= 40) == hand.isLeft)
                sighting.blur(by: blur, using: &random)
                let hands = finder.find([sighting], for: .front, at: Double(step) / 30)
                sides.append((hand.isLeft ? hands.left : hands.right) != nil)
            }
            #expect(!sides[39])
            #expect(sides[59])
        }
    }

    /// 指を体の外側へ傾けると、左右の見当は、少しずつ反対の手へ寄ります。
    @Test(arguments: [true, false]) func 見当が反対の手へ寄ってもよく合うほうの手から替えない(isLeft: Bool) {
        let hand = SyntheticHand(
            isLeft: isLeft, wrist: [isLeft ? -0.1 : 0.1, -0.1, -0.35], orientation: Self.turn(isLeft ? 30 : -30, [0, 0, 1]) * SyntheticHand.raised)
        var (finder, random) = (Self.finder(), SeededRandom(seed: 7))
        for step in 0..<50 {
            var sighting = hand.sighting(from: Self.camera, guess: (step < 5) == isLeft)
            sighting.blur(by: 0.003, using: &random)
            let hands = finder.find([sighting], for: .front, at: Double(step) / 30)
            #expect((hands.left != nil) == isLeft)
            #expect((hands.right != nil) == !isLeft)
        }
    }

    @Test func 離れたところに見えた手はもう1つの手とみなす() throws {
        let (left, right) = SyntheticHand.pair(apart: 0.12)
        var finder = Self.finder()
        for step in 0..<3 { _ = finder.find(Self.sightings(right), for: .front, at: Double(step) / 30) }
        let hands = finder.find(Self.sightings(left), for: .front, at: 0.1)
        try Self.check(hands, left, right)
    }

    @Test func 同じ側の手が2つ見えるときは確かなほうを知らせる() throws {
        let sure = SyntheticHand(wrist: [0.15, -0.1, -0.35])
        // 指を体の外側へ傾けた手です。
        let doubtful = SyntheticHand(wrist: [-0.1, -0.1, -0.35], orientation: Self.turn(-20, [0, 0, 1]) * SyntheticHand.raised)
        let seen = [sure.sighting(from: Self.camera, guess: false), doubtful.sighting(from: Self.camera)]
        for order in [seen, seen.reversed()] {
            var finder = Self.finder()
            for step in 0..<3 {
                let hands = finder.find(order, for: .front, at: Double(step) / 30)
                #expect(Self.shift(try #require(hands.right), sure) < 0.012)
            }
        }
    }

    @Test func 片方の手が見えない間ももう片方と取り違えない() throws {
        let (left, right) = SyntheticHand.pair(apart: 0.045)
        for (kept, hidden) in [(left, right), (right, left)] {
            var finder = Self.finder()
            // 後から見えた手だけが残ります。
            _ = finder.find(Self.sightings(hidden), for: .front, at: 0)
            for step in 1..<10 { _ = finder.find(Self.sightings(hidden, kept), for: .front, at: Double(step) / 30) }
            for step in 10..<16 {
                let hands = finder.find(Self.sightings(kept), for: .front, at: Double(step) / 30)
                try Self.check(hands, left, right)
            }
        }
    }

    @Test func 左右を取り違えて追っていてもしばらくすると直す() throws {
        let (left, right) = SyntheticHand.pair(apart: 0.06)
        var finder = Self.finder()
        for step in 0..<10 { _ = finder.find(Self.sightings(left, right), for: .front, at: Double(step) / 30) }
        // 見ていない間に、左右の手が入れ替わります。
        var (movedLeft, movedRight) = (left, right)
        (movedLeft.wrist, movedRight.wrist) = (right.wrist, left.wrist)
        for step in 10..<20 { _ = finder.find(Self.sightings(movedLeft, movedRight), for: .front, at: Double(step) / 30) }
        let hands = finder.find(Self.sightings(movedLeft, movedRight), for: .front, at: 0.7)
        try Self.check(hands, movedLeft, movedRight)
    }

    /// 映像からの判定は「右手」に偏るため、手のひらを見せた左手は、右手と判定され続けることがあります。
    @Test func 手のひらを返しても同じ手とみなす() throws {
        var finder = Self.finder()
        var hand = SyntheticHand(isLeft: true, wrist: [-0.1, -0.1, -0.4])
        for step in 0..<75 {
            // 1秒見せた後に、1秒で手のひらに返します。
            hand.orientation = Self.turn(-6 * Float(min(max(step - 30, 0), 30)), [0, 1, 0]) * SyntheticHand.raised
            let hands = finder.find([hand.sighting(from: Self.camera, guess: false)], for: .front, at: Double(step) / 30)
            #expect(hands.right == nil)
            #expect(try #require(hands.left).orientation(of: .palm).angle(to: hand.orientation) < 6)
        }
    }

    /// 両手が近いと、映像の中で、同じ手が2つ見つかることがあります。
    @Test func 同じ手が2つ見つかっても1つと数える() throws {
        let (left, right) = SyntheticHand.pair(apart: 0.06)
        var random = SeededRandom(seed: 3)
        var (one, both) = (Self.finder(), Self.finder())
        for step in 0..<6 {
            var again = right.sighting(from: Self.camera, guess: true)
            again.blur(by: 0.01, using: &random)
            let (alone, pair) = (Self.sightings(right) + [again], Self.sightings(right) + [again] + Self.sightings(left))
            #expect(one.find(alone, for: .front, at: Double(step) / 30).left == nil)
            let hands = both.find(pair, for: .front, at: Double(step) / 30)
            try Self.check(hands, left, right)
        }
    }

    @Test func 三つ目の手は使わない() throws {
        let (left, right) = SyntheticHand.pair(apart: 0.2, depth: 0.4)
        // 右手より、右手らしく見える手です。
        let seen = Self.sightings(left) + [right.sighting(from: Self.camera)] + Self.sightings(SyntheticHand(wrist: [0, 0.05, -0.45]))
        var finder = Self.finder()
        for step in 0..<3 {
            let hands = finder.find(seen, for: .front, at: Double(step) / 30)
            try Self.check(hands, left, right)
        }
    }
}

/// つまむ動きと、動きのならし方を確かめます。
extension HandFinderTests {
    @Test(arguments: [true, false]) func つまむ動きと離す動きが分かる(isLeft: Bool) throws {
        var finder = Self.finder()
        var hand = SyntheticHand(isLeft: isLeft)
        var (log, places): ([Bool], [SIMD3<Float>]) = ([], [])
        for step in 0..<90 {
            // 1秒で閉じ、1秒閉じたままにして、1秒で開きます。
            let share = min(Double(step) / 30, 3 - Double(step) / 30, 1)
            hand.shape = .relaxed.mixed(with: .pinching, share)
            let hands = finder.find(Self.sightings(hand), for: .front, at: Double(step) / 30)
            let found = try #require(isLeft ? hands.left : hands.right)
            log.append(found.isPinching)
            places.append(found.pinchPoint)
        }
        let changes = log.indices.dropFirst().filter { log[$0] != log[$0 - 1] }
        #expect(!log[0])
        #expect(changes.count == 2)
        #expect(changes.first.map { (15...32).contains($0) } == true)
        #expect(changes.last.map { (60...80).contains($0) } == true)
        // つまむ場所は、指を動かしても変わりません。閉じた指の先の近くです。
        #expect(places.allSatisfy { simd_distance($0, places[0]) < 0.01 })
        hand.shape = .pinching
        let tips = (hand.position(of: .thumbTip) + hand.position(of: .indexTip)) / 2
        #expect(simd_distance(places[45], tips) < 0.008)
    }

    /// 細かく切り替わらないように、離したとみなす間隔は、つまみ始めより広くします。
    @Test func 少し離しただけではつまんだままとみなす() throws {
        var finder = Self.finder()
        var (hand, step) = (SyntheticHand(), 0)
        /// 指を閉じる割合を決めて、10コマ見せます。
        func isPinching(_ share: Double) throws -> Bool {
            hand.shape = .relaxed.mixed(with: .pinching, share)
            for _ in 0..<9 {
                _ = finder.find(Self.sightings(hand), for: .front, at: Double(step) / 30)
                step += 1
            }
            defer { step += 1 }
            return try #require(finder.find(Self.sightings(hand), for: .front, at: Double(step) / 30).right).isPinching
        }
        // 0.6では、指の先の間隔が約32 mmです。
        #expect(try [0.6, 1, 0.6, 0.4].map(isPinching) == [false, true, true, false])
    }

    @Test func 小さい手の開いた指をつまんだとみなさない() throws {
        let hand = SyntheticHand(shape: .relaxed.mixed(with: .pinching, 0.4), length: 0.12)
        var finder = Self.finder(handLength: 0.12)
        let hands = finder.find(Self.sightings(hand), for: .front, at: 0)
        // 間隔は約27 mmでも、手の大きさに比べると、開いています。
        #expect(simd_distance(hand.position(of: .thumbTip), hand.position(of: .indexTip)) < 0.028)
        #expect(!(try #require(hands.right).isPinching))
    }

    @Test func 止まった手の揺れを抑え速い動きには遅れない() throws {
        var (finder, random) = (Self.finder(), SeededRandom(seed: 5))
        var hand = SyntheticHand(wrist: [-0.1, -0.1, -0.4])
        var (still, late): ([SIMD3<Float>], [Float]) = ([], [])
        for step in 0..<90 {
            let time = Double(step) / 30
            // 2秒止まった後に、右へ毎秒0.4 mで動かします。
            hand.wrist.x = -0.1 + 0.4 * Float(max(time - 2, 0))
            var sighting = Self.sightings(hand)[0]
            sighting.blur(by: 0.004, using: &random)
            let hands = finder.find([sighting], for: .front, at: time)
            let found = try #require(hands.right).position(of: .palm)
            if (30..<60).contains(step) { still.append(found) }
            if step >= 75 { late.append(hand.position(of: .palm).x - found.x) }
        }
        let mean = still.reduce(.zero, +) / Float(still.count)
        // ならさなければ、約3 mm揺れます。
        #expect(still.map { simd_distance(SIMD2($0.x, $0.y), SIMD2(mean.x, mean.y)) }.max()! < 0.0013)
        #expect(late.allSatisfy { abs($0) < 0.02 })
    }
}
