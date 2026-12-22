import CoreVideo
import Foundation
import Testing
@testable import XrealEye

/// HEVC（Annex-B）の分け方、復号を待つ列の上限、VideoToolboxでの実際の復号です。
struct HEVCStreamTests {
    /// 種類と、コマの最初の断片か（first_slice_segment_in_pic_flag）を指定して、試験用のNALを作ります。
    static func nal(_ type: UInt8, first: Bool = true, size: Int = 8) -> Data {
        var bytes: [UInt8] = [type << 1, 0x01, first ? 0x80 : 0x00]
        bytes += Array(repeating: 0x5A, count: max(size - bytes.count, 0))
        return Data(bytes)
    }

    static func annexB(_ units: [Data], longStartCode: Bool = true) -> Data {
        units.reduce(into: Data()) { data, unit in
            data.append(contentsOf: longStartCode ? [0, 0, 0, 1] : [0, 0, 1])
            data.append(unit)
        }
    }

    static let idr = nal(19)
    static let trail = nal(1)
    static let parameterUnits = [nal(HEVCNAL.vps), nal(HEVCNAL.sps), nal(HEVCNAL.pps)]

    // MARK: - 分け方

    @Test func 開始符号の長さによらずNALに分け末尾の0を外す() {
        let stream = Self.annexB([Self.idr], longStartCode: false) + Self.annexB([Self.trail]) + Data([0, 0])
        #expect(HEVCNAL.split(annexB: stream) == [Self.idr, Self.trail])
    }

    @Test func 見出しに足りない断片は捨てる() {
        #expect(HEVCNAL.split(annexB: Data([0, 0, 1, 0x40, 0, 0, 1])) == [])
        #expect(HEVCNAL.split(annexB: Data([0x40, 0x01, 0x02])) == [])
    }

    @Test func パラメータの組がそろったときと変わったときだけ知らせる() {
        var parser = HEVCStreamParser()
        let first = parser.consume(annexB: Self.annexB(Self.parameterUnits + [Self.idr]))
        #expect(first.parameterSetsChanged)
        #expect(first.accessUnits == [HEVCAccessUnit(nalUnits: [Self.idr])])
        #expect(!parser.consume(annexB: Self.annexB(Self.parameterUnits)).parameterSetsChanged)
        let changed = parser.consume(annexB: Self.annexB([Self.nal(HEVCNAL.pps, size: 12)]))
        #expect(changed.parameterSetsChanged)
        #expect(changed.accessUnits.isEmpty)
    }

    @Test func パラメータの組がそろうまでは組を持たない() {
        var parser = HEVCStreamParser()
        let output = parser.consume(annexB: Self.annexB([Self.nal(HEVCNAL.vps), Self.trail]))
        #expect(!output.parameterSetsChanged)
        #expect(parser.parameterSets == nil)
        #expect(output.accessUnits.count == 1)
    }

