import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox
@testable import XrealEye

/// 試験用のHEVCの映像をVideoToolboxで作ります。復号した画素の色で確かめられるよう、各コマの左半分と右半分を別の色で塗ります。
enum HEVCTestEncoder {
    struct Color: Equatable, Sendable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8

        static let red = Color(red: 220, green: 30, blue: 30)
        static let blue = Color(red: 30, green: 30, blue: 220)
    }

    struct Clip: Sendable {
        let parameterSets: HEVCParameterSets
        /// コマごとのAnnex-B（開始符号付きの映像のNAL）です。復号の順に並びます。
        let frames: [Data]
        let keyFrameIndices: Set<Int>
    }

    enum Failure: Error {
        case session(OSStatus)
        case encode(OSStatus)
        case output(OSStatus)
        case missingParameterSets
    }

    static func make(frameCount: Int = 30, width: Int = 640, height: Int = 360, keyFrameInterval: Int = 15,
                     left: Color = .red, right: Color = .blue) throws -> Clip {
        var created: VTCompressionSession?
        var status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &created)
        guard status == noErr, let session = created else { throw Failure.session(status) }
        defer { VTCompressionSessionInvalidate(session) }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: keyFrameInterval as CFNumber)
        let box = SampleBox()
        let image = try pixelBuffer(width: width, height: height, left: left, right: right)
        for index in 0..<frameCount {
            let force = index % keyFrameInterval == 0
            let properties = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary : nil
            status = VTCompressionSessionEncodeFrame(
                session, imageBuffer: image, presentationTimeStamp: CMTime(value: CMTimeValue(index), timescale: 30),
                duration: CMTime(value: 1, timescale: 30), frameProperties: properties, infoFlagsOut: nil
            ) { status, _, sample in
                box.append(status: status, sample: sample)
            }
            guard status == noErr else { throw Failure.encode(status) }
        }
        status = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        guard status == noErr else { throw Failure.encode(status) }
        return try clip(from: box.samples())
    }

    private static func clip(from samples: [CMSampleBuffer]) throws -> Clip {
        guard let format = samples.first.flatMap(CMSampleBufferGetFormatDescription) else { throw Failure.missingParameterSets }
        var keyFrames = Set<Int>()
        for (index, sample) in samples.enumerated() where isKeyFrame(sample) { keyFrames.insert(index) }
        return Clip(
            parameterSets: try parameterSets(format), frames: try samples.map(annexB), keyFrameIndices: keyFrames)
    }

    private static func pixelBuffer(width: Int, height: Int, left: Color, right: Color) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &created)
        guard status == kCVReturnSuccess, let buffer = created else { throw Failure.encode(status) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let color = x < width / 2 ? left : right
                let pixel = base + y * stride + x * 4
                pixel[0] = color.blue
                pixel[1] = color.green
                pixel[2] = color.red
                pixel[3] = 255
            }
        }
        return buffer
    }

    private static func isKeyFrame(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else { return true }
        return (first[kCMSampleAttachmentKey_NotSync] as? Bool) != true
    }

    /// 4バイトの長さを付けたNALを、開始符号付きに直します。
    private static func annexB(_ sample: CMSampleBuffer) throws -> Data {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { throw Failure.output(-1) }
        let length = CMBlockBufferGetDataLength(block)
        var bytes = [UInt8](repeating: 0, count: length)
        let status = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &bytes)
        guard status == kCMBlockBufferNoErr else { throw Failure.output(status) }
        var output = Data()
        var offset = 0
        while offset + 4 <= length {
            let size = Int(EyeMessageFramer.bigEndianUInt32(bytes, at: offset))
            offset += 4
            guard size > 0, offset + size <= length else { break }
            output.append(contentsOf: [0, 0, 0, 1])
            output.append(contentsOf: bytes[offset..<(offset + size)])
            offset += size
        }
        return output
    }

    private static func parameterSets(_ format: CMFormatDescription) throws -> HEVCParameterSets {
        var count = 0
        var status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
            format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
            parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        guard status == noErr else { throw Failure.output(status) }
        var found: [UInt8: Data] = [:]
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let pointer else { throw Failure.output(status) }
            let nal = Data(bytes: pointer, count: size)
            found[HEVCNAL.type(of: nal)] = nal
        }
        guard let vps = found[HEVCNAL.vps], let sps = found[HEVCNAL.sps], let pps = found[HEVCNAL.pps] else {
            throw Failure.missingParameterSets
        }
        return HEVCParameterSets(vps: vps, sps: sps, pps: pps)
    }
}

extension HEVCTestEncoder.Clip {
    /// パラメータの組をAnnex-Bにした形です。
    private var parameterSetsAnnexB: Data {
        parameterSets.all.reduce(into: Data()) { data, nal in
            data.append(contentsOf: [0, 0, 0, 1])
            data.append(nal)
        }
    }

    /// メガネと同じ形の映像メッセージです。見出し、付帯情報97バイト、Annex-Bの順に並びます。
    private static func eyeMessage(_ annexB: Data) -> Data {
        EyeMessage(kind: EyeProtocol.videoKind, payload: Data(count: EyeProtocol.videoMetadataLength) + annexB).encoded
    }

    /// 開始の直後に送る、パラメータの組だけのメッセージです。実機の最初のメッセージと同じ構成です。
    var headerMessage: Data { Self.eyeMessage(parameterSetsAnnexB) }

    /// コマごとのメッセージです。キーフレームにはパラメータの組も付けます。
    var frameMessages: [Data] {
        frames.enumerated().map { index, frame in
            Self.eyeMessage(keyFrameIndices.contains(index) ? parameterSetsAnnexB + frame : frame)
        }
    }
}

/// エンコーダの呼び返しを受け取る箱です。
private final class SampleBox: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [CMSampleBuffer] = []
    private var failure: OSStatus = noErr

    func append(status: OSStatus, sample: CMSampleBuffer?) {
        lock.withLock {
            if status != noErr { failure = status }
            if let sample { collected.append(sample) }
        }
    }

    func samples() throws -> [CMSampleBuffer] {
        try lock.withLock {
            guard failure == noErr else { throw HEVCTestEncoder.Failure.encode(failure) }
            return collected
        }
    }
}
