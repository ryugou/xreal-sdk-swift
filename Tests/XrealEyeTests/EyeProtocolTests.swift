import Foundation
import Network
import Testing
@testable import XrealEye

/// Eyeとの通信の区切り・要求・応答の読み方と、接続先の制限です。
struct EyeProtocolTests {
    static func message(_ kind: UInt16, _ payload: [UInt8]) -> Data {
        EyeMessage(kind: kind, payload: Data(payload)).encoded
    }

    static let video = EyeMessage(kind: 0x2785, payload: Data((0..<150).map { UInt8($0 & 0xFF) }))
    static let reply = EyeMessage(kind: 0x2781, payload: Data([0x80, 0, 0, 1, 0x22, 0x00]))
    static let empty = EyeMessage(kind: 0x278A, payload: Data())

    // MARK: - 区切り

    @Test(arguments: [1, 2, 5, 6, 7, 64, 155, 1000])
    func 区切りの位置によらず連なったメッセージを届いた順に取り出す(chunk: Int) throws {
        let stream = Self.video.encoded + Self.empty.encoded + Self.reply.encoded
        var framer = EyeMessageFramer.video()
        var messages: [EyeMessage] = []
        var offset = 0
        while offset < stream.count {
            let end = min(offset + chunk, stream.count)
            messages += try framer.append(stream.subdata(in: offset..<end))
            offset = end
        }
        #expect(messages == [Self.video, Self.empty, Self.reply])
        #expect(framer.pendingByteCount == 0)
    }

    @Test func 見出しが途中までのときは次のバイトを待つ() throws {
        var framer = EyeMessageFramer.control()
        let encoded = Self.reply.encoded
        #expect(try framer.append(encoded.prefix(5)).isEmpty)
        #expect(framer.pendingByteCount == 5)
        #expect(try framer.append(encoded.dropFirst(5)) == [Self.reply])
    }

