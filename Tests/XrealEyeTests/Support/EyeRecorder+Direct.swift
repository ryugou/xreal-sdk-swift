@preconcurrency import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import XrealEye

extension EyeRecorder {
    /// 受信とはつながず、試験で渡したコマだけを書き込みます。
    convenience init(
        to url: URL, resolution: EyeRecordingResolution = .high, includesAudio: Bool = false,
        compose: (@Sendable (CIImage, EyeFrame) throws -> CIImage)? = nil
    ) throws(EyeRecordingError) {
        try self.init(EyeStreamClient { _ in }, to: url, resolution: resolution, includesAudio: includesAudio, compose: compose)
    }

    // 試験は実際の速さより速く進むため、前に渡した分を書き込み終え、次の準備が整うのを待ってから渡し、書き込みが終わるまで待ちます。

    func appendAndWait(_ picture: CVPixelBuffer, capturedAt: UInt64 = 0, at time: CMTime) async {
        await drain()
        _ = await waitUntil { video.isReadyForMoreMediaData }
        append(EyeFrame(picture, capturedAt: capturedAt), at: time)
        await drain()
    }

    /// 時刻を確かめずに、コマを書き込みに渡します。
    func appendDirectly(_ picture: CVPixelBuffer, at time: CMTime) throws {
        let sample = try CMSampleBuffer(
            imageBuffer: picture, formatDescription: CMVideoFormatDescription(imageBuffer: picture),
            sampleTiming: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid))
        _ = queue.sync { video.append(sample) }
    }

    func appendAndWait(_ sound: AVAudioPCMBuffer, at time: CMTime) async throws(EyeRecordingError) {
        await drain()
        _ = await waitUntil { audio?.isReadyForMoreMediaData == true }
        try append(sound, at: AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(time)))
        await drain()
    }

    /// 渡した分の書き込みが終わるまで待ちます。
    func drain() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }

    /// 途中で書き込めなくなった録画です。空き容量が足りないときなどの代わりに、時刻が戻ったコマを直接渡して、書き込みを失敗させます。
    static func broken(to url: URL) async throws -> EyeRecorder {
        let recorder = try EyeRecorder(to: url)
        let picture = try TestPicture.split()
        var time = CMTime(value: 100, timescale: 1)
        await recorder.appendAndWait(picture, at: time)
        try recorder.appendDirectly(picture, at: time - CMTime(value: 1, timescale: 3))
        // 失敗したことは、続きのコマを渡してから分かります。
        try #require(await waitUntil {
            time = time + CMTime(value: 1, timescale: 30)
            recorder.append(EyeFrame(picture), at: time)
            return recorder.writer.status == .failed
        })
        return recorder
    }

    /// 終えたときに投げた誤りです。
    func finishFailure() async -> EyeRecordingError? {
        do {
            try await finish()
            return nil
        } catch {
            return error
        }
    }
}

extension EyeFrame {
    init(_ picture: CVPixelBuffer, capturedAt: UInt64 = 0) {
        self.init(pixelBuffer: picture, receivedAt: Date(), capturedAt: capturedAt, sequence: 1)
    }
}
