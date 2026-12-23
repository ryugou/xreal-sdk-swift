@preconcurrency import AVFoundation
import Testing
@testable import XrealEye

/// 録画する音声の変換を、いくつものスレッドから使えることを確かめます。変換した音は、録画したファイルで確かめます。
struct EyeSoundConverterTests {
    @Test func 形式の違う音声と無音を同時に作っても混ざらない() async throws {
        let converter = EyeSoundConverter()
        let sounds = try [TestSound.Format(48_000, 1), .init(16_000, 2), .init(44_100, 2)].map {
            try TestSound.sine(frequency: 440, amplitude: 0.5, format: $0, index: 0)
        }
        let failures = LockedBox(0)
        await repeatConcurrently(1_000) { index in
            let sample = index % 4 == 3
                ? try? converter.silence(from: .zero, to: CMTime(value: 1, timescale: 30))
                : try? converter.sample(from: sounds[index % 4], at: .zero)
            guard let sample, abs(sample.duration.seconds - 1.0 / 30) < 0.005 else { return failures.mutate { $0 += 1 } }
        }
        #expect(failures.value == 0)
    }
}
