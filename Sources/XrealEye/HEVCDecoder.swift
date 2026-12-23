import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// HEVCのコマをVideoToolboxで画像（BGRA）に戻します。1つの直列キューからだけ使います。
/// 作り直した直後と失敗の後はIRAPまで復号を始めず、参照の欠けたコマを壊れた画像として出しません。
final class HEVCDecoder {
    enum Result {
        case image(CVPixelBuffer)
        /// IRAPを待つ間に飛ばしたコマです。
        case skipped
    }

    private var parameterSets: HEVCParameterSets?
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private(set) var needsRandomAccess = true

    deinit { invalidate() }

    func invalidate() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
        parameterSets = nil
        needsRandomAccess = true
    }

    func decode(_ unit: HEVCAccessUnit, parameterSets sets: HEVCParameterSets) throws(EyeVideoIssue) -> Result {
        if sets != parameterSets { try prepare(sets) }
        if needsRandomAccess {
            guard unit.isRandomAccess else { return .skipped }
            needsRandomAccess = false
        }
        do {
            return .image(try decodeFrame(unit))
        } catch {
            needsRandomAccess = true
            throw error
        }
    }

    private func prepare(_ sets: HEVCParameterSets) throws(EyeVideoIssue) {
        invalidate()
        let format = try Self.makeFormat(sets)
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            // 画面へ描くときに複製せずに渡せるよう、IOSurfaceに載せます。
            kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
        ]
        var created: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: format, decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &created)
        guard status == noErr, let created else { throw .sessionRejected(status) }
        self.format = format
        session = created
        parameterSets = sets
    }

    private static func makeFormat(_ sets: HEVCParameterSets) throws(EyeVideoIssue) -> CMVideoFormatDescription {
        let arrays = sets.all.map { [UInt8]($0) }
        var format: CMFormatDescription?
        let status = arrays[0].withUnsafeBufferPointer { vps in
            arrays[1].withUnsafeBufferPointer { sps in
                arrays[2].withUnsafeBufferPointer { pps in
                    let pointers = [vps.baseAddress!, sps.baseAddress!, pps.baseAddress!]
                    let sizes = arrays.map(\.count)
                    return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: pointers.count,
                        parameterSetPointers: pointers, parameterSetSizes: sizes,
                        nalUnitHeaderLength: Int32(HEVCAccessUnit.lengthFieldSize), extensions: nil, formatDescriptionOut: &format)
                }
            }
        }
        guard status == noErr, let format else { throw .formatRejected(status) }
        return format
    }

    private func decodeFrame(_ unit: HEVCAccessUnit) throws(EyeVideoIssue) -> CVPixelBuffer {
        guard let session, let format else { throw .sessionRejected(kVTInvalidSessionErr) }
        let sample = try Self.makeSample(unit.lengthPrefixed(), format: format)
        let box = DecodedFrameBox()
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
        ) { status, _, image, _, _ in
            box.store(status: status, image: image)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        guard status == noErr else { throw .decodeFailed(status) }
        let result = box.result
        guard result.status == noErr else { throw .decodeFailed(result.status) }
        guard let image = result.image else { throw .noImage }
        return image
    }

    private static func makeSample(_ data: Data, format: CMVideoFormatDescription) throws(EyeVideoIssue) -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: data.count, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block)
        guard status == kCMBlockBufferNoErr, let block else { throw .sampleRejected(status) }
        status = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(
                with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard status == kCMBlockBufferNoErr else { throw .sampleRejected(status) }
        var sample: CMSampleBuffer?
        var size = data.count
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw .sampleRejected(status) }
        return sample
    }
}

/// 復号の結果を受け取る箱です。VideoToolboxの呼び返しは別のスレッドから来ることがあるため、錠で守ります。
private final class DecodedFrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var status: OSStatus = noErr
    private var image: CVPixelBuffer?

    func store(status: OSStatus, image: CVImageBuffer?) {
        lock.withLock {
            self.status = status
            self.image = image
        }
    }

    var result: (status: OSStatus, image: CVPixelBuffer?) {
        lock.withLock { (status, image) }
    }
}
