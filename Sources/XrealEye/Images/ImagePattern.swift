import Accelerate
import CoreGraphics
import simd

/// 登録した画像の模様です。映像の中から見つけ、映像と重ねて、場所と向きを求めます。
struct ImagePattern: Sendable {
    /// 見つけるときに使う、1つの大きさの画像の角です。
    private struct View: Sendable {
        /// 1画素の、実物の長さです。
        let spacing: Double
        /// 角の、画像の中の位置です。
        let places: [SIMD2<Double>]
        let features: ImageFeatures
    }

    /// 見分けられる画像かどうかを確かめるために作る、斜めから見た小さな映像です。
    private enum Trial {
        /// 映像の1辺の画素数です。
        static let side = 480
        /// 画像の長いほうが写る画素数です。
        static let apparent = 240.0
        /// とても遠くから、細かく見る目です。
        static let lens = LensModel(focalLength: [100, 100], center: [0.5, 0.5])
        static let orientation = simd_quatd(angle: 0.6, axis: simd_normalize([1, 1, 0])) * simd_quatd(angle: 0.35, axis: [0, 0, 1])
        /// 見当と比べる点の、画像の中の位置です。画像の長いほうを1とします。
        static let ends: [SIMD2<Double>] = [[-0.4, 0], [0.4, 0], [0, 0.4]]
        /// 正しい見当とみなす、点のずれの上限です。画像の長いほうに対する割合です。
        ///
        /// 正しい見当も、0.1倍までずれることがあります。6回の繰り返しを1つずらすと、約0.17倍ずれます。
        static let tolerance = 0.12
        /// 正しい見当に合う角の数の下限です。
        static let leastSupport = 8
    }

    /// 重ねるときに使う、いちばん細かい画像の、長いほうの画素数です。
    private static let finestLength = 640.0
    /// 見つけるときに使う画像の、長いほうの画素数です。映像に写る大きさが違っても合うように、約1.4分の1ずつ縮めます。
    private static let viewLengths: [Double] = [320, 226, 160, 113, 80]
    /// 見つけるときに使う、1枚の画像から選ぶ角の数の上限です。
    private static let cornerLimit = 300

    /// 実物の長いほうの長さです。単位はmです。
    private let length: Double
    private let views: [View]
    /// 重ねるときに使う、いろいろな大きさの画像です。粗いものから順に並べます。
    private let blocks: [ImageBlocks]

    /// 映像の中で見分けられない画像では `nil` です。画像を縮められなければ、理由を投げます。
    ///
    /// - Parameters:
    ///   - image: 登録する画像です。
    ///   - width: 実物の幅です。単位はmです。
    init?(_ image: CGImage, width: Double) throws {
        let pixels = Double(max(image.width, image.height))
        let size = SIMD2(Double(image.width), Double(image.height)) * width / Double(image.width)
        /// 長いほうがこの画素数になるように縮めます。
        func scaled(to length: Double, multipleOf unit: Int = 1) throws -> GrayImage {
            func side(_ side: Int) -> Int { max(Int((Double(side) * length / pixels / Double(unit)).rounded()), 1) * unit }
            return try GrayImage(image, width: side(image.width), height: side(image.height))
        }
        // 半分に縮めることを繰り返しても、端が余らないようにします。
        let finest = try scaled(to: Self.finestLength, multipleOf: 1 << GrayImage.halvings)
        blocks = finest.pyramid().reversed().map { ImageBlocks($0, size: size) }
        let pictures = try Self.viewLengths.map { try scaled(to: $0) }
        views = pictures.map { picture in
            let features = ImageFeatures(picture, limit: Self.cornerLimit)
            let whole = SIMD2(Double(picture.width), Double(picture.height))
            return View(
                spacing: size.x / whole.x, places: features.corners.map { (($0.center + 0.5) / whole - 0.5) * size },
                features: features)
        }
        length = max(size.x, size.y)
        guard isDistinct(pictures[0]) else { return nil }
    }

