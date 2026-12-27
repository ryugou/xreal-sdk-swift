@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import XrealEye

/// 試験の間だけ使うファイルです。使い終わると消えます。
final class TemporaryFile: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// 読み直した動画です。
struct Movie {
    struct Frame {
        let time: Double
        let picture: CVPixelBuffer

        func shows(left: PixelColor, right: PixelColor) -> Bool {
            PixelProbe.matches(picture, left: left, right: right)
        }
    }

    let size: CGSize
    let duration: Double
    let frames: [Frame]
    let audio: Sound?

    init(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        duration = try await asset.load(.duration).seconds
        let video = try #require(try await asset.loadTracks(withMediaType: .video).first)
        size = try await video.load(.naturalSize)
        frames = try await Self.read(video, of: asset, settings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            .map { Frame(time: $0.presentationTimeStamp.seconds, picture: try #require($0.imageBuffer)) }
        if let track = try await asset.loadTracks(withMediaType: .audio).first {
            let samples = try await Self.read(track, of: asset, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            ])
            audio = try Sound(samples, format: try #require(try await track.load(.formatDescriptions).first))
        } else {
            audio = nil
        }
    }

    /// 読み込みは、呼んだスレッドを止めます。同時に動く試験がスレッドを使い切らないように、専用のキューで順に行います。
    private static let reading = DispatchQueue(label: "movie.read")

    private static func read(_ track: AVAssetTrack, of asset: AVAsset, settings: [String: any Sendable]) async throws -> [CMSampleBuffer] {
        try await withCheckedThrowingContinuation { continuation in
            reading.async {
                continuation.resume(with: Result {
                    let reader = try AVAssetReader(asset: asset)
                    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
                    reader.add(output)
                    reader.startReading()
                    var samples: [CMSampleBuffer] = []
                    while let sample = output.copyNextSampleBuffer() {
                        if sample.numSamples > 0 { samples.append(sample) }
                    }
                    if let error = reader.error { throw error }
                    return samples
                })
            }
        }
    }
}

/// 動画から読んだ音声です。
struct Sound {
    struct Channel {
        let sampleRate: Double
        /// 動画の始まりを0とした、1つ1つの音の値です。音のない区間は0です。
        fileprivate(set) var values: [Float] = []

        /// 区間の音の大きさ（実効値）です。
        func level(_ from: Double, _ to: Double) -> Double {
            let part = slice(from, to)
            return (part.reduce(0) { $0 + Double($1 * $1) } / Double(max(part.count, 1))).squareRoot()
        }

        /// 区間の音の高さです。値の符号が変わる回数から求めます。
        func frequency(_ from: Double, _ to: Double) -> Double {
            let part = slice(from, to)
            return Double(zip(part, part.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count) / 2 / (to - from)
        }

        private func slice(_ from: Double, _ to: Double) -> ArraySlice<Float> {
            values[(Int(from * sampleRate)..<Int(to * sampleRate)).clamped(to: 0..<values.count)]
        }
    }

    let sampleRate: Double
    let channels: [Channel]

    init(_ samples: [CMSampleBuffer], format: CMFormatDescription) throws {
        let description = try #require(CMAudioFormatDescriptionGetStreamBasicDescription(format)).pointee
        let count = Int(description.mChannelsPerFrame)
        var channels = [Channel](repeating: Channel(sampleRate: description.mSampleRate), count: count)
        for sample in samples {
            let start = max(Int((sample.presentationTimeStamp.seconds * description.mSampleRate).rounded()), 0)
            let values = try #require(sample.dataBuffer).dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            for index in values.indices {
                let (position, channel) = (start + index / count, index % count)
                let missing = position + 1 - channels[channel].values.count
                if missing > 0 { channels[channel].values += [Float](repeating: 0, count: missing) }
                channels[channel].values[position] = values[index]
            }
        }
        sampleRate = description.mSampleRate
        self.channels = channels
    }
}

/// 試験用の音です。
enum TestSound {
    struct Format: Sendable {
        let sampleRate: Double
        let channels: Int

        init(_ sampleRate: Double, _ channels: Int) {
            (self.sampleRate, self.channels) = (sampleRate, channels)
        }

        /// 3つ以上のときは、左右の決まりがない形式にします。
        fileprivate var audio: AVAudioFormat? {
            guard channels > 2 else { return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)) }
            return AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | AudioChannelLayoutTag(channels))
                .map { AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: $0) }
        }
    }

    /// 値を1,600個持つ、音のない音声です。1秒あたりの値の数が決まっていない形式でも作れます。
    static func silence(format: Format) throws -> AVAudioPCMBuffer {
        let audio = try #require(format.audio)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: 1600))
        buffer.frameLength = 1600
        return buffer
    }

    /// 30分の1秒の正弦波です。続きの番号を渡すと、つながった音になります。
    static func sine(frequency: Double, amplitude: Double, format: Format, index: Int) throws -> AVAudioPCMBuffer {
        let count = Int(format.sampleRate / 30)
        let audio = try #require(format.audio)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = AVAudioFrameCount(count)
        let channels = try #require(buffer.floatChannelData)
        for channel in 0..<format.channels {
            for position in 0..<count {
                let seconds = Double(index) / 30 + Double(position) / format.sampleRate
                channels[channel][position] = Float(amplitude * sin(2 * .pi * frequency * seconds))
            }
        }
        return buffer
    }
}
