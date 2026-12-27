import Foundation
import simd
import Testing
@testable import XrealEye

/// 合成した映像の中から、登録した画像を見つけて追えることを確かめます。
///
/// 計算が続くため、ほかの試験を待たせないように、1つずつ動かします。
@Suite(.serialized) struct ImageFinderTests {
    private typealias Sheet = PosterCamera.Sheet

    private static let camera = PosterCamera.small
    private static let first = Poster(seed: 1)
    private static let second = Poster(seed: 2)

    private static func turn(_ angle: Float, _ axis: SIMD3<Float>) -> simd_quatf {
        simd_quatf(angle: angle * .pi / 180, axis: simd_normalize(axis))
    }

    /// 登録した画像と、それを追うものです。
    private static func finder(_ posters: Poster...) throws -> ImageFinder {
        ImageFinder(
            images: try posters.map { try ReferenceImage(name: $0.name, image: $0.image(width: 800), width: 0.3) },
            camera: camera.viewpoint)
    }

    private static func look(at sheets: Sheet..., for head: HeadPose = .front, light: Float = 1) async throws -> GrayImage {
        try GrayImage(await camera.frame(sheets, for: head, light: light))
    }

    /// 見つけた場所と向きが、置いたとおりかどうかを確かめます。
    ///
    /// - Parameter limit: 許すずれです。カメラからの距離に対する割合で表します。
    private static func check(
        _ found: TrackedImage?, _ sheet: Sheet, within limit: Float = 0.002, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(found?.name == sheet.poster.name, sourceLocation: sourceLocation)
        guard let found else { return }
        let shift = simd_distance(found.position, sheet.position) / simd_length(sheet.position)
        #expect(shift < limit, sourceLocation: sourceLocation)
        #expect(found.orientation.angle(to: sheet.orientation) < 0.5, sourceLocation: sourceLocation)
    }

    private static let sheets = [
        Sheet(poster: first, position: [0, 0, -0.5]),
        Sheet(poster: first, position: [0.2, -0.1, -0.7], orientation: turn(35, [1, 1, 0])),
        Sheet(poster: second, position: [-0.15, 0.1, -0.5], orientation: turn(-40, [0, 1, 0]) * turn(130, [0, 0, 1])),
        Sheet(poster: second, position: [0.3, 0.12, -0.6], orientation: turn(50, [1, 0.2, 0])),
        // 登録した画像の角を調べる大きさより、大きく写ります。
        Sheet(poster: first, position: [0, 0, -0.18], orientation: turn(20, [1, 1, 0])),
        // 細かい模様が大きく写り、4分の1に縮めた映像でなければ、角が合いません。
        Sheet(poster: Poster(seed: 2, texture: .fine), position: [0.03, 0.02, -0.12], orientation: turn(100, [0, 0, 1])),
        // 見当を1つだけ付けたのでは、見つかりません。
        Sheet(poster: first, position: [0.03, 0.02, -0.85], orientation: turn(45, [0.3, 1, 0]) * turn(200, [0, 0, 1])),
    ]