    /// 斜めから見た小さな映像を作り、置いたとおりに見つかることを確かめます。
    ///
    /// 模様が少ないと、置いたとおりの見当に合う角が足りません。回しても同じに見える画像と、同じ模様が繰り返される画像では、まぎらわしい角が除かれて足りなくなるか、別の置き方の見当にも多くの角が合います。
    private func isDistinct(_ image: GrayImage) -> Bool {
        // 縮めて縦か横が1画素になる細長い画像からは、斜めから見た映像を作れません。
        guard min(image.width, image.height) > 1 else { return false }
        // とても遠くから細かく見ると、見える形は、画像を回して一方向に縮めたものになります。
        let pose = PlanePose(
            position: [0, 0, Trial.lens.focalLength.x * Double(Trial.side) * length / Trial.apparent],
            orientation: Trial.orientation)
        let turn = simd_double3x3(pose.orientation)
        let axes = simd_double2x2([turn[0].x, turn[0].y], [turn[1].x, turn[1].y])
            * (Trial.apparent / Double(max(image.width, image.height)))
        let patch = ImagePatch(center: SIMD2(Double(image.width - 1), Double(image.height - 1)) / 2, axes: axes.inverse)
        let pixels = PatchGrid(side: Trial.side).values(of: [patch], in: image)
        let picture = CameraPicture(GrayImage(width: Trial.side, height: Trial.side, pixels: pixels), lens: Trial.lens)
        // 点が見える方向で比べます。遠くから見ているため、傾きの向きが違っても、見える方向は同じです。
        let ends = Trial.ends.map { $0 * length }
        func isRight(_ guess: Guess) -> Bool {
            zip(ends.compactMap(pose.direction), ends.compactMap(guess.pose.direction)).allSatisfy {
                simd_distance($0, $1) < Trial.tolerance * length / pose.position.z
            }
        }
        let guesses = guesses(from: SeenFeatures(picture, level: 0), in: picture)
        // まちがった見当に合う角は、正しい見当の半分までにします。数と割合は、対称な画像や繰り返しの模様に、違うところを少しずつ増やしながら見つけて決めました。
        guard let best = guesses.max(by: { $0.support < $1.support }), best.support >= Trial.leastSupport,
              guesses.allSatisfy({ isRight($0) || $0.support <= best.support / 2 }) else { return false }
        return [best.pose, best.pose.mirrored].contains { matched(from: $0, to: picture)?.isCertain == true }
    }
}

extension ImagePattern {
    /// 映像の角です。
    struct SeenFeatures {
        /// 角を調べる映像です。近くで大きく写った画像は、縮めた映像でなければ見つからないことがあります。
        static let levels = 0..<3
        /// 選ぶ角の数の上限です。
        private static let cornerLimit = 1500

        fileprivate let level: Int
        fileprivate let features: ImageFeatures

        init(_ picture: CameraPicture, level: Int) {
            self.level = level
            features = ImageFeatures(picture.levels[level], limit: Self.cornerLimit)
        }
    }

    /// 角を比べて付けた、場所と向きの見当です。
    struct Guess {
        var pose: PlanePose
        /// 見当に合う角が、映像の中の何か所にあるかです。
        var support: Int
    }

    /// 角の組と、その組だけから分かる、画像の置かれ方です。
    private struct Pair {
        var point: PlanePoint
        /// 画像の中で1 m動くときに、見える方向が動く量です。
        var spread: simd_double2x2
    }

    /// 合うとみなす、見える方向の差の上限です。どれも、画像が見える大きさに対する割合です。
    private enum Tolerance {
        /// 1組の角だけから分かる置かれ方に、賛成する組を数えるときのものです。
        static let voting = 0.2
        /// 大きく外れた組を除くときのものです。
        static let rough = 0.5
        /// 見当を直すときのものです。順に小さくします。
        static let fitting = [0.25, 0.1, 0.04]
        /// 直した見当に合う角を数えるときのものです。
        static let support = 0.03
        /// 合う角を、同じ場所のものとみなすときのものです。
        static let place = 0.06
    }

    /// ほとんど同じ置かれ方とみなす、違いの上限です。
    private enum Alike {
        /// 場所の差です。画像の長いほうに対する割合です。
        static let distance = 0.15
        /// 向きの差です。四元数の内積で表した、約20度です。
        static let turn = 0.985
        /// 奥行きの差です。奥行きに対する割合です。
        static let depth = 0.2
    }

    /// 付ける見当の数の上限です。
    private static let guessLimit = 5

