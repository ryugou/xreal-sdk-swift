@preconcurrency import AVFoundation
import CoreImage
import Foundation
import Testing
@testable import XrealEye

/// 録画したファイルを読み直して確かめます。
///
/// 録画を十数本も同時に行うと、OSの符号化が応答しなくなるため、1つずつ動かします。
@Suite(.serialized)
struct EyeRecorderTests {
    private static let start = CMTime(value: 100, timescale: 1)

    private static func time(_ index: Int) -> CMTime {
        start + CMTime(value: CMTimeValue(index), timescale: 30)
    }

    @Test func 渡した時刻に合わせてコマを書き込む() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url)
        let (first, second) = (try TestPicture.split(), try TestPicture.split(left: .blue, right: .red))
        // 途中は、映像が途切れたときのようにコマを渡しません。
        let indexes = Array(0..<10) + Array(24..<30)
        for index in indexes { await recorder.appendAndWait(index < 10 ? first : second, at: Self.time(index)) }
        await recorder.appendAndWait(first, at: Self.time(20)) // 時刻が戻ったコマは書き込みません。
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.audio == nil)
        #expect(movie.frames.count == indexes.count)
        for (frame, index) in zip(movie.frames, indexes) { #expect(abs(frame.time - Double(index) / 30) < 0.002) }
        #expect(abs(movie.duration - 1) < 0.01)
        #expect(movie.frames.first?.shows(left: .red, right: .blue) == true)
        #expect(movie.frames.last?.shows(left: .blue, right: .red) == true)
    }

    @Test(arguments: [(EyeRecordingResolution.high, 1280, 720), (.medium, 960, 540), (.low, 640, 360)])
    func 選んだ大きさに収め余白を黒にし中間の色も保つ(resolution: EyeRecordingResolution, width: Int, height: Int) async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: resolution)
        let (left, right) = (PixelColor(red: 200, green: 90, blue: 60), PixelColor(red: 40, green: 120, blue: 200))
        await recorder.appendAndWait(try TestPicture.split(left: left, right: right, width: 64, height: 64), at: Self.start)
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.size == CGSize(width: width, height: height))
        let picture = try #require(movie.frames.first?.picture)
        for (x, expected) in [(0.1, PixelColor.black), (0.3, left), (0.7, right), (0.9, .black)] {
            let color = try #require(PixelProbe.color(in: picture, x: Int(Double(width) * x), y: height / 2))
            #expect(color.isClose(to: expected, tolerance: 8))
        }
    }

    @Test func 大きさを変えても色の解釈が変わらない() async throws {
        let color = PixelColor(red: 200, green: 90, blue: 60)
        let picture = try TestPicture.split(left: color, right: color, width: 1280, height: 720)
        // 小さい映像を復号すると、古い規格の色として届きます。
        CVBufferSetAttachment(picture, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_SMPTE_C, .shouldPropagate)
        CVBufferSetAttachment(picture, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(picture, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
        var colors: [PixelColor] = []
        for resolution in [EyeRecordingResolution.high, .medium, .low] {
            let file = TemporaryFile()
            let recorder = try EyeRecorder(to: file.url, resolution: resolution)
            await recorder.appendAndWait(picture, at: Self.start)
            try await recorder.finish()
            let recorded = try #require(try await Movie(file.url).frames.first?.picture)
            colors.append(try #require(PixelProbe.color(in: recorded, x: 100, y: 100)))
        }
        #expect(colors.allSatisfy { $0.isClose(to: colors[0], tolerance: 2) })
    }

    @Test func 重ねた画像を映像と同じ範囲で書き込む() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low) { camera, _ in
            // 原点は左下です。上半分だけに、映像の範囲を超える白い画像を重ねます。
            CIImage(color: .white).cropped(to: CGRect(x: -100, y: camera.extent.midY, width: 1000, height: 1000)).composited(over: camera)
        }
        await recorder.appendAndWait(try TestPicture.split(width: 64, height: 64), at: Self.start)
        try await recorder.finish()
        let picture = try #require(try await Movie(file.url).frames.first?.picture)
        let white = PixelColor(red: 255, green: 255, blue: 255)
        for (x, y, expected) in [(200, 90, white), (440, 90, white), (200, 270, .red), (440, 270, .blue), (40, 90, .black), (600, 270, .black)] {
            #expect(try #require(PixelProbe.color(in: picture, x: x, y: y)).isClose(to: expected, tolerance: 24))
        }
    }

    @Test func 重ねる画像をそのコマに合わせて作れる() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low) { camera, frame in
            // 後のコマほど、左から広く白で覆います。
            let width = camera.extent.width * CGFloat(frame.capturedAt) / 4
            return CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: width, height: camera.extent.height)).composited(over: camera)
        }
        let picture = try TestPicture.split(left: .blue, right: .blue)
        for index in 0..<5 { await recorder.appendAndWait(picture, capturedAt: UInt64(index), at: Self.time(index)) }
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.frames.count == 5)
        for (index, frame) in movie.frames.enumerated() {
            for column in 0..<4 {
                let color = try #require(PixelProbe.color(in: frame.picture, x: 80 + column * 160, y: 180))
                #expect(color.isClose(to: column < index ? PixelColor(red: 255, green: 255, blue: 255) : .blue, tolerance: 24))
            }
        }
    }

    /// 1つ目の形式で始め、途中から2つ目の形式に変えます。
    @Test(arguments: [(TestSound.Format(48_000, 1), TestSound.Format(48_000, 1)), (.init(48_000, 1), .init(16_000, 2)), (.init(44_100, 2), .init(48_000, 4))])
    func 音声を途中で形式が変わっても映像と同じ時刻に書き込む(before: TestSound.Format, after: TestSound.Format) async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low, includesAudio: true)
        let picture = try TestPicture.split()
        // 1秒間のうち、0.3秒から音を鳴らします。映像より前の音声は使われません。
        for index in -10..<30 {
            if index >= 0 { await recorder.appendAndWait(picture, at: Self.time(index)) }
            let sound = try TestSound.sine(frequency: 440, amplitude: index < 9 ? 0 : 0.5, format: index < 18 ? before : after, index: index)
            try await recorder.appendAndWait(sound, at: Self.time(index))
        }
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.frames.count == 30)
        #expect(abs(movie.duration - 1) < 0.01)
        let audio = try #require(movie.audio)
        #expect(audio.sampleRate == 48_000)
        #expect(audio.channels.count == 2)
        for channel in audio.channels {
            #expect(channel.level(0.05, 0.25) < 0.01)
            for (from, to) in [(0.35, 0.55), (0.65, 0.95)] {
                #expect(abs(channel.level(from, to) - 0.5 / 2.0.squareRoot()) < 0.03)
                #expect(abs(channel.frequency(from, to) - 440) < 10)
            }
        }
    }

    @Test func 直せない形式の音声は理由を返し続きから書き込む() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low, includesAudio: true)
        let picture = try TestPicture.split()
        let unsupported = EyeRecordingError.audioConversionFailed(NSError(status: kAudioFormatUnsupportedDataFormatError))
        for index in 0..<30 {
            await recorder.appendAndWait(picture, at: Self.time(index))
            if (10..<20).contains(index) {
                let sound = try TestSound.silence(format: .init(index < 15 ? 0 : 1, 1))
                await #expect(throws: unsupported) { try await recorder.appendAndWait(sound, at: Self.time(index)) }
            } else {
                let sound = try TestSound.sine(frequency: 440, amplitude: 0.5, format: .init(48_000, 1), index: index)
                try await recorder.appendAndWait(sound, at: Self.time(index))
            }
        }
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.frames.count == 30)
        for channel in try #require(movie.audio).channels {
            #expect(channel.level(0.05, 0.3) > 0.3)
            #expect(channel.level(0.37, 0.63) < 0.01)
            #expect(channel.level(0.7, 0.95) > 0.3)
        }
    }

    @Test func 音声を含めない録画に渡した音声と時刻のない音声は理由を返す() async throws {
        let sound = try TestSound.sine(frequency: 440, amplitude: 0.5, format: .init(48_000, 1), index: 0)
        let files = [TemporaryFile(), TemporaryFile()]
        let silent = try EyeRecorder(to: files[0].url, resolution: .low)
        #expect(throws: EyeRecordingError.audioNotIncluded) { try silent.append(sound, at: AVAudioTime(hostTime: 1)) }
        let recorder = try EyeRecorder(to: files[1].url, resolution: .low, includesAudio: true)
        #expect(throws: EyeRecordingError.invalidAudioTime) { try recorder.append(sound, at: AVAudioTime(sampleTime: 0, atRate: 48_000)) }
        // どちらの録画も、そのまま続きます。
        for (recorder, file) in zip([silent, recorder], files) {
            await recorder.appendAndWait(try TestPicture.split(), at: Self.start)
            try await recorder.finish()
            #expect(try await Movie(file.url).frames.count == 1)
        }
    }

    @Test(arguments: [15, 75]) func 音声が途切れた間は無音になり続きは渡した時刻に聞こえる(count: Int) async throws {
        let audio = try await recordSound(missing: Array(15..<(15 + count)))
        let gap = Double(count) / 30
        for channel in audio.channels {
            #expect(channel.level(0.05, 0.45) > 0.05)
            #expect(channel.level(0.55, 0.45 + gap) < 0.01)
            #expect(channel.level(0.55 + gap, 0.95 + gap) > 0.3)
        }
    }

    @Test func 短い音声が何度も抜けても続きは渡した時刻に聞こえる() async throws {
        for channel in try await recordSound(missing: [10, 14, 18, 22, 26]).channels {
            let start = try #require(channel.values.firstIndex { abs($0) > 0.3 })
            #expect(abs(Double(start) / channel.sampleRate - 0.9) < 0.04)
        }
    }

    /// 30分の1秒ずつの音声のうち、`missing` の番号のものを抜いて録画します。最後に抜いたものの後の0.5秒だけ、大きな音にします。
    private func recordSound(missing: [Int]) async throws -> Sound {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low, includesAudio: true)
        let picture = try TestPicture.split()
        let resumed = try #require(missing.last) + 1
        for index in 0..<(resumed + 15) {
            await recorder.appendAndWait(picture, at: Self.time(index))
            guard !missing.contains(index) else { continue }
            let sound = try TestSound.sine(frequency: 440, amplitude: index < resumed ? 0.1 : 0.5, format: .init(48_000, 1), index: index)
            try await recorder.appendAndWait(sound, at: Self.time(index))
        }
        try await recorder.finish()
        return try #require(try await Movie(file.url).audio)
    }

    @Test func 音声が届かなくても映像を書き込む() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low, includesAudio: true)
        let picture = try TestPicture.split()
        for index in 0..<90 { await recorder.appendAndWait(picture, at: Self.time(index)) }
        try await recorder.finish()
        #expect(try await Movie(file.url).frames.count == 90)
    }

    @Test func 追いつかないときは古いコマから捨て途切れた映像で始めない() async throws {
        let file = TemporaryFile()
        let (drawing, gate) = (LockedBox(false), DispatchSemaphore(value: 0))
        let recorder = try EyeRecorder(to: file.url, resolution: .low) { camera, _ in
            drawing.mutate { $0 = true }
            gate.wait()
            return camera
        }
        let (old, new) = (try TestPicture.split(), try TestPicture.split(left: .blue, right: .red))
        recorder.append(EyeFrame(old), at: Self.time(0))
        #expect(await waitUntil { drawing.value })
        for index in 1..<20 { recorder.append(EyeFrame(index < 16 ? old : new), at: Self.time(index)) }
        for _ in 0..<20 { gate.signal() }
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.frames.count == 4)
        for (index, frame) in movie.frames.enumerated() {
            #expect(abs(frame.time - Double(index) / 30) < 0.002)
            #expect(frame.shows(left: .blue, right: .red))
        }
    }

    @Test func いくつものスレッドから同時に渡しても続きを書き込む() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low)
        let frame = EyeFrame(try TestPicture.split())
        await repeatConcurrently(5_000) { index in recorder.append(frame, at: Self.time(index % 10)) }
        await recorder.appendAndWait(try TestPicture.split(left: .blue, right: .red), at: Self.time(10))
        try await recorder.finish()
        #expect(try await Movie(file.url).frames.last?.shows(left: .blue, right: .red) == true)
    }

    @Test func 画像を作っている途中に渡した音声と終わりは渡した順に扱う() async throws {
        let file = TemporaryFile()
        let isComposing = LockedBox(false)
        let recorder = try EyeRecorder(to: file.url, resolution: .low, includesAudio: true) { image, _ in
            isComposing.mutate { $0 = true }
            Thread.sleep(forTimeInterval: 0.2)
            return image
        }
        recorder.append(EyeFrame(try TestPicture.split()), at: Self.time(0))
        #expect(await waitUntil { isComposing.value })
        for index in 0..<10 {
            let sound = try TestSound.sine(frequency: 440, amplitude: 0.5, format: .init(48_000, 1), index: index)
            try recorder.append(sound, at: AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(Self.time(index))))
        }
        await recorder.drain()
        recorder.append(EyeFrame(try TestPicture.split()), at: Self.time(10))
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.frames.count == 2)
        #expect(try #require(movie.audio?.channels.first).level(0.05, 0.25) > 0.3)
    }

    /// OSの画像の入れ物（`pixelBufferPool`）は、録画の始めに作り直されることがあり、使っている間に解放されると異常終了します。
    @Test func OSの画像の入れ物を取り出さずに描いて録画する() async throws {
        let selector = #selector(getter: AVAssetWriterInputPixelBufferAdaptor.pixelBufferPool)
        let getter = try #require(class_getInstanceMethod(AVAssetWriterInputPixelBufferAdaptor.self, selector))
        // 取り出せなくします。取り出す形だと、コマを1枚も書き込めません。
        let empty: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
        let original = method_setImplementation(getter, imp_implementationWithBlock(empty))
        defer { method_setImplementation(getter, original) }
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low)
        await recorder.appendAndWait(try TestPicture.split(), at: Self.start)
        try await recorder.finish()
        #expect(try await Movie(file.url).frames.count == 1)
    }

    @Test func 受信中の映像を作ってから終えるまで録画する() async throws {
        let (first, second) = (TemporaryFile(), TemporaryFile())
        let harness = try await EyeHarness()
        let recorder = try EyeRecorder(harness.client, to: first.url)
        harness.client.start()
        #expect(await harness.waitForLive(frames: 20))
        // 途中から、大きさの違う2つ目の録画を同時に始めます。
        let small = try EyeRecorder(harness.client, to: second.url, resolution: .low)
        #expect(await harness.waitForLive(frames: 20))
        try await small.finish()
        #expect(await harness.waitForLive(frames: 20))
        try await recorder.finish()
        _ = await harness.client.stopAndConfirm()
        let (long, short) = (try await Movie(first.url), try await Movie(second.url))
        #expect(recorder.url == first.url)
        // 符号化が追いつかないとコマが減るため、枚数ではなく長さで比べます。
        #expect(long.duration > short.duration + 0.5)
        #expect(short.duration > 0.3)
        #expect(short.size == CGSize(width: 640, height: 360))
        #expect((long.frames + short.frames).allSatisfy { $0.shows(left: .red, right: .blue) })
    }

    /// 始められなかった理由です。
    private func startFailure(at url: URL) -> NSError? {
        do {
            _ = try EyeRecorder(to: url)
        } catch {
            if case .cannotStart(let reason) = error { return reason }
        }
        return nil
    }

    @Test func すでにあるファイルを上書きしない() throws {
        let file = TemporaryFile()
        try Data("既存".utf8).write(to: file.url)
        let reason = try #require(startFailure(at: file.url))
        #expect((reason as? AVError)?.code == .fileAlreadyExists)
        #expect(try Data(contentsOf: file.url) == Data("既存".utf8))
    }

    @Test(arguments: [true, false]) func リンクの先には書かない(targetExists: Bool) throws {
        let (target, link) = (TemporaryFile(), TemporaryFile())
        if targetExists { try Data("既存".utf8).write(to: target.url) }
        try FileManager.default.createSymbolicLink(at: link.url, withDestinationURL: target.url)
        let reason = try #require(startFailure(at: link.url))
        #expect((reason as? AVError)?.code == .fileAlreadyExists)
        #expect(target.exists == targetExists)
        if targetExists { #expect(try Data(contentsOf: target.url) == Data("既存".utf8)) }
    }

    @Test func 書き込めない場所では始めず理由を失わない() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("movie.mp4")
        let reason = try #require(startFailure(at: missing))
        #expect((reason.domain, reason.code) != (AVFoundationErrorDomain, AVError.unknown.rawValue))
        let remote = try #require(URL(string: "https://example.com/movie.mp4"))
        #expect(throws: EyeRecordingError.invalidURL(remote)) { try EyeRecorder(to: remote) }
    }

    @Test func 書き込み先を調べられなければ始めず理由を返す() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        #expect((startFailure(at: folder.appendingPathComponent("movie.mp4")) as? CocoaError)?.code == .fileReadNoPermission)
    }

    @Test func 途中で書き込めなくなると理由を返しファイルを残さない() async throws {
        let log = PackageLog("EyeRecorder")
        let file = TemporaryFile()
        let recorder = try await EyeRecorder.broken(to: file.url)
        #expect(file.exists)
        let error = await recorder.finishFailure()
        guard case .writingFailed(let reason) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(reason.domain == AVFoundationErrorDomain)
        #expect(!file.exists)
        // 何度終えても、同じ理由を返します。
        #expect(await recorder.finishFailure() == error)
        try await log.expect([LoggedEvent(.error, "failed to write recording: \(reason.domain) \(reason.code)")])
    }

    @Test(arguments: [0, 5]) func 書き込む画像を作れなければ理由を返し途中が抜けた動画を残さない(count: Int) async throws {
        let (file, isBroken, undrawable) = (TemporaryFile(), LockedBox(false), try UndrawableImage.make())
        let recorder = try EyeRecorder(to: file.url, resolution: .low) { camera, _ in isBroken.value ? undrawable : camera }
        let picture = try TestPicture.split()
        for index in 0..<count { await recorder.appendAndWait(picture, at: Self.time(index)) }
        #expect(file.exists)
        // 続きのコマは、作れます。
        for (index, breaks) in [(count, true), (count + 1, false)] {
            recorder.queue.sync { isBroken.mutate { $0 = breaks } }
            recorder.append(EyeFrame(picture), at: Self.time(index))
        }
        let error = await recorder.finishFailure()
        guard case .writingFailed(let reason) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(reason.underlyingErrors.contains { ($0 as? CocoaError)?.code == .featureUnsupported }, "\(reason)")
        #expect(!file.exists)
        #expect(await recorder.finishFailure() == error)
    }

    @Test func 画像を作る処理が投げると録画をやめてその理由を返す() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url, resolution: .low) { _, _ in throw FirstPersonComposerError.cameraMissing }
        await recorder.appendAndWait(try TestPicture.split(), at: Self.start)
        #expect(await recorder.finishFailure() == .writingFailed(FirstPersonComposerError.cameraMissing as NSError))
        #expect(!file.exists)
    }

    @Test func 書き込めなくなったまま手放すと理由をログに出しファイルを残さない() async throws {
        let log = PackageLog("EyeRecorder")
        let file = TemporaryFile()
        var recorder: EyeRecorder? = try await .broken(to: file.url)
        #expect(file.exists)
        let reason = try #require(recorder?.writer.error) as NSError
        recorder = nil
        #expect(await waitUntil { !file.exists })
        #expect(try await log.count(of: LoggedEvent(.error, "failed to write recording: \(reason.domain) \(reason.code)")) == 1)
    }

    @Test func 途中までのファイルを消せなければ書き込めなかった理由と合わせて知らせる() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = try await EyeRecorder.broken(to: folder.appendingPathComponent("movie.mp4"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let error = await recorder.finishFailure()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        guard case .unfinishedFileRemains(let writing, let removal) = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(writing == recorder.writer.error as NSError?)
        #expect((removal as? CocoaError)?.code == .fileWriteNoPermission)
        #expect(FileManager.default.fileExists(atPath: recorder.url.path))
    }

    @Test func コマがなければ理由を返しファイルを残さない() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url)
        await #expect(throws: EyeRecordingError.noFrames) { try await recorder.finish() }
        #expect(!file.exists)
    }

    @Test func 受信が続いていても終えずに手放すとファイルを残さない() async throws {
        let file = TemporaryFile()
        let harness = try await EyeHarness()
        var recorder: EyeRecorder? = try EyeRecorder(harness.client, to: file.url)
        harness.client.start()
        #expect(await harness.waitForLive(frames: 10))
        #expect(recorder != nil)
        #expect(file.exists)
        recorder = nil
        #expect(await waitUntil { !file.exists })
        #expect(await harness.waitForLive(frames: 5))
        _ = await harness.client.stopAndConfirm()
    }

    @Test func 終えた後のコマは書き込まず何度終えても同じ結果を返す() async throws {
        let file = TemporaryFile()
        let recorder = try EyeRecorder(to: file.url)
        await recorder.appendAndWait(try TestPicture.split(), at: Self.time(0))
        async let first: Void = recorder.finish()
        async let second: Void = recorder.finish()
        _ = try await (first, second)
        recorder.append(EyeFrame(try TestPicture.split()), at: Self.time(30))
        try await recorder.finish()
        let movie = try await Movie(file.url)
        #expect(movie.frames.count == 1)
        #expect(abs(movie.duration - 1.0 / 30) < 0.002)
    }

    @Test func 始まりと終わりをログに出す() async throws {
        let log = PackageLog("EyeRecorder")
        let (file, empty) = (TemporaryFile(), TemporaryFile())
        let recorder = try EyeRecorder(to: file.url)
        await recorder.appendAndWait(try TestPicture.split(), at: Self.time(0))
        try await recorder.finish()
        await #expect(throws: EyeRecordingError.noFrames) { try await EyeRecorder(to: empty.url).finish() }
        _ = try EyeRecorder(to: empty.url)
        let expected = [
            LoggedEvent(.notice, "recording started"),
            LoggedEvent(.notice, "recording finished"),
            LoggedEvent(.error, "failed to record: noFrames"),
            LoggedEvent(.notice, "recording discarded"),
        ]
        try await log.expect(expected)
    }
}