    @Test func 上限を超える長さは本体を待たずに拒み保持していたバイトを捨てる() throws {
        var framer = EyeMessageFramer(maxPayload: 16)
        let complete = Self.message(0x2781, [1, 2, 3, 4])
        #expect(try framer.append(complete.prefix(3)).isEmpty)
        #expect(framer.pendingByteCount == 3)
        var header = Data([0x27, 0x85])
        header.appendBigEndian(UInt32(17))
        #expect(throws: EyeMessageTooLong(kind: 0x2785, length: 17, limit: 16)) {
            try framer.append(complete.dropFirst(3) + header)
        }
        #expect(framer.pendingByteCount == 0)
    }

    @Test func 上限ちょうどの長さは受け取る() throws {
        var framer = EyeMessageFramer(maxPayload: 16)
        let message = EyeMessage(kind: 0x2785, payload: Data(repeating: 9, count: 16))
        #expect(try framer.append(message.encoded) == [message])
    }

    @Test func 映像と制御の上限は1コマと自発の通知より大きく際限なく待たない値() {
        #expect(EyeMessageFramer.video().maxPayload == 4 * 1024 * 1024)
        #expect(EyeMessageFramer.control().maxPayload == 1024 * 1024)
    }

    // MARK: - 要求

    @Test func 開始と停止の要求は取引番号と空の設定を付けて送る() {
        let start = EyeControlRequest(command: .startStream, transaction: 0x8000_0002)
        let stop = EyeControlRequest(command: .stopStream, transaction: 0x8000_0003)
        #expect([UInt8](start.encoded) == [0x27, 0x81, 0, 0, 0, 6, 0x80, 0, 0, 2, 0x1A, 0x00])
        #expect([UInt8](stop.encoded) == [0x27, 0x82, 0, 0, 0, 6, 0x80, 0, 0, 3, 0x1A, 0x00])
    }

    @Test(arguments: [
        (.startStream, 0x2781, [0x1A, 0x00]), (.stopStream, 0x2782, [0x1A, 0x00]),
        (.softwareVersion, 0x271D, [0x18, 0x00]), (.dspVersion, 0x272D, [0x18, 0x00]),
        (.displayMode, 0x2821, [0x18, 0x00]), (.calibration, 0x271F, [0x18, 0x00]),
        (.setBrightness(0), 0x271C, [0x1A, 0x02, 0x08, 0x00]), (.setBrightness(9), 0x271C, [0x1A, 0x02, 0x08, 0x09]),
        (.setDimming(.clear), 0x2727, [0x1A, 0x02, 0x08, 0x00]), (.setDimming(.medium), 0x2727, [0x1A, 0x02, 0x08, 0x01]),
        (.setDimming(.dark), 0x2727, [0x1A, 0x02, 0x08, 0x02]),
        (.setDisplayMode(.mono), 0x2822, [0x1A, 0x02, 0x08, 0x00]),
        (.setDisplayMode(.stereo), 0x2822, [0x1A, 0x02, 0x08, 0x01]),
    ] as [(EyeCommand, UInt16, [UInt8])])
    func 要求は1Sで動くと記録された種類と形で送る(command: EyeCommand, kind: UInt16, body: [UInt8]) {
        let request = EyeControlRequest(command: command, transaction: 0x8000_0002)
        #expect(request.encoded == Self.message(kind, [0x80, 0, 0, 2] + body))
    }

    @Test func 取引番号は最上位ビットを立て0を使わずに巡回する() {
        var counter = EyeTransactionCounter(seed: 0x7FFF_FFFE)
        #expect(counter.next() == 0xFFFF_FFFF)
        #expect(counter.next() == 0x8000_0001)
        #expect(counter.next() == 0x8000_0002)
        var flagged = EyeTransactionCounter(seed: 0x8000_0005)
        #expect(flagged.next() == 0x8000_0006)
    }

    // MARK: - 応答

    struct ReplyCase: Sendable, CustomTestStringConvertible {
        let name: String
        let body: [UInt8]
        let expected: EyeControlOutcome
        var testDescription: String { name }
    }

    static let replyCases: [ReplyCase] = [
        ReplyCase(name: "22 00 は受け付け", body: [0x22, 0x00], expected: .accepted),
        ReplyCase(name: "状態0は受け付け", body: [0x22, 0x02, 0x08, 0x00], expected: .accepted),
        ReplyCase(name: "状態1は拒否", body: [0x22, 0x02, 0x08, 0x01], expected: .rejected(status: 1)),
        ReplyCase(name: "状態5は拒否", body: [0x22, 0x02, 0x08, 0x05], expected: .rejected(status: 5)),
        ReplyCase(name: "2バイトの状態5001は拒否", body: [0x22, 0x03, 0x08, 0x89, 0x27], expected: .rejected(status: 5001)),
        ReplyCase(
            name: "5バイトの状態は上限まで読む", body: [0x22, 0x06, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0x0F],
            expected: .rejected(status: UInt32.max)),
        ReplyCase(name: "数を読む", body: [0x22, 0x02, 0x10, 0x01], expected: .number(1)),
        ReplyCase(name: "文字列を読む", body: [0x22, 0x05, 0x12, 0x03, 0x31, 0x2E, 0x30], expected: .text("1.0")),
        ReplyCase(
            name: "UTF-8でない文字列は読めない", body: [0x22, 0x04, 0x12, 0x02, 0xC3, 0x28],
            expected: .malformed([0x22, 0x04, 0x12, 0x02, 0xC3, 0x28])),
        ReplyCase(
            name: "大きすぎる数は読めない", body: [0x22, 0x06, 0x10, 0x80, 0x80, 0x80, 0x80, 0x10],
            expected: .malformed([0x22, 0x06, 0x10, 0x80, 0x80, 0x80, 0x80, 0x10])),
        ReplyCase(name: "結果の後ろに余りがある", body: [0x22, 0x00, 0x08, 0x00], expected: .malformed([0x22, 0x00, 0x08, 0x00])),
        ReplyCase(name: "空の本体は読めない", body: [], expected: .malformed([])),
        ReplyCase(name: "長さが合わない", body: [0x22, 0x05, 0x08, 0x00], expected: .malformed([0x22, 0x05, 0x08, 0x00])),
        ReplyCase(name: "知らない欄は読めない", body: [0x22, 0x02, 0x18, 0x00], expected: .malformed([0x22, 0x02, 0x18, 0x00])),
        ReplyCase(name: "続きのビットで終わる", body: [0x22, 0x02, 0x08, 0x80], expected: .malformed([0x22, 0x02, 0x08, 0x80])),
        ReplyCase(name: "状態の後に余りがある", body: [0x22, 0x03, 0x08, 0x00, 0x00], expected: .malformed([0x22, 0x03, 0x08, 0x00, 0x00])),
        ReplyCase(name: "結果の欄でない", body: [0x0A, 0x00], expected: .malformed([0x0A, 0x00])),
        ReplyCase(
            name: "6バイトの状態は読めない", body: [0x22, 0x07, 0x08, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01],
            expected: .malformed([0x22, 0x07, 0x08, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01])),
    ]

    @Test(arguments: replyCases)
    func 応答の本体を読む(_ replyCase: ReplyCase) throws {
        let request = EyeControlRequest(command: .startStream, transaction: 0x8000_0010)
        var payload = Data()
        payload.appendBigEndian(request.transaction)
        payload.append(contentsOf: replyCase.body)
        let reply = try #require(EyeControlReply(EyeMessage(kind: 0x2781, payload: payload)))
        #expect(reply.outcome(for: request) == replyCase.expected)
    }

    @Test(arguments: [0x0000_0010, 0x8000_0010] as [UInt32])
    func 応答の取引番号は最上位ビットの有無によらず要求と照合する(transaction: UInt32) throws {
        let request = EyeControlRequest(command: .stopStream, transaction: 0x8000_0010)
        var payload = Data()
        payload.appendBigEndian(transaction)
        payload.append(contentsOf: [0x22, 0x00])
        let reply = try #require(EyeControlReply(EyeMessage(kind: 0x2782, payload: payload)))
        #expect(reply.outcome(for: request) == .accepted)
    }

    @Test func 取引番号の違う応答と自発の通知は要求への応答として読まない() throws {
        let request = EyeControlRequest(command: .startStream, transaction: 0x8000_0010)
        let other = try #require(EyeControlReply(EyeMessage(kind: 0x2781, payload: Data([0x80, 0, 0, 0x0F, 0x22, 0x00]))))
        #expect(other.outcome(for: request) == nil)
        // 取引番号に足りない短い通知（0x278Aなど）は、応答として扱いません。
        #expect(EyeControlReply(EyeMessage(kind: 0x278A, payload: Data([0x42, 0x48]))) == nil)
    }

    @Test(arguments: [0x272E, 0x278A, 0x2766, 0x2712, 0x273D] as [UInt16])
    func 自発の通知は先頭が取引番号と同じ並びでも応答として読まない(kind: UInt16) {
        #expect(EyeControlReply(EyeMessage(kind: kind, payload: Data([0, 0, 0, 0x10, 0x22, 0x00]))) == nil)
    }

    @Test func 取引番号は合うが種類の違う応答は想定外として返す() throws {
        let request = EyeControlRequest(command: .startStream, transaction: 0x8000_0010)
        let reply = try #require(EyeControlReply(EyeMessage(kind: 0x2782, payload: Data([0x80, 0, 0, 0x10, 0x22, 0x00]))))
        #expect(reply.outcome(for: request) == .unexpectedKind(0x2782))
    }

    // MARK: - 映像メッセージ

    @Test func 映像メッセージの付帯情報から撮影した時刻を読み後ろをHEVCとして取り出す() throws {
        let time = Data([0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])
        let metadata = Data(repeating: 0xEE, count: 24) + time + Data(repeating: 0xEE, count: 65)
        // 先頭の番号が0でないデータも読めるように、前にほかのバイトを付けて切り出します。
        let payload = (Data([0xAA]) + metadata + Data([0, 0, 0, 1, 0x40, 0x01])).dropFirst()
        let packet = try EyeVideoPacket(payload)
        #expect(packet.capturedAt == 0x0102_0304_0506_0708)
        #expect(packet.annexB == Data([0, 0, 0, 1, 0x40, 0x01]))
    }

    @Test func 付帯情報より短い映像メッセージは拒む() {
        #expect(throws: EyeVideoIssue.messageTooShort(length: 96, minimum: 97)) {
            try EyeVideoPacket(Data(count: 96))
        }
    }

    // MARK: - 接続先

    @Test(arguments: ["192.168.1.10", "169.254.2.2", "10.0.0.1", "localhost", "::1", "example.com", ""])
    func メガネとこの機器以外には接続しない(host: String) {
        #expect(throws: EyeEndpointError.hostNotPermitted(host)) {
            try EyeEndpoint(host: host, videoPort: 52995, controlPort: 52999)
        }
    }

    @Test func ポート0には接続しない() {
        #expect(throws: EyeEndpointError.invalidPort) { try EyeEndpoint(host: "169.254.2.1", videoPort: 0, controlPort: 52999) }
        #expect(throws: EyeEndpointError.invalidPort) { try EyeEndpoint(host: "127.0.0.1", videoPort: 52995, controlPort: 0) }
        #expect(throws: EyeEndpointError.invalidPort) { try EyeEndpoint(host: "127.0.0.1", motionPort: 0) }
    }

    @Test func 既定の接続先はメガネの固定アドレスの映像と制御のポート() throws {
        #expect(EyeEndpoint.glasses
            == (try EyeEndpoint(host: "169.254.2.1", videoPort: 52995, controlPort: 52999, motionPort: 52998)))
    }

    @Test func メガネとの接続はWiFiとモバイル通信を使わない() {
        let parameters = EyeEndpoint.connectionParameters()
        let prohibited = parameters.prohibitedInterfaceTypes ?? []
        #expect(prohibited.contains(.wifi))
        #expect(prohibited.contains(.cellular))
        #expect(!parameters.includePeerToPeer)
    }
}
