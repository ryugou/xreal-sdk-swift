import CoreGraphics
import Foundation

/// 映像の中から見つける画像です。``ImageTracker`` に渡します。
public struct ReferenceImage: Sendable {
    /// 見つけた画像を見分けるための名前です。
    public let name: String
    /// 実物の幅です。単位はmです。
    public let width: Float
    /// 実物の高さです。単位はmです。画像の縦横の比から求めます。
    public let height: Float
    let pattern: ImagePattern

    /// 画像の模様を調べて登録します。
    ///
    /// 模様を調べるには時間がかかります。画面の操作を妨げないよう、メインスレッドとは別の場所で呼んでください。
    ///
    /// - Parameters:
    ///   - name: 見つけた画像を見分けるための名前です。
    ///   - image: 印刷したものと同じ画像です。余白は除きます。
    ///   - width: 実物の幅です。単位はmです。画像までの距離は、この幅から求めます。
    public init(name: String, image: CGImage, width: Float) throws(ReferenceImageError) {
        guard width.isPositiveFinite else { throw .invalidWidth(width) }
        let pattern: ImagePattern?
        do { pattern = try ImagePattern(image, width: Double(width)) } catch { throw .drawingUnavailable(error as NSError) }
        guard let pattern else { throw .notDistinctive }
        self.name = name
        self.width = width
        height = width * Float(image.height) / Float(image.width)
        self.pattern = pattern
    }
}

/// 画像を登録できなかった理由です。
public enum ReferenceImageError: Error, Equatable, Sendable {
    /// 幅が、0より大きい有限の数ではありません。
    case invalidWidth(Float)
    /// 模様が少ないか、同じ模様の繰り返しか、回しても同じに見える模様のため、映像の中で見分けられません。画像のデータを読めないときも、これになります。
    case notDistinctive
    /// 模様を調べるための、縮めた画像を作れませんでした。空きメモリーが足りないときに起きます。値は、OSが報告した理由です。
    case drawingUnavailable(NSError)
}
