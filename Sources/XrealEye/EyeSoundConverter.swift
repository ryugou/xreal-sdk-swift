@preconcurrency import AVFoundation
import Foundation

/// 録画する音声を、決まった形式の複製に直します。
///
/// 音声の形式は、イヤホンの抜き差しなどで録音中にも変わります。そのまま書き込むと、映像も含めて録画全体が失敗します。
final class EyeSoundConverter: @unchecked Sendable {
    static let sampleRate = 48_000.0
    static let channels = 2
    /// 変換した音声を受け取る入れ物に、見込みの長さより余分に持たせる量です。
    private static let spareCapacity = 64.0
    /// 一度に作る無音の長さ（秒）の上限です。長く途切れても、メモリーを使いすぎないようにします。
    private static let longestSilence = 1.0

    private let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(channels), interleaved: true)
    private let lock = NSLock()
    /// `lock` で守ります。
    private var converter: AVAudioConverter?

    /// 1つだけのチャンネルは左右の両方に使います。3つ目以降のチャンネルは使いません。
    ///
    /// - Returns: 書き込む音声がまだたまっていなければ `nil` です。
    func sample(from buffer: AVAudioPCMBuffer, at time: CMTime) throws -> CMSampleBuffer? {
        let converted = try lock.withLock { try convert(buffer) }
        return converted.frameLength > 0 ? try Self.sample(of: converted, at: time) : nil
    }

    /// 途切れた間を、始めから埋める無音です。
    func silence(from start: CMTime, to end: CMTime) throws -> CMSampleBuffer {
        let count = AVAudioFrameCount((min((end - start).seconds, Self.longestSilence) * Self.sampleRate).rounded())
        guard let format, let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
              let values = sound.floatChannelData?[0] else { throw NSError(status: kAudio_MemFullError) }
        sound.frameLength = count
        values.update(repeating: 0, count: Int(count) * Self.channels)
        return try Self.sample(of: sound, at: start)
    }

    private static func sample(of sound: AVAudioPCMBuffer, at time: CMTime) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var created: CMSampleBuffer?
        var status = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: sound.format.formatDescription, sampleCount: CMItemCount(sound.frameLength),
            sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
            sampleBufferOut: &created)
        guard let sample = created else { throw NSError(status: status) }
        status = CMSampleBufferSetDataBufferFromAudioBufferList(
            sample, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0,
            bufferList: sound.audioBufferList)
        guard status == noErr else { throw NSError(status: status) }
        return sample
    }

    private func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if converter?.inputFormat != buffer.format {
            converter = format.flatMap { AVAudioConverter(from: buffer.format, to: $0) }
            // 左右の決まりがない形式は、割り当てを指定しないと無音になります。
            converter?.channelMap = [0, buffer.format.channelCount > 1 ? 1 : 0]
        }
        // 変換の端数で、前の回の残りが加わることがあるため、少し余分に受け取れるようにします。
        let length = (Double(buffer.frameLength) * Self.sampleRate / buffer.format.sampleRate + Self.spareCapacity).rounded(.up)
        // 1秒に0回の音の値を持つ形式からも、`AVAudioConverter` は作れます。直した後の長さは、数で表せません。
        guard let converter, let capacity = AVAudioFrameCount(exactly: length) else {
            throw NSError(status: kAudioFormatUnsupportedDataFormatError)
        }
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else {
            throw NSError(status: kAudio_MemFullError)
        }
        nonisolated(unsafe) var input: AVAudioPCMBuffer? = buffer // `convert` が戻るまでの間だけ、同じスレッドで使います。
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            defer { input = nil }
            status.pointee = input == nil ? .noDataNow : .haveData
            return input
        }
        if status == .error { throw error ?? NSError(status: kAudioConverterErr_UnspecifiedError) }
        return output
    }
}
