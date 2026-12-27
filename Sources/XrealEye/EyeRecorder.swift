@preconcurrency import AVFoundation
import CoreImage
import Foundation

/// 録画する映像の大きさです。
public enum EyeRecordingResolution: Sendable {
    /// 1280×720です。
    case high
    /// 960×540です。
    case medium
    /// 640×360です。
    case low

    var size: CGSize {
        switch self {
        case .high: CGSize(width: 1280, height: 720)
        case .medium: CGSize(width: 960, height: 540)
        case .low: CGSize(width: 640, height: 360)
        }
    }
}

/// 録画できなかった理由です。
public enum EyeRecordingError: Error, Equatable, Sendable {
    /// ファイルの場所ではないURLです。
    case invalidURL(URL)
    /// 録画を始められませんでした。同じ名前のファイルかリンクがあるとき（`AVError.fileAlreadyExists`）や、書き込み先のフォルダがないときに起きます。
    case cannotStart(NSError)
    /// コマを1枚も書き込まないまま終えました。ファイルは残りません。
    case noFrames
    /// 途中で書き込めなくなりました。空き容量が足りないとき、録画中にアプリが背面に移ったとき、書き込む画像を作れなかったときに起きます。画像を作る `compose` が投げたときは、その理由です。ファイルは残りません。
    case writingFailed(NSError)
    /// 途中で書き込めなくなり、途中までのファイルも消せませんでした。``EyeRecorder/url`` に、再生できないファイルが残っています。書き込めなくなった理由と、消せなかった理由が付きます。
    case unfinishedFileRemains(writing: NSError, removal: NSError)
    /// 音声を含めない録画に、音声を渡しました。`includesAudio` を `true` にして録画を始めてください。
    case audioNotIncluded
    /// 音声の時刻に、ホスト時計の時刻がありません。
    case invalidAudioTime
    /// 音声を、動画に入れる形に直せませんでした。対応していない形式のときや、メモリーが足りないときに起きます。
    case audioConversionFailed(NSError)
}

/// 受信中の映像を、動画（MP4、H.264）のファイルに書き込みます。
///
/// 作るとすぐに録画を始めます。最初に届いたコマが、動画の始まりです。映像が途切れている間は、直前のコマが続きます。
///
/// 終えるときは ``finish()`` を呼びます。呼ばずに手放すと、途中までのファイルを消します。
public final class EyeRecorder: @unchecked Sendable {
    /// 書き込みを待つコマの上限です。追いつかないときは、超えた分を古いコマから捨て、遅れをためません。
    private static let maxWaitingFrames = 4
    /// 1コマの長さです。最後のコマを表示しておく長さと、映像と音声がずれてもよい長さに使います。
    private static let frameDuration = CMTime(value: 1, timescale: 30)
    private static let log = EventLog("EyeRecorder")

    /// 書き込むファイルの場所です。
    public let url: URL

    private let size: CGSize
    private let compose: (@Sendable (CIImage, EyeFrame) throws -> CIImage)?
    private let sounds = EyeSoundConverter()
    private let lock = NSLock()
    /// `lock` で守ります。
    private var waiting: [(frame: EyeFrame, time: CMTime)] = []

    let queue = DispatchQueue(label: "eye.record", qos: .userInitiated)
    let video: AVAssetWriterInput
    let audio: AVAssetWriterInput?

    // 以下は `queue` の中だけで使います。
    let writer: AVAssetWriter
    private let pictures: AVAssetWriterInputPixelBufferAdaptor
    /// 描いた画像の入れ物です。`pictures.pixelBufferPool` は使いません。録画の始めにOSが作り直すことがあり、使っている間に解放されると異常終了します。
    private let buffers = PictureBuffers()
    private lazy var context = CIContext()
    private var hasRendered = false
    private var startTime: CMTime?
    private var lastTime = CMTime.negativeInfinity
    /// 書き込んだ音声が、動画の中で終わる時刻です。
    private var soundEnd: CMTime?
    /// 書き込む画像か無音を作れず、書き込みをやめた理由です。
    private var failure: NSError?
    private var closing: [@Sendable (Result<Void, EyeRecordingError>) -> Void] = []
    /// 録画の結果です。始められなかったときと、終えた後だけ入ります。
    private var result: Result<Void, EyeRecordingError>?