    /// 映像の角と比べて、場所と向きの見当をいくつか付けます。
    func guesses(from seen: SeenFeatures, in picture: CameraPicture) -> [Guess] {
        let pairs = views.flatMap { pairs(of: $0, and: seen, in: picture) }
        let points = pairs.map(\.point)
        return voted(pairs, in: picture).compactMap { start -> Guess? in
            let apparent = length / start.position.z
            // 大きく外れた組は、直しても合わないため、先に除きます。
            let near = start.agreeing(with: points, tolerance: Tolerance.rough * apparent)
            guard let pose = start.fitted(to: near, tolerances: Tolerance.fitting.map { $0 * apparent }) else { return nil }
            // 同じ角が、大きさの違う画像どうしで何度も組になるため、場所の違うものだけを数えます。
            let fitted = length / pose.position.z
            let places = pose.agreeing(with: points, tolerance: Tolerance.support * fitted)
                .map { ($0.direction / (Tolerance.place * fitted)).rounded(.down) }
            return Guess(pose: pose, support: Set(places).count)
        }
    }

    private func pairs(of view: View, and seen: SeenFeatures, in picture: CameraPicture) -> [Pair] {
        let scale = 1 / (picture.scale(of: seen.level) * view.spacing)
        return view.features.matches(in: seen.features).map { own, other in
            let corner = seen.features.corners[other]
            return Pair(
                point: PlanePoint(
                    place: view.places[own], direction: picture.direction(at: corner.center, level: seen.level)),
                spread: simd_double2x2(diagonal: scale) * corner.axes * view.features.corners[own].axes.transpose)
        }
    }

    /// 多くの組が賛成する置かれ方を、いくつか選びます。
    ///
    /// ここでは、おおよその位置だけで数えるため、賛成のいちばん多いものが正しいとは限りません。違う置かれ方を残せるように、ほとんど同じものは1つにまとめます。
    private func voted(_ pairs: [Pair], in picture: CameraPicture) -> [PlanePose] {
        let places = (x: pairs.map(\.point.place.x), y: pairs.map(\.point.place.y))
        let directions = (x: pairs.map(\.point.direction.x), y: pairs.map(\.point.direction.y))
        /// 置かれ方から予想した方向と、見えた方向の差です。
        func miss(_ direction: [Double], _ right: Double, _ below: Double, _ center: Double) -> [Double] {
            let expected = vDSP.add(multiplication: (places.x, right), multiplication: (places.y, below))
            return vDSP.subtract(direction, vDSP.add(center, expected))
        }
        let scored = pairs.compactMap { pair -> (score: Double, pose: PlanePose)? in
            let (right, below) = (pair.spread.columns.0, pair.spread.columns.1)
            let center = pair.point.direction - pair.spread * pair.point.place
            let misses = vDSP.hypot(
                miss(directions.x, right.x, below.x, center.x), miss(directions.y, right.y, below.y, center.y))
            let limit = Tolerance.voting * simd_length(right) * length
            // 差が `limit` に届かないものを1、届くものを0として数えます。
            let count = vDSP.sum(vDSP.limit(misses, limit: limit, withOutputConstant: -0.5)) + 0.5 * Double(misses.count)
            // 広く受け入れるほど、関係のない組も偶然に賛成します。`breadth` は、映像に写る方向の広さです。
            let breadth = 1 / (picture.lens.focalLength.x * picture.lens.focalLength.y)
            let chance = Double(pairs.count) * min(.pi * limit * limit / breadth, 1)
            let score = (count - chance) / (chance + 1).squareRoot()
            guard score > 0 else { return nil }
            return (score, PlanePose(
                position: SIMD3(center, 1) / simd_length(right),
                orientation: simd_quatd(angle: atan2(right.y, right.x), axis: [0, 0, 1])))
        }
        var chosen: [PlanePose] = []
        for (_, pose) in scored.sorted(by: { $0.score > $1.score }) where !chosen.contains(where: { isAlike($0, pose) }) {
            chosen.append(pose)
            if chosen.count == Self.guessLimit { break }
        }
        return chosen
    }

    /// ほとんど同じ置かれ方かどうかです。
    private func isAlike(_ first: PlanePose, _ second: PlanePose) -> Bool {
        simd_distance(first.position, second.position) < Alike.distance * length
            && abs(simd_dot(first.orientation, second.orientation)) > Alike.turn
            && abs(first.position.z / second.position.z - 1) < Alike.depth
    }
}

