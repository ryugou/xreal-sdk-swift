import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

/// 写真のファイルの形式です。画質は0から1で、大きいほどきれいになり、データも大きくなります。
public enum EyePhotoFormat: Equatable, Sendable {
    /// ほとんどの環境で開ける形式です。
    case jpeg(quality: Double)
    /// 同じ画質なら、JPEGより小さくなる形式です。
    case heic(quality: Double)
    /// 画質が落ちない形式です。
    case png
}

/// コマを写真にできなかった理由です。
public enum EyePhotoError: Error, Equatable, Sendable {
    /// 画質が0から1の範囲にありません。
    case invalidQuality(Double)
    /// コマの画像を読めませんでした。
    case imageUnavailable(OSStatus)
    /// この機器で、指定した形式に書き出せませんでした。
    case encodingFailed(EyePhotoFormat)
}

extension EyeFrame {
    /// コマを、写真のファイルのデータにします。撮影の日時として ``receivedAt`` を書き込みます。
    ///
    /// 変換には時間がかかります。画面の操作を妨げないよう、メインスレッドとは別の場所で呼んでください。
    ///
    /// - Parameter format: ファイルの形式です。
    /// - Returns: 写真のファイルの中身です。そのままファイルや写真アプリに保存できます。
    public func photo(as format: EyePhotoFormat = .jpeg(quality: 0.9)) throws(EyePhotoError) -> Data {
        let options = try format.encodingOptions()
        var created: CGImage?
        let status = VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &created)
        guard status == noErr, let image = created else { throw .imageUnavailable(status) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil) else {
            throw .encodingFailed(format)
        }
        let properties = options.merging(Self.captureDate(receivedAt)) { option, _ in option }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .encodingFailed(format) }
        return data as Data
    }

    /// 撮影の日時です。Exifの決まりに合わせ、撮った場所の時刻と、協定世界時との差に分けて書きます。
    private static func captureDate(_ date: Date) -> [CFString: Any] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let text = { (pattern: String) in
            formatter.dateFormat = pattern
            return formatter.string(from: date)
        }
        let exif = [
            kCGImagePropertyExifDateTimeOriginal: text("yyyy:MM:dd HH:mm:ss"),
            kCGImagePropertyExifSubsecTimeOriginal: text("SSS"),
            kCGImagePropertyExifOffsetTimeOriginal: text("xxx"),
        ]
        return [kCGImagePropertyExifDictionary: exif]
    }
}

extension EyePhotoFormat {
    fileprivate var type: UTType {
        switch self {
        case .jpeg: .jpeg
        case .heic: .heic
        case .png: .png
        }
    }

    fileprivate func encodingOptions() throws(EyePhotoError) -> [CFString: Any] {
        switch self {
        case .jpeg(let quality), .heic(let quality):
            guard (0...1).contains(quality) else { throw .invalidQuality(quality) }
            return [kCGImageDestinationLossyCompressionQuality: quality]
        case .png:
            return [:]
        }
    }
}