    /// 録画を始めます。
    ///
    /// - Parameters:
    ///   - client: 映像を受け取る受信です。録画するだけでは受信を始めません。
    ///   - url: 作るファイルの場所です。すでにファイルかリンクがあるときは、触れずに ``EyeRecordingError/cannotStart(_:)`` を投げます。
    ///   - resolution: 動画の大きさです。縦横の比が違うコマは、全体を収めて余白を黒にします。
    ///   - includesAudio: 音声も書き込むかどうかです。書き込むときは、``append(_:at:)`` で音声を渡します。
    ///   - compose: 書き込む画像を、コマごとに作ります。仮想の映像を重ねるときに使います。映像の画像と、そのコマを受け取ります。映像と同じ範囲を書き込みます。録画のためのキューから順に呼びます。投げると録画をやめ、``finish()`` が ``EyeRecordingError/writingFailed(_:)`` で理由を返します。
    public init(
        _ client: EyeStreamClient, to url: URL, resolution: EyeRecordingResolution = .high, includesAudio: Bool = false,
        compose: (@Sendable (CIImage, EyeFrame) throws -> CIImage)? = nil
    ) throws(EyeRecordingError) {
        guard url.isFileURL else { throw .invalidURL(url) }
        self.url = url
        size = resolution.size
        self.compose = compose
        do {
            try Self.refuseExistingItem(at: url)
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw .cannotStart(error as NSError)
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            // 書き込まないと、小さい映像の色が古い規格で解釈され、ずれます。
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        if includesAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: EyeSoundConverter.sampleRate,
                AVNumberOfChannelsKey: EyeSoundConverter.channels,
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        guard writer.startWriting() else {
            // 同じ場所にあるのは、ほかで作られたファイルです。結果を入れて、手放しても消さないようにします。
            let error = EyeRecordingError.cannotStart(writerError)
            result = .failure(error)
            throw error
        }
        client.recorders.add(self)
        Self.log.notice("recording started")
    }

    /// すでに何かあれば、リンクも含めて断ります。`AVAssetWriter` は、先に何もないリンクを断らず、リンクの先に新しいファイルを作ります。
    private static func refuseExistingItem(at url: URL) throws {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        } catch CocoaError.fileReadNoSuchFile {
            return
        }
        throw AVError(.fileAlreadyExists)
    }

    deinit {
        guard result == nil else { return }
        do {
            try discardFile()
            Self.log.notice("recording discarded")
        } catch {
            Self.log.failed(to: "remove unfinished recording", error)
        }
    }

    /// コマを書き込みます。渡した時刻に合わせて再生されます。
    func append(_ frame: EyeFrame, at time: CMTime) {
        lock.withLock {
            waiting.append((frame, time))
            if waiting.count > Self.maxWaitingFrames { waiting.removeFirst() }
        }
        queue.async { [self] in writeNextFrame() }
    }

    /// 音声を書き込みます。`AVAudioNode` の `installTap` で受け取った値を、そのまま渡せます。`includesAudio` を `true` にして始めた録画で使います。
    ///
    /// 途中で形式が変わっても書き込めます。途切れた間は無音になり、続きは、渡した時刻に合わせて再生されます。最初のコマが届く前の音声は書き込みません。
    ///
    /// 書き込めない音声では、理由を投げます。録画は、そのまま続きます。
    public func append(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime) throws(EyeRecordingError) {
        guard audio != nil else { throw .audioNotIncluded }
        guard time.isHostTimeValid else { throw .invalidAudioTime }
        let converted: CMSampleBuffer?
        do {
            converted = try sounds.sample(from: buffer, at: CMClockMakeHostTimeFromSystemUnits(time.hostTime))
        } catch {
            throw .audioConversionFailed(error as NSError)
        }
        guard let converted else { return }
        nonisolated(unsafe) let sample = converted // 渡した後は、キューの中だけで使います。
        queue.async { [self] in writeSound(sample) }
    }

    /// 録画を終え、ファイルが再生できる形になるまで待ちます。その後に届いた映像と音声は書き込みません。
    public func finish() async throws(EyeRecordingError) {
        let result = await withCheckedContinuation { continuation in
            queue.async { [self] in close { continuation.resume(returning: $0) } }
        }
        try result.get()
    }

    // MARK: - 書き込み

    private func writeNextFrame() {
        guard let next = lock.withLock({ waiting.isEmpty ? nil : waiting.removeFirst() }),
              writer.status == .writing, closing.isEmpty, video.isReadyForMoreMediaData, next.time > lastTime else { return }
        let output: CVPixelBuffer
        do { output = try render(next.frame) } catch { return fail(error as NSError) }
        if !hasRendered {
            hasRendered = true
            // 初めて描くときは、準備に時間がかかることがあります。その間に次のコマが届いていれば、途切れた映像で始まらないように、そちらから始めます。
            guard lock.withLock({ waiting.isEmpty }) else { return }
        }
        if startTime == nil {
            writer.startSession(atSourceTime: next.time)
            startTime = next.time
        }
        if pictures.append(output, withPresentationTime: next.time) { lastTime = next.time }
    }

