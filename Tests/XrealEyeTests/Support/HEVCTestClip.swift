import Foundation
import Testing
@testable import XrealEye

/// 試験用のHEVCの映像です。左半分が赤、右半分が青の640×360の画像を30コマにし、15コマごとにキーフレームを入れています。
/// macOSのVideoToolboxで符号化した結果を `Fixtures/two-colors.json` に保存しています。HEVCを符号化できない環境でも、同じ映像で確かめられます。
struct HEVCTestClip: Decodable, Sendable {
    /// コマごとのAnnex-B（開始符号付きの映像のNAL）です。復号の順に並びます。
    let frames: [Data]
    private let keyFrameIndices: [Int]
    private let vps: Data
    private let sps: Data
    private let pps: Data

    static func load() throws -> HEVCTestClip {
        let url = try #require(Bundle.module.url(forResource: "two-colors", withExtension: "json"))
        return try JSONDecoder().decode(HEVCTestClip.self, from: Data(contentsOf: url))
    }

    var parameterSets: HEVCParameterSets { HEVCParameterSets(vps: vps, sps: sps, pps: pps) }

    /// 開始の直後に送る、パラメータの組だけのメッセージです。実機の最初のメッセージと同じ構成です。
    var headerMessage: Data { Self.eyeMessage(parameterSetsAnnexB) }

    /// コマごとのメッセージです。キーフレームにはパラメータの組も付けます。
    var frameMessages: [Data] {
        frames.enumerated().map { index, frame in
            Self.eyeMessage(keyFrameIndices.contains(index) ? parameterSetsAnnexB + frame : frame)
        }
    }

    /// パラメータの組をAnnex-Bにした形です。
    private var parameterSetsAnnexB: Data {
        parameterSets.all.reduce(into: Data()) { data, nal in
            data.append(contentsOf: [0, 0, 0, 1])
            data.append(nal)
        }
    }

    /// 映像メッセージの付帯情報に、撮影した時刻を入れます。
    static func stamped(_ message: Data, capturedAt: UInt64) -> Data {
        var message = message
        let start = EyeProtocol.headerLength + 24
        withUnsafeBytes(of: capturedAt.littleEndian) { message.replaceSubrange(start..<(start + $0.count), with: $0) }
        return message
    }

    /// メガネと同じ形の映像メッセージです。見出し、付帯情報97バイト、Annex-Bの順に並びます。
    private static func eyeMessage(_ annexB: Data) -> Data {
        EyeMessage(kind: EyeProtocol.videoKind, payload: Data(count: EyeProtocol.videoMetadataLength) + annexB).encoded
    }
}
