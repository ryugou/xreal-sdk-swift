import CoreVideo
import Foundation
import Metal
import simd
import SwiftUI

/// ``GlassesPanel`` に使えない値です。板は変わっていません。
public enum GlassesPanelError: Error, Equatable, Sendable {
    /// 場所が、有限の数でない値を含みます。
    case invalidPosition(SIMD3<Float>)
    /// 長さが0のものと、有限の数でない値を含むものは、板の向きになりません。
    case invalidOrientation(simd_quatf)
    /// 幅が、0より大きい有限の数ではありません。
    case invalidWidth(Float)
    /// 高さが、0より大きい有限の数ではありません。
    case invalidHeight(Float)
    /// SwiftUIの表示の幅が、0より大きい有限の数ではありません。
    case invalidPoints(CGFloat)
}

/// メガネの画面に出す、四角い板です。動画、カメラの映像、SwiftUIの表示などを映します。
///
/// ``GlassesSpaceView`` に渡すと、画面を更新するたびに、元の画像から直接画面に出します。3Dの物体に貼って描くより細部がはっきりし、3Dの描画が遅れている間も動き続けます。
///
/// 場所や大きさは、どのスレッドからでも変えられます。次の画面の更新から反映します。目からの奥行きが1 cmより近いところと、1 kmより遠いところは、画面に出ません。
public final class GlassesPanel: @unchecked Sendable {
    /// 左右の目の画像が、1枚の画像にどう並んでいるかです。
    public enum StereoLayout: Sendable {
        /// 左半分が左目、右半分が右目の画像です。
        case sideBySide
        /// 上半分が左目、下半分が右目の画像です。
        case topAndBottom
    }

    /// 板の場所と形です。使えない値は受け取らず、変わりません。
    struct Placement {
        private(set) var position: SIMD3<Float>
        private(set) var orientation: simd_quatf?
        private(set) var width: Float
        private(set) var height: Float?
        var stereoLayout: StereoLayout?
        var isFixedToHead = false
        var isBehindObjects = false
        var isPointable = true

        init(position: SIMD3<Float>, width: Float) throws(GlassesPanelError) {
            self.position = position
            self.width = width
            try move(to: position)
            try resize(width: width, height: nil)
        }

        mutating func move(to position: SIMD3<Float>) throws(GlassesPanelError) {
            guard position.isFinite else { throw .invalidPosition(position) }
            self.position = position
        }

        mutating func turn(to orientation: simd_quatf?) throws(GlassesPanelError) {
            guard let orientation else { return self.orientation = nil }
            guard let unit = orientation.unit else { throw .invalidOrientation(orientation) }
            self.orientation = unit
        }

        mutating func resize(width: Float, height: Float?) throws(GlassesPanelError) {
            guard width.isPositiveFinite else { throw .invalidWidth(width) }
            if let height, !height.isPositiveFinite { throw .invalidHeight(height) }
            (self.width, self.height) = (width, height)
        }
    }

    private let source: @Sendable (_ displayTime: TimeInterval) -> CVPixelBuffer?
    /// 映しているSwiftUIの表示の中の `Button` です。
    private let buttons: PanelButtons?
    private let image = PanelImage()
    private let lock = NSLock()
    private var placement: Placement

    /// 受け取った画像を映す板です。
    ///
    /// - Parameters:
    ///   - position: 板の中心の場所です。
    ///   - width: 板の幅です。単位はmです。
    ///   - image: 映す画像を返す処理です。BGRAと、動画やカメラの形式の画像を出せます。出せない形式の画像と、縦か横が16,384画素（iOSシミュレータでは8,192画素）を超える画像は、理由をログに出し、前の画像を出し続けます。画面を更新するたびに、画面に出る見込みの時刻（`CACurrentMediaTime()` と同じ時計の秒数）を渡して呼びます。新しい画像がなければ `nil` を返すと、前の画像を出し続けます。メインスレッドではない専用のスレッドから呼ぶので、待たせずに返します。返した画像は、書き換えないでください。
    public convenience init(
        position: SIMD3<Float>, width: Float, image: @escaping @Sendable (TimeInterval) -> CVPixelBuffer?
    ) throws(GlassesPanelError) {
        self.init(try Placement(position: position, width: width), buttons: nil, source: image)
    }

    /// SwiftUIの表示を映す板です。
    ///
    /// 表示が使う値が変わるたびに、描き直します。配色は暗い画面用で、何も描いていないところは透けます。アニメーションと `TimelineView` は動きません。
    ///
    /// - Parameters:
    ///   - position: 板の中心の場所です。
    ///   - width: 板の幅です。単位はmです。高さは、表示の高さに合わせます。
    ///   - points: 表示の幅です。単位はポイントです。省くと、ここで渡した板の幅から、1ポイントを1 mmとして決めます。
    ///   - content: 映す表示です。
    @MainActor
    public convenience init<Content: View>(
        position: SIMD3<Float>, width: Float, points: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content
    ) throws(GlassesPanelError) {
        let placement = try Placement(position: position, width: width)
        let points = points ?? CGFloat(width) * 1000
        guard points.isPositiveFinite else { throw .invalidPoints(points) }
        let content = PanelContent(width: points) { AnyView(content()) }
        self.init(placement, buttons: content.buttons) { _ in content.latest }
    }