    @Test func 一つのメッセージに二コマ入っていればコマごとに分け複数の断片のコマは一つにまとめる() {
        let secondSlice = Self.nal(1, first: false)
        var parser = HEVCStreamParser()
        let output = parser.consume(annexB: Self.annexB([Self.idr, Self.trail, secondSlice]))
        #expect(output.accessUnits == [
            HEVCAccessUnit(nalUnits: [Self.idr]),
            HEVCAccessUnit(nalUnits: [Self.trail, secondSlice]),
        ])
    }

    @Test func IRAPの種類だけを単独で復号を始められるコマとする() {
        #expect(HEVCAccessUnit(nalUnits: [Self.nal(16)]).isRandomAccess)
        #expect(HEVCAccessUnit(nalUnits: [Self.nal(21)]).isRandomAccess)
        #expect(!HEVCAccessUnit(nalUnits: [Self.nal(0)]).isRandomAccess)
        #expect(!HEVCAccessUnit(nalUnits: [Self.nal(9)]).isRandomAccess)
    }

    @Test func VideoToolboxへは各NALに4バイトの長さを付けて渡す() {
        let unit = HEVCAccessUnit(nalUnits: [Data([0x26, 0x01, 0x80]), Data([0x02, 0x01])])
        #expect([UInt8](unit.lengthPrefixed()) == [0, 0, 0, 3, 0x26, 0x01, 0x80, 0, 0, 0, 2, 0x02, 0x01])
    }

    // MARK: - 復号を待つ列

    @Test func 件数の上限を超えたら捨てて次のIRAPまで待つ() {
        var queue = HEVCDecodeQueue<Int>(maxCount: 3, maxBytes: 1_000)
        queue.push(HEVCAccessUnit(nalUnits: [Self.idr]), item: 0)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 1)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 2)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 3)
        #expect(queue.isEmpty)
        #expect(queue.waitingForRandomAccess)
        #expect(queue.droppedCount == 4)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 4)
        #expect(queue.isEmpty)
        #expect(queue.droppedCount == 5)
        queue.push(HEVCAccessUnit(nalUnits: [Self.idr]), item: 5)
        #expect(queue.entries.map(\.item) == [5])
        #expect(!queue.waitingForRandomAccess)
    }

    @Test func 上限でIRAPが来たら古いコマを捨ててIRAPから続ける() {
        var queue = HEVCDecodeQueue<Int>(maxCount: 2, maxBytes: 1_000)
        queue.push(HEVCAccessUnit(nalUnits: [Self.idr]), item: 0)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 1)
        queue.push(HEVCAccessUnit(nalUnits: [Self.idr]), item: 2)
        #expect(queue.entries.map(\.item) == [2])
        #expect(queue.droppedCount == 2)
        #expect(!queue.waitingForRandomAccess)
    }

    @Test func バイト数の上限も守る() {
        var queue = HEVCDecodeQueue<Int>(maxCount: 100, maxBytes: 20)
        queue.push(HEVCAccessUnit(nalUnits: [Self.nal(19, size: 12)]), item: 0)
        queue.push(HEVCAccessUnit(nalUnits: [Self.nal(1, size: 12)]), item: 1)
        #expect(queue.isEmpty)
        #expect(queue.byteCount == 0)
        #expect(queue.waitingForRandomAccess)
    }

    @Test func 取り出すと待ちのバイト数が減り空にすると待ちの状態も戻る() {
        var queue = HEVCDecodeQueue<Int>(maxCount: 1, maxBytes: 1_000)
        queue.push(HEVCAccessUnit(nalUnits: [Self.idr]), item: 0)
        #expect(queue.popFirst()?.item == 0)
        #expect(queue.byteCount == 0)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 1)
        queue.push(HEVCAccessUnit(nalUnits: [Self.trail]), item: 2)
        #expect(queue.waitingForRandomAccess)
        queue.removeAll()
        #expect(!queue.waitingForRandomAccess)
        #expect(queue.popFirst() == nil)
    }

    // MARK: - 実際の復号

    /// メガネと同じ形のメッセージを区切り、付帯情報を外して分け、復号します。
    static func decodeMessages(_ messages: [Data], with decoder: HEVCDecoder) throws -> [HEVCDecoder.Result] {
        var framer = EyeMessageFramer.video()
        var parser = HEVCStreamParser()
        var results: [HEVCDecoder.Result] = []
        for message in try framer.append(messages.reduce(Data(), +)) {
            let output = parser.consume(annexB: try EyeVideoPacket.annexB(from: message.payload))
            for unit in output.accessUnits {
                results.append(try decoder.decode(unit, parameterSets: try #require(parser.parameterSets)))
            }
        }
        return results
    }

    @Test func 試験用のHEVCを復号すると左右の色と大きさが戻る() throws {
        let clip = try HEVCTestEncoder.make(frameCount: 20, keyFrameInterval: 15)
        let results = try Self.decodeMessages([clip.headerMessage] + clip.frameMessages, with: HEVCDecoder())
        #expect(results.count == 20)
        for result in results {
            guard case .image(let buffer) = result else {
                Issue.record("復号できなかったコマがあります")
                continue
            }
            #expect(CVPixelBufferGetWidth(buffer) == 640)
            #expect(CVPixelBufferGetHeight(buffer) == 360)
            #expect(PixelProbe.matches(buffer, left: .red, right: .blue))
        }
    }

    @Test func 途中のコマから受け取ったら次のIRAPまで飛ばし参照の欠けた画像を出さない() throws {
        let clip = try HEVCTestEncoder.make(frameCount: 20, keyFrameInterval: 15)
        #expect(clip.keyFrameIndices == [0, 15])
        let decoder = HEVCDecoder()
        // パラメータの組は届いていますが、最初のキーフレームを取り逃しています。
        let messages = [clip.headerMessage] + clip.frameMessages.dropFirst(3)
        let results = try Self.decodeMessages(messages, with: decoder)
        let skipped = results.prefix { if case .skipped = $0 { true } else { false } }
        #expect(skipped.count == 12)
        #expect(results.count == 17)
        #expect(!decoder.needsRandomAccess)
    }

    @Test func 作り直した復号器はIRAPまで待つ() throws {
        let clip = try HEVCTestEncoder.make(frameCount: 3)
        let decoder = HEVCDecoder()
        _ = try Self.decodeMessages([clip.headerMessage] + clip.frameMessages, with: decoder)
        decoder.invalidate()
        #expect(decoder.needsRandomAccess)
    }

    @Test func 壊れたパラメータの組は形式を読めない失敗として返す() {
        let broken = HEVCParameterSets(vps: Data([0x40, 0x01]), sps: Data([0x42, 0x01]), pps: Data([0x44, 0x01]))
        #expect {
            try HEVCDecoder().decode(HEVCAccessUnit(nalUnits: [Self.idr]), parameterSets: broken)
        } throws: { error in
            if case .formatRejected = error as? EyeVideoIssue { true } else { false }
        }
    }
}
