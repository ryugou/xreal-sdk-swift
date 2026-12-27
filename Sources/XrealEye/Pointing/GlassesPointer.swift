import CoreVideo
import Foundation
import Metal
import simd
import SwiftUI

/// ``GlassesPointer`` に使えない値です。前の値のまま変わっていません。
public enum GlassesPointerError: Error, Equatable, Sendable {
    /// 3Dの物体までの距離が、0より大きい有限の数ではありません。
    case invalidObjectDistance(Float)
}

/// 指した先に印を出し、板に置いた `Button` を押します。
///
/// ``GlassesSpaceView/pointer(_:)`` で付けると、画面を更新するたびに、指している方向を調べます。指しているところに白い丸の印を出し、板に置いた `Button` を指していれば、明るい背景を付けます。
///
/// どのスレッドからでも使えます。
public final class GlassesPointer: @unchecked Sendable {
    /// 指している板と、板の中の場所です。
    public struct Target: Sendable {
        /// 指している板です。
        public let panel: GlassesPanel
        /// 板の中の場所です。左上を(0, 0)、右下を(1, 1)とします。
        public let location: UnitPoint

        /// `panel` に渡す、板の中の場所です。
        fileprivate var place: SIMD2<Float> { [Float(location.x), Float(location.y)] }
    }

    /// 印の大きさです。どの距離でも、約0.8度に見えます。
    private static let markSize: Float = 0.014

    private let answer: @Sendable (TimeInterval) -> SIMD3<Float>?
    private let lock = NSLock()
    // 以下は `lock` で守ります。
    private var latest: Target?
    private var distanceToObject: Float?
    /// 印を出す距離です。何にも当たっていない間は、最後に当たったところと同じ距離に出します。
    private var distance: Float = 2
    /// 印の画像です。最初に出すときに描きます。
    private var markContent: PanelImage.Content?
    private var aiming = FailureLog("GlassesPointer", "find direction")
    private var marking = FailureLog("GlassesPointer", "draw mark")

    /// - Parameter direction: 指している方向を返す処理です。画面を更新するたびに、画面に出るのが何秒後かを渡して呼びます。方向は、正面を基準にした座標で表します。長さは問いません。指していなければ `nil` を返します。長さが0のものと、有限の数でない値を含むものは、方向にならないため、理由をログに出し、指していないものとします。メインスレッドではない専用のスレッドから呼ぶので、待たせずに返します。
    public init(direction: @escaping @Sendable (_ interval: TimeInterval) -> SIMD3<Float>?) {
        answer = direction
    }

    /// 指している板です。板を指していないときと、画面に出していないときは `nil` です。
    public var target: Target? { lock.withLock { latest } }

    /// 同じ方向にある、3Dの物体までの距離です。単位はmです。なければ `nil` です。初めは `nil` です。``setObjectDistance(_:)`` で変えます。
    public var objectDistance: Float? { lock.withLock { distanceToObject } }

    /// 同じ方向にある、3Dの物体までの距離を決めます。
    ///
    /// 3Dの物体を描くアプリが、物体に当たるかどうかを調べて渡します。印を物体の距離に出し、物体の奥に出した板は指しません。
    ///
    /// - Parameter distance: 目の間から物体までの距離です。単位はmです。当たる物体がなければ `nil` です。
    public func setObjectDistance(_ distance: Float?) throws(GlassesPointerError) {
        if let distance, !distance.isPositiveFinite { throw .invalidObjectDistance(distance) }
        lock.withLock { distanceToObject = distance }
    }

    /// 指している `Button` を押します。
    ///
    /// - Returns: 押したかどうかです。`Button` を指していなければ、何もせずに `false` を返します。
    @MainActor
    @discardableResult
    public func press() -> Bool {
        guard let target else { return false }
        return target.panel.press(at: target.place)
    }

    /// いまから `interval` 秒後に指している方向です。長さは1です。
    func direction(after interval: TimeInterval) -> SIMD3<Float>? {
        // 利用側の処理がこの型に触れることもあるので、`lock` を持たずに呼びます。
        let direction = answer(interval)
        let unit = direction?.unit
        let failure = unit == nil ? direction.map(InvalidDirection.init) : nil
        lock.withLock { aiming.report(failure) }
        return unit
    }

    /// 指している板を調べます。
    ///
    /// - Parameters:
    ///   - direction: 指している方向です。
    ///   - panels: 奥から順に重ねる板です。
    ///   - pose: 画面に出るときの、頭の姿勢です。
    /// - Returns: 指したところに出す印です。描けなければ `nil` です。
    func point(
        toward direction: SIMD3<Float>, at panels: [(panel: GlassesPanel, picture: PanelPicture)], for pose: HeadPose,
        device: any MTLDevice
    ) -> PanelPicture? {
        let distanceToObject = objectDistance
        // 手前に見えるものから調べます。
        let inFront = panels.reversed().filter { !$0.picture.placement.isBehindObjects }
        let behind = distanceToObject == nil ? panels.reversed().filter { $0.picture.placement.isBehindObjects } : []
        let hit = (inFront + behind).lazy.compactMap { panel, picture -> (target: Target, distance: Float)? in
            guard picture.placement.isPointable else { return nil }
            let direction = picture.placement.isFixedToHead ? pose.orientation.inverse.act(direction) : direction
            return picture.place(toward: direction).map { place in
                (Target(panel: panel, location: UnitPoint(x: CGFloat(place.point.x), y: CGFloat(place.point.y))), place.distance)
            }
        }.first
        change(to: hit?.target)
        return lock.withLock {
            distance = hit?.distance ?? distanceToObject ?? distance
            return marking.attempt { try mark(at: direction * distance, device: device) }
        }
    }

    /// この場所に出す印です。`lock` を持っている間に呼びます。
    private func mark(at position: SIMD3<Float>, device: any MTLDevice) throws -> PanelPicture {
        let content = try markContent ?? MarkPicture.content(for: device)
        markContent = content
        let placement = try GlassesPanel.Placement(position: position, width: distance * Self.markSize)
        return PanelPicture(content: content, placement: placement)
    }

    /// 何も指していないことにします。
    func clear() { change(to: nil) }

    private func change(to target: Target?) {
        let previous = lock.withLock {
            defer { latest = target }
            return latest
        }
        if let previous, previous.panel !== target?.panel { previous.panel.point(at: nil) }
        if let target { target.panel.point(at: target.place) }
    }
}

/// 方向にならない値です。
private struct InvalidDirection: Error { let value: SIMD3<Float> }

/// 印の画像です。白い板の上でも見えるように、縁を暗くします。
private enum MarkPicture {
    /// 画像の1辺の画素数です。
    private static let side = 64
    /// 暗い縁の幅です。
    private static let edge: CGFloat = 8

    static func content(for device: any MTLDevice) throws -> PanelImage.Content {
        let buffer = try PictureBuffers().buffer(width: side, height: side)
        try buffer.draw { context in
            let area = CGRect(x: 0, y: 0, width: side, height: side)
            context.setFillColor(CGColor(gray: 0, alpha: 0.5))
            context.fillEllipse(in: area)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillEllipse(in: area.insetBy(dx: edge, dy: edge))
        }
        return try PanelImage.Content(buffer, from: buffer, device: device)
    }
}
