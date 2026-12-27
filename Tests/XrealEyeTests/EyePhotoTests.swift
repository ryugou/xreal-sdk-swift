import CoreVideo
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import XrealEye

/// コマを写真のファイルにした結果を、読み直して確かめます。
struct EyePhotoTests {
    @Test(arguments: [(EyePhotoFormat.jpeg(quality: 0.9), UTType.jpeg), (.heic(quality: 0.9), .heic), (.png, .png)])
    func 指定した形式で大きさと色と撮影の日時を書き込む(format: EyePhotoFormat, type: UTType) throws {
        let date = Date(timeIntervalSince1970: 1_766_466_245.678)
        let photo = try Photo(Self.frame(try TestPicture.split(width: 64, height: 32), at: date).photo(as: format))
        #expect(photo.type == type)
        #expect(photo.image.width == 64 && photo.image.height == 32)
        #expect(PixelProbe.matches(try TestPicture.drawing(of: photo.image), left: .red, right: .blue, tolerance: 12))
        #expect(abs(try photo.captureDate().timeIntervalSince(date)) < 0.002)
    }

    @Test func 画質を下げるとデータが小さくなる() throws {
        let frame = Self.frame(try TestPicture.noise(width: 128, height: 128))
        #expect(try frame.photo(as: .jpeg(quality: 0.2)).count < frame.photo(as: .jpeg(quality: 0.9)).count)
    }

    @Test(arguments: [-0.1, 1.1, .infinity])
    func 画質が0から1の範囲になければ拒む(quality: Double) throws {
        let frame = Self.frame(try TestPicture.split())
        #expect(throws: EyePhotoError.invalidQuality(quality)) { try frame.photo(as: .jpeg(quality: quality)) }
        #expect(throws: EyePhotoError.invalidQuality(quality)) { try frame.photo(as: .heic(quality: quality)) }
        #expect(throws: EyePhotoError.self) { try frame.photo(as: .jpeg(quality: .nan)) }
    }

    @Test func 受信中だけ最新のコマを取り出して写真にできる() async throws {
        let harness = try await EyeHarness()
        #expect(harness.client.latestFrame == nil)
        harness.client.start()
        #expect(await harness.waitForLive())
        let frame = try #require(harness.client.latestFrame)
        let photo = try Photo(frame.photo(as: .png))
        #expect(photo.image.width == CVPixelBufferGetWidth(frame.pixelBuffer))
        #expect(PixelProbe.matches(try TestPicture.drawing(of: photo.image), left: .red, right: .blue))
        _ = await harness.client.stopAndConfirm()
        #expect(harness.client.latestFrame == nil)
    }

    private static func frame(_ picture: CVPixelBuffer, at date: Date = Date()) -> EyeFrame {
        EyeFrame(pixelBuffer: picture, receivedAt: date, sequence: 1)
    }
}

/// 書き出した写真を読み直した結果です。
private struct Photo {
    let type: UTType?
    let image: CGImage
    private let exif: [CFString: Any]

    init(_ data: Data) throws {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        exif = try #require(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
    }

    func captureDate() throws -> Date {
        let parts = [kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifSubsecTimeOriginal, kCGImagePropertyExifOffsetTimeOriginal]
        let text = try parts.map { try #require(exif[$0] as? String) }.joined(separator: " ")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss SSS xxx"
        return try #require(formatter.date(from: text))
    }
}