    private func writeSound(_ sample: CMSampleBuffer) {
        guard writer.status == .writing, closing.isEmpty, let audio, let startTime,
              sample.presentationTimeStamp + sample.duration > startTime else { return }
        var silence: CMSampleBuffer?
        repeat {
            do { silence = try self.silence(before: sample) } catch { return fail(error as NSError) }
            let next = silence ?? sample
            // 書き込めなかった分は、次の音声を書き込むときに、無音で埋めます。
            guard audio.isReadyForMoreMediaData, audio.append(next) else { return }
            soundEnd = (soundEnd ?? next.presentationTimeStamp) + next.duration
        } while silence != nil
    }

    /// 書き込んだ音声の終わりから、次の音声までの間を埋める無音です。間が1コマ分までなら `nil` です。
    ///
    /// 動画の中の音声は、時刻に間が空いていても、すき間なく並びます。埋めないと、続きの音声が、間の分だけ早く聞こえます。
    private func silence(before sample: CMSampleBuffer) throws -> CMSampleBuffer? {
        guard let soundEnd, sample.presentationTimeStamp - soundEnd > Self.frameDuration else { return nil }
        return try sounds.silence(from: soundEnd, to: sample.presentationTimeStamp)
    }

    /// 書き込みをやめ、``finish()`` に理由を返させます。途中が抜けた動画を、録画できたものとして残しません。
    private func fail(_ reason: NSError) {
        failure = reason
        writer.cancelWriting()
    }

    /// 書き込む画像です。大きさを変えるときと、画像を作り直すときだけ描きます。
    private func render(_ frame: EyeFrame) throws -> CVPixelBuffer {
        let picture = frame.pixelBuffer
        let camera = CIImage(cvPixelBuffer: picture)
        if compose == nil, camera.extent.size == size { return picture }
        let output = try buffers.buffer(width: Int(size.width), height: Int(size.height))
        let bounds = CGRect(origin: .zero, size: size)
        let area = AVMakeRect(aspectRatio: camera.extent.size, insideRect: bounds)
        let fitted = (try compose?(camera, frame) ?? camera).cropped(to: camera.extent)
            .transformed(by: CGAffineTransform(
                a: area.width / camera.extent.width, b: 0, c: 0, d: area.height / camera.extent.height,
                tx: area.minX, ty: area.minY))
        let destination = CIRenderDestination(pixelBuffer: output)
        destination.colorSpace = camera.colorSpace
        // `render(_:to:bounds:colorSpace:)` は、描けなくても何も知らせません。
        try context.startTask(
            toRender: fitted.composited(over: CIImage(color: .black).cropped(to: bounds)), from: bounds, to: destination, at: .zero
        ).waitUntilCompleted()
        for key in [kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferYCbCrMatrixKey] {
            if let value = CVBufferCopyAttachment(picture, key, nil) { CVBufferSetAttachment(output, key, value, .shouldPropagate) }
        }
        return output
    }

    // MARK: - 終了

    private func close(_ completion: @escaping @Sendable (Result<Void, EyeRecordingError>) -> Void) {
        if let result { return completion(result) }
        closing.append(completion)
        guard closing.count == 1 else { return }
        guard writer.status == .writing else { return settleFailure() }
        guard startTime != nil else {
            writer.cancelWriting()
            Self.log.failed(to: "record", EyeRecordingError.noFrames)
            return settle(.failure(.noFrames))
        }
        writer.endSession(atSourceTime: lastTime + Self.frameDuration)
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [self] in
            queue.async { [self] in
                guard writer.status == .completed else { return settleFailure() }
                Self.log.notice("recording finished")
                settle(.success(()))
            }
        }
    }

    /// 書き込みの失敗で終えます。再生できない途中までのファイルは残しません。
    private func settleFailure() {
        do {
            try discardFile()
            settle(.failure(.writingFailed(writerError)))
        } catch {
            Self.log.failed(to: "remove unfinished recording", error)
            settle(.failure(.unfinishedFileRemains(writing: writerError, removal: error as NSError)))
        }
    }

    private func settle(_ result: Result<Void, EyeRecordingError>) {
        self.result = result
        let waiting = closing
        closing = []
        for completion in waiting { completion(result) }
    }

    /// 途中までのファイルを消します。書き込みが失敗していれば、理由をログに出します。
    private func discardFile() throws {
        guard writer.status != .writing else { return writer.cancelWriting() }
        Self.log.failed(to: "write recording", writerError)
        // 失敗した後の `cancelWriting()` は、ファイルを消しません。
        try FileManager.default.removeFileIfPresent(at: url)
    }

    private var writerError: NSError {
        failure ?? writer.error.map { $0 as NSError } ?? NSError(domain: AVFoundationErrorDomain, code: AVError.unknown.rawValue)
    }
}