    @Test(arguments: sheets) func 置いた場所と向きが分かる(sheet: PosterCamera.Sheet) async throws {
        var finder = try Self.finder(sheet.poster, Poster(seed: 9))
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0), sheet)
    }

    @Test func 頭も画像も動いている間追い続ける() async throws {
        var finder = try Self.finder(Self.first, Self.second)
        for step in 0..<10 {
            let share = Float(step) / 10
            let sheet = Sheet(
                poster: Self.second, position: [0.25 - 0.3 * share, 0.1 * share, -0.6 + 0.2 * share],
                orientation: Self.turn(60 * share, [0.2, 1, 0]))
            let head = HeadPose.turned(left: -25 + 20 * share, up: 12 * share, tilted: 30 * share)
            Self.check(finder.find(in: try await Self.look(at: sheet, for: head), for: head, at: Double(step) / 30), sheet)
        }
    }

    @Test func 新しくは見つけられないほど遠ざかっても追い続ける() async throws {
        var finder = try Self.finder(Self.second)
        for step in 0..<8 {
            let sheet = Sheet(
                poster: Self.second, position: [0.05, 0.02, -0.85 * pow(1.06, Float(step))],
                orientation: Self.turn(50, [0.3, 1, 0]))
            let head = HeadPose.turned(left: 3 * Float(step), up: Float(step))
            let image = try await Self.look(at: sheet, for: head)
            Self.check(finder.find(in: image, for: head, at: Double(step) / 30), sheet, within: 0.005)
            guard step == 7 else { continue }
            var other = try Self.finder(Self.second)
            #expect(other.find(in: image, for: head, at: 0) == nil)
        }
    }

    @Test func ぶれた映像では新しく見つけず見つけた画像は追い続ける() async throws {
        let sheet = Sheet(
            poster: Poster(seed: 2, texture: .fine), position: [0.05, 0, -0.4], orientation: Self.turn(20, [0, 1, 0]))
        let image = try await Self.look(at: sheet)
        let blurred = (0..<12).reduce(image) { image, _ in image.blurred() }
        var finder = try Self.finder(sheet.poster)
        // 粗いところだけが重なるものは、似ているだけのことがあります。
        #expect(finder.find(in: blurred, for: .front, at: 0) == nil)
        Self.check(finder.find(in: image, for: .front, at: 1), sheet)
        Self.check(finder.find(in: blurred, for: .front, at: 1.03), sheet)
    }

    @Test func 急に動いて傾きのずれたところに重なってもすぐに直す() async throws {
        var sheet = Sheet(poster: Poster(seed: 6), position: [0.05, 0, -0.4], orientation: Self.turn(30, [0.3, 1, 0]))
        var finder = try Self.finder(sheet.poster)
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0), sheet)
        sheet.position += [-0.0294, -0.006, 0]
        sheet.orientation *= Self.turn(-24, [0, 0, 1])
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0.03), sheet)
    }

    @Test(arguments: [
        Sheet(poster: first, position: [0.05, 0.02, -0.45], orientation: turn(20, [0, 1, 0]), hidden: 0.5),
        // 隠れているところに引っぱられると、向きがずれます。
        Sheet(
            poster: first, position: [0.03, 0.02, -0.35], orientation: turn(40, [0.3, 1, 0]) * turn(210, [0, 0, 1]),
            hidden: 0.6),
        // 角だけで付けた見当では、傾きの向きが逆になります。
        Sheet(
            poster: Poster(seed: 5), position: [0.05, 0.02, -0.5], orientation: turn(45, [0.3, 1, 0]) * turn(200, [0, 0, 1]),
            hidden: 0.5),
        // もとの大きさの映像では、向きが約30度ずれた置き方にも重なります。
        Sheet(
            poster: second, position: [0.03, 0.02, -0.55], orientation: turn(30, [0.3, 1, 0]) * turn(200, [0, 0, 1]),
            hidden: 0.5),
        // 隠れたところが偶然に似るため、近さをただ平均すると、向きが約70度ずれた置き方が上回ります。
        Sheet(poster: first, position: [0.03, 0.02, -0.7], orientation: turn(30, [0.3, 1, 0]), hidden: 0.5),
        // まちがった角の組が多く、引っぱられると見当がずれます。
        Sheet(poster: Poster(seed: 4), position: [0.03, 0.02, -0.4], orientation: turn(45, [0.3, 1, 0]), hidden: 0.5),
        // 左の3分の1が、映像の外にあります。
        Sheet(poster: first, position: [-0.45, 0, -0.5], orientation: turn(30, [0, 1, 0])),
    ]) func 一部しか見えなくても見つける(sheet: PosterCamera.Sheet) async throws {
        var finder = try Self.finder(sheet.poster, Poster(seed: 9))
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0), sheet)
    }

    @Test(arguments: [
        Sheet(poster: Poster(seed: 4, texture: .soft), position: [0.03, 0.02, -0.3], orientation: turn(30, [0.3, 1, 0])),
        // 次の2つでは、まちがった向きでも、数か所の角が合い、一部の模様も重なります。
        Sheet(
            poster: Poster(seed: 4, texture: .soft), position: [0.03, 0.02, -0.3],
            orientation: turn(30, [0.3, 1, 0]) * turn(100, [0, 0, 1])),
        Sheet(poster: Poster(seed: 4, texture: .soft), position: [0.03, 0.02, -0.4], orientation: turn(200, [0, 0, 1])),
    ]) func なだらかな模様が半分隠れていればまちがった向きでは見つけない(sheet: PosterCamera.Sheet) async throws {
        var sheet = sheet
        sheet.hidden = 0.5
        var finder = try Self.finder(sheet.poster)
        #expect(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0) == nil)
    }

    @Test func 遠くの画像を何枚も登録した中から見つける() async throws {
        let posters = (3...6).map { Poster(seed: $0) }
        var finder = try Self.finder(Self.first, Self.second, posters[0], posters[1], posters[2], posters[3])
        let sheet = Sheet(
            poster: posters[1], position: [0.05, 0.02, -0.9], orientation: Self.turn(40, [0.3, 1, 0]) * Self.turn(90, [0, 0, 1]))
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0), sheet)
    }

    @Test(arguments: [0.25, 1.1] as [Float]) func 暗くても明るくても見つける(light: Float) async throws {
        var finder = try Self.finder(Self.first)
        let sheet = Self.sheets[1]
        // 白く飛ぶと、図形の輪郭が少しずれて写ります。
        Self.check(finder.find(in: try await Self.look(at: sheet, light: light), for: .front, at: 0), sheet, within: 0.004)
    }

    @Test func 一部だけが違う画像を見分け途中で替わったことも分かる() async throws {
        let cards = [3, 4, 5].map { Poster(seed: 1, emblem: $0) }
        var finder = try Self.finder(cards[0], cards[1], cards[2])
        for (step, card) in [cards[1], cards[1], cards[2], cards[0], cards[0]].enumerated() {
            let sheet = Sheet(poster: card, position: [0.1, 0, -0.6], orientation: Self.turn(25, [1, 0.5, 0]))
            Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: Double(step) / 30), sheet)
        }
    }

    @Test func 傾きの向きを取り違えていても次のコマで直す() async throws {
        var finder = try Self.finder(Self.first)
        var sheet = Sheet(poster: Self.first, position: [0.1, 0.05, -0.8], orientation: Self.turn(35, [0, 1, 0]))
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0), sheet)
        // 遠くでは、ほとんど同じ形に見える、もう1つの傾きです。
        let sight = Self.turn(180, sheet.position - Self.camera.viewpoint.position)
        sheet.orientation = sight * sheet.orientation * Self.turn(180, [0, 0, 1])
        let image = try await Self.look(at: sheet)
        for time in [0.03, 0.06] { Self.check(finder.find(in: image, for: .front, at: time), sheet) }
    }

    @Test func まわりの模様が同じ画像に回して置き替えても1秒で気づく() async throws {
        let cards = [Poster(seed: 1, emblem: 3), Poster(seed: 1, isTurned: true, emblem: 4)]
        var finder = try Self.finder(cards[0], cards[1])
        let first = Sheet(poster: cards[0], position: [0.1, 0, -0.6])
        Self.check(finder.find(in: try await Self.look(at: first), for: .front, at: 0), first)
        let second = Sheet(poster: cards[1], position: first.position, orientation: Self.turn(180, [0, 0, 1]))
        let image = try await Self.look(at: second)
        for time in [0.3, 0.6, 0.9] { _ = finder.find(in: image, for: .front, at: time) }
        Self.check(finder.find(in: image, for: .front, at: 1.01), second)
    }

    @Test func 登録していない画像は見つけない() async throws {
        var finder = try Self.finder(Self.first, Self.second, Poster(seed: 1, emblem: 3))
        for seed in 10..<16 as Range<UInt64> {
            let sheet = Sheet(poster: Poster(seed: seed), position: [0.05, 0, -0.45], orientation: Self.turn(20, [1, 1, 0]))
            #expect(finder.find(in: try await Self.look(at: sheet), for: .front, at: Double(seed)) == nil)
        }
    }

    @Test func もっとよく見える画像が現れても同じ1枚を追い続ける() async throws {
        var finder = try Self.finder(Self.first, Self.second)
        let sheet = Sheet(poster: Self.first, position: [-0.25, 0, -0.6], hidden: 0.4)
        let other = Sheet(poster: Self.second, position: [0.2, 0, -0.45])
        Self.check(finder.find(in: try await Self.look(at: sheet), for: .front, at: 0), sheet)
        // 1秒ごとに映像全体から確かめるときも、離れた画像には移りません。
        let both = try await Self.look(at: sheet, other)
        for time in [0.3, 0.6, 0.9, 1.2] { Self.check(finder.find(in: both, for: .front, at: time), sheet) }
        // 追っている画像が見えなくなれば、もう1枚を見つけます。
        Self.check(finder.find(in: try await Self.look(at: other), for: .front, at: 1.3), other)
    }

    @Test func 見つからなければ少し待ってから探し直す() async throws {
        var finder = try Self.finder(Self.first)
        let (blank, seen) = (try await Self.look(), try await Self.look(at: Self.sheets[0]))
        #expect(finder.find(in: blank, for: .front, at: 10) == nil)
        #expect(finder.find(in: seen, for: .front, at: 10.09) == nil)
        Self.check(finder.find(in: seen, for: .front, at: 10.11), Self.sheets[0])
        // 見失ってすぐなら、待たずに同じ場所で見つけます。
        #expect(finder.find(in: blank, for: .front, at: 10.2) == nil)
        Self.check(finder.find(in: seen, for: .front, at: 10.25), Self.sheets[0])
        #expect(finder.find(in: blank, for: .front, at: 10.76) == nil)
        #expect(finder.find(in: seen, for: .front, at: 10.8) == nil)
        // メガネの時計が最初から数え直しても、すぐに探します。
        Self.check(finder.find(in: try await Self.look(at: Self.sheets[1]), for: .front, at: 0.1), Self.sheets[1])
    }
}

extension Poster {
    /// 登録するときの名前です。
    fileprivate var name: String { "\(seed)-\(emblem ?? 0)" }
}

extension simd_quatf {
    /// 2つの向きの間の角度（度）です。
    func angle(to other: simd_quatf) -> Float { 2 * acos(min(abs(simd_dot(self, other)), 1)) * 180 / .pi }
}