    private init(
        _ placement: Placement, buttons: PanelButtons?, source: @escaping @Sendable (TimeInterval) -> CVPixelBuffer?
    ) {
        self.placement = placement
        self.buttons = buttons
        self.source = source
    }

    /// 板の中心の場所です。正面を基準にした座標で表します。``isFixedToHead`` が `true` なら、頭の向いている方を基準にします。``move(to:)`` で変えます。
    public var position: SIMD3<Float> { lock.withLock { placement.position } }

    /// 板の向きです。長さは1です。回さないときの板は、手前（+Z）を向きます。`nil` なら、いつも利用者の方を向きます。初めは `nil` です。``turn(to:)`` で変えます。
    public var orientation: simd_quatf? { lock.withLock { placement.orientation } }

    /// 板の幅です。単位はmです。``resize(width:height:)`` で変えます。
    public var width: Float { lock.withLock { placement.width } }

    /// 板の高さです。単位はmです。`nil` なら、片目に見せる画像の縦横の比に合わせます。初めは `nil` です。``resize(width:height:)`` で変えます。
    public var height: Float? { lock.withLock { placement.height } }

    /// 板を動かします。
    ///
    /// - Parameter position: 板の中心の場所です。座標は ``position`` と同じです。
    public func move(to position: SIMD3<Float>) throws(GlassesPanelError) {
        lock.lock()
        defer { lock.unlock() }
        try placement.move(to: position)
    }

    /// 板を回します。
    ///
    /// - Parameter orientation: 板の向きです。座標は ``orientation`` と同じです。長さは使わないため、1でなくてもかまいません。`nil` なら、いつも利用者の方を向けます。
    public func turn(to orientation: simd_quatf?) throws(GlassesPanelError) {
        lock.lock()
        defer { lock.unlock() }
        try placement.turn(to: orientation)
    }

    /// 板の大きさを変えます。
    ///
    /// - Parameters:
    ///   - width: 板の幅です。単位はmです。
    ///   - height: 板の高さです。単位はmです。省くと、片目に見せる画像の縦横の比に合わせます。
    public func resize(width: Float, height: Float? = nil) throws(GlassesPanelError) {
        lock.lock()
        defer { lock.unlock() }
        try placement.resize(width: width, height: height)
    }

    /// 左右の目の画像の並べ方です。`nil` なら、両目に同じ画像を見せます。初めは `nil` です。
    ///
    /// メガネの画面が ``GlassesDisplayMode/mono`` のときは、左目の画像を見せます。
    public var stereoLayout: StereoLayout? {
        get { lock.withLock { placement.stereoLayout } }
        set { lock.withLock { placement.stereoLayout = newValue } }
    }

    /// 頭に固定するかどうかです。`true` なら、頭を動かしても、画面の同じところに出ます。初めは `false` です。
    public var isFixedToHead: Bool {
        get { lock.withLock { placement.isFixedToHead } }
        set { lock.withLock { placement.isFixedToHead = newValue } }
    }

    /// ``GlassesSpaceView`` の描く処理で描いた物体の、奥に出すかどうかです。初めは `false` で、手前に出します。
    ///
    /// `true` なら、描いた画像の透明なところから見えます。
    public var isBehindObjects: Bool {
        get { lock.withLock { placement.isBehindObjects } }
        set { lock.withLock { placement.isBehindObjects = newValue } }
    }

    /// ``GlassesPointer`` で指せるかどうかです。初めは `true` です。
    ///
    /// `false` なら、奥にあるものを指します。字幕など、操作しないものを映すときに使います。
    public var isPointable: Bool {
        get { lock.withLock { placement.isPointable } }
        set { lock.withLock { placement.isPointable = newValue } }
    }

    /// 指しているところを、映している表示に伝えます。
    ///
    /// - Parameter place: 片目に見せる画像の中の位置です。左上を(0, 0)、右下を(1, 1)とします。指していなければ `nil` です。
    func point(at place: SIMD2<Float>?) { buttons?.point(at: place.map(wholePlace)) }

    /// この場所の `Button` を押します。
    ///
    /// - Returns: `Button` がなければ `false` です。
    @MainActor
    func press(at place: SIMD2<Float>) -> Bool { buttons?.press(at: wholePlace(place)) ?? false }

    /// 片目に見せる画像の中の位置を、左右の目の画像を並べた全体の中の位置に直します。
    private func wholePlace(_ place: SIMD2<Float>) -> SIMD2<Float> {
        let area = lock.withLock { placement }.area(for: 0)
        return area.origin + place * area.size
    }

    /// この時刻に出す画像と形です。まだ画像を受け取っていなければ `nil` です。
    func picture(at displayTime: TimeInterval, device: any MTLDevice) -> PanelPicture? {
        // 利用側の処理が場所を変えることもあるので、`lock` を持たずに呼びます。
        guard let content = image.update(source(displayTime), device: device) else { return nil }
        return PanelPicture(content: content, placement: lock.withLock { placement })
    }
}