extension ImagePattern {
    /// 映像と重なった結果です。
    struct Match {
        var pose: PlanePose
        /// 重なった画像のうち、いちばん細かいものの番号です。
        var detail: Int
        /// いちばん細かい画像で、よく重なった四角の数です。よく合うものほど重く数えます。
        var fit: Double
        /// 粗い画像から順に並べた、模様の近さです。同じなら1です。比べていない画像では `nil` です。
        var likenesses: [Double?]

        /// 比べたうちでいちばん細かい画像でも、重なったかどうかです。
        var isCertain: Bool { likenesses.lastIndex { $0 != nil } == detail }

        /// こちらのほうが、よく重なっているかどうかです。
        ///
        /// 細かい画像ほど近さが下がるため、どちらも比べた画像のうち、いちばん細かいもので比べます。
        func isBetter(than other: Match, by margin: Double = 0) -> Bool {
            zip(likenesses, other.likenesses).reversed().lazy.compactMap { own, other in
                own.flatMap { own in other.map { own > $0 + margin } }
            }.first ?? false
        }
    }

    /// 映像に重なるように、場所と向きを直します。重ならなければ `nil` です。
    ///
    /// 粗い画像から始めて、細かい画像へ進みます。映像がぶれていて細かい画像では合わないときは、粗い画像での結果を返します。
    func matched(from start: PlanePose, to picture: CameraPicture) -> Match? {
        var (pose, match, likenesses) = (start, Match?.none, [Double?](repeating: nil, count: blocks.count))
        for detail in blocks.indices {
            guard let level = level(for: detail, at: pose, in: picture) else { continue }
            let (moved, comparison) = blocks[detail].aligned(from: pose, to: picture, level: level)
            pose = moved
            // 四角が足りない画像は、場所と向きを直すためだけに使います。
            guard blocks[detail].isDecisive else { continue }
            likenesses[detail] = comparison.likeness
            if comparison.isMatching {
                match = Match(pose: moved, detail: detail, fit: comparison.fit, likenesses: [])
            } else if match != nil {
                break
            }
        }
        match?.likenesses = likenesses
        return match
    }

    /// この場所と向きにあるとしたときの、模様の近さです。
    func likeness(at pose: PlanePose, in picture: CameraPicture, detail: Int) -> Double {
        level(for: detail, at: pose, in: picture).map { level in
            blocks[detail].compared(with: picture, level: level, at: pose).likeness
        } ?? 0
    }

    /// 比べる画像と、点の間隔がいちばん近い映像です。写る大きさが違いすぎて比べられなければ `nil` です。
    private func level(for detail: Int, at pose: PlanePose, in picture: CameraPicture) -> Int? {
        let steps = picture.scale(of: 0).x / pose.position.z * blocks[detail].spacing.x
        let level = log2(steps).rounded()
        return level >= 0 && level < Double(picture.levels.count) && !blocks[detail].places.isEmpty ? Int(level) : nil
    }
}

extension ImageBlocks {
    /// 重なるように直す計算の決まりです。
    private enum Alignment {
        /// 直す回数の上限です。
        static let steps = 5
        /// 大きく動かしすぎないように抑える強さの、始めの値です。
        static let damping = 1e-3
        /// 重なりがよくなったときに、抑える強さを割る数です。
        static let easing = 10.0
        /// 重なりがよくならないときに、抑える強さに掛ける数です。
        static let tightening = 30.0
        /// 重なりのよくなる割合が、これより小さければ、直し終えます。
        static let leastGain = 1e-3
    }

    /// 模様が映像とよく重なるように、場所と向きを少しずつ直します。
    fileprivate func aligned(
        from start: PlanePose, to picture: CameraPicture, level: Int
    ) -> (pose: PlanePose, comparison: Comparison) {
        var (pose, now, damping) = (start, compared(with: picture, level: level, at: start), Alignment.damping)
        for _ in 0..<Alignment.steps {
            guard let change = now.step.change(damping: damping) else { break }
            var next = pose
            next.move(by: change)
            guard next.isVisible else { break }
            let result = compared(with: picture, level: level, at: next)
            let gain = result.fit / now.fit - 1
            if gain > 0 {
                (pose, now, damping) = (next, result, damping / Alignment.easing)
                if gain < Alignment.leastGain { break }
            } else {
                damping *= Alignment.tightening
            }
        }
        return (pose, now)
    }
}
