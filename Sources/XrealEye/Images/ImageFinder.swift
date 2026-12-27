import Foundation
import simd

/// 登録した画像を、映像のコマから見つけて追い続けます。
struct ImageFinder {
    /// 見失ってから、最後の場所を覚えておく時間です。
    static let patience: TimeInterval = 0.5
    /// 見つからなかったときに、映像全体をもう一度探すまでの時間です。探す計算は追う計算より長くかかるため、電池の減りと発熱を抑えます。
    private static let searchInterval: TimeInterval = 0.1
    /// 追っている間に、まちがえていないかを、映像全体から探して確かめる間隔です。
    private static let checkInterval: TimeInterval = 1
    /// 見込みからこれより大きく回ったら、すぐに確かめます。急に動くと、傾きのずれたところに重なることがあるためです。向きの四元数の内積で表した、約8度です。
    private static let largestTurn = 0.9976
    /// 全体から探した結果を、追っている画像と同じものとみなす、場所の差の上限です。画像の幅に対する割合です。
    private static let samePlace = 0.5
    /// 追っている間に、もっとよく重なる結果へ替えるときに求める、模様の近さの差です。差が小さいときに替えると、コマごとに行ったり来たりします。
    private static let clearGain = 0.02
    /// 写っているとみなすのに要る、合う角の数と、よく重なる四角の数の合計です。これより少ないものは、似ているだけのことがあります。
    private static let leastEvidence = 18.0
    /// もう1つの画像や傾きを、重ね直して確かめる、模様の近さの下限です。いまの結果の近さに対する割合です。
    private static let promisingShare = 0.1

    /// 見つけた画像の番号と、重なった結果です。
    private typealias Finding = (index: Int, match: ImagePattern.Match)

    let images: [ReferenceImage]
    let camera: GlassesViewpoint
    /// 前のコマまでに見つけた画像です。
    private var track: ImageTrack?
    private var lastTime = -TimeInterval.infinity
    private var nextSearch = -TimeInterval.infinity
    private var nextCheck = -TimeInterval.infinity

    init(images: [ReferenceImage], camera: GlassesViewpoint) {
        self.images = images
        self.camera = camera
    }

    /// コマに写っている画像を1枚見つけます。
    ///
    /// - Parameters:
    ///   - image: コマの明るさです。
    ///   - head: コマを撮影したときの頭の姿勢です。
    ///   - time: コマを撮影した時刻です。単位は秒です。
    mutating func find(in image: GrayImage, for head: HeadPose, at time: TimeInterval) -> TrackedImage? {
        // メガネの時計で測るため、メガネを差し直すと、前のコマより戻ることがあります。
        if time < lastTime { (track, nextSearch, nextCheck) = (nil, -.infinity, -.infinity) }
        lastTime = time
        let picture = CameraPicture(image, lens: camera.lens)
        let near = followed(in: picture, for: head, at: time)
        guard let found = checked(near, in: picture, at: time) else { return nil }
        let (index, match) = better(than: found, by: near == nil ? 0 : Self.clearGain, in: picture)
        let (position, orientation) = match.pose.placed(from: camera, for: head)
        let tracked = TrackedImage(
            name: images[index].name, position: position, orientation: orientation,
            width: images[index].width, height: images[index].height)
        track = ImageTrack(index: index, image: tracked, time: time, after: track)
        return tracked
    }

    /// 前のコマで見つけた画像を、同じ場所のあたりで見つけます。
    private mutating func followed(in picture: CameraPicture, for head: HeadPose, at time: TimeInterval) -> Finding? {
        guard let track, time - track.time < Self.patience else { return nil }
        let (position, orientation) = track.expected(at: time)
        let start = PlanePose(position: position, orientation: orientation, from: camera, for: head)
        guard let match = images[track.index].pattern.matched(from: start, to: picture) else { return nil }
        if abs(simd_dot(start.orientation, match.pose.orientation)) < Self.largestTurn { nextCheck = time }
        return (track.index, match)
    }

    /// 前のコマの続きで見つからなければ、映像全体から探します。見つかっていても、ときどき全体から確かめます。
    private mutating func checked(_ near: Finding?, in picture: CameraPicture, at time: TimeInterval) -> Finding? {
        guard let near else { return searched(in: picture, at: time) }
        // 似た画像や、回した置き方と取り違えていても、追うだけでは気づけません。
        guard time >= nextCheck, let wide = searched(in: picture, at: time),
              simd_distance(wide.match.pose.position, near.match.pose.position) < Self.samePlace * Double(images[near.index].width),
              wide.match.isBetter(than: near.match, by: Self.clearGain) else { return near }
        return wide
    }

    /// 映像全体から探します。
    private mutating func searched(in picture: CameraPicture, at time: TimeInterval) -> Finding? {
        guard time >= nextSearch else { return nil }
        // いろいろな大きさの映像をまとめて調べると、まぎらわしい角が増えて、小さく写った画像が見つかりにくくなります。
        let found = ImagePattern.SeenFeatures.levels.compactMap { best(in: picture, level: $0) }
            .max { $1.match.isBetter(than: $0.match) }
        nextSearch = found == nil ? time + Self.searchInterval : -.infinity
        nextCheck = time + Self.checkInterval
        return found
    }

    /// 1つの大きさの映像から、いちばん合う画像を探します。
    private func best(in picture: CameraPicture, level: Int) -> Finding? {
        let seen = ImagePattern.SeenFeatures(picture, level: level)
        let guesses = images.indices.flatMap { index in
            images[index].pattern.guesses(from: seen, in: picture).map { (index: index, guess: $0) }
        }
        return guesses.max { $0.guess.support < $1.guess.support }.flatMap { index, guess in
            // 傾きの向きは角だけでは決まらないことがあるため、両方を試します。
            [guess.pose, guess.pose.mirrored].compactMap { images[index].pattern.matched(from: $0, to: picture) }
                // 粗い画像だけで重なったものも、似ているだけのことがあります。
                .filter { $0.isCertain && Double(guess.support) + $0.fit >= Self.leastEvidence }
                .max { $1.isBetter(than: $0) }.map { (index: index, match: $0) }
        }
    }

    /// 同じところにあるものとして、もっとよく重なる画像か傾きがあれば、そちらに替えます。
    ///
    /// 遠くから見つけた画像では、傾きの向きを取り違えることがあります。つまみのあるカードなどでは、追っている間に、一部だけが違う別の画像に変わることがあります。
    private func better(than found: Finding, by margin: Double, in picture: CameraPicture) -> Finding {
        let (pose, detail) = (found.match.pose, found.match.detail)
        let others = images.indices.filter { $0 != found.index }.map { (index: $0, pose: pose) }
            + [(index: found.index, pose: pose.mirrored)]
        let best = others.map { index, pose in
            (index: index, pose: pose, likeness: images[index].pattern.likeness(at: pose, in: picture, detail: detail))
        }.max { $0.likeness < $1.likeness }
        guard let best, let current = found.match.likenesses[detail], best.likeness > Self.promisingShare * current,
              let match = images[best.index].pattern.matched(from: best.pose, to: picture),
              match.isBetter(than: found.match, by: margin) else { return found }
        return (best.index, match)
    }
}
