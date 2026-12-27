import Foundation
import simd
import Testing
@testable import XrealEye

/// 模擬のメガネが作るメッセージです。実機のメッセージを読む処理で読み直して確かめます。
struct SimulatedMessagesTests {
    private static let events: [GlassesEvent] = [GlassesButton.x, .plus, .minus, .quick].flatMap {
        [.button($0, isPressed: true), .button($0, isPressed: false)]
    } + [
        .temperature(38.25, sensor: 0), .temperature(-5.5, sensor: 1), .temperature(41, sensor: 300),
        .displaySignal(isPresent: true), .displaySignal(isPresent: false),
    ]

    @Test(arguments: events) func メガネからの知らせは同じ知らせとして読める(event: GlassesEvent) throws {
        #expect(GlassesEvent(try #require(event.message)) == event)
    }

    @Test(arguments: [
        .phase(.connected), .temperature(38.25, sensor: -1), .temperature(.nan, sensor: 1), .temperature(-.infinity, sensor: 1),
        .temperature(1e300, sensor: 1),
    ] as [GlassesEvent]) func メガネが送らない知らせはメッセージにならない(event: GlassesEvent) {
        #expect(event.message == nil)
    }

    @Test func センサーの値は同じ値として読める() throws {
        let sample = MotionSample(timestamp: 0x0102_0304_0506_0708, angularVelocity: [1, -2, 0.5], acceleration: [0.25, 8, -4])
        #expect(MotionSample(sample.message) == sample)
    }

    @Test func 映像のメッセージは撮影した時刻だけを伝える() throws {
        let message = EyeVideoPacket.message(capturedAt: 0x0102_0304_0506_0708)
        #expect(message.kind == EyeProtocol.videoKind)
        let packet = try EyeVideoPacket(message.payload)
        #expect(packet.capturedAt == 0x0102_0304_0506_0708)
        #expect(packet.annexB.isEmpty)
    }

    @Test func 要求の番号と中身を読み同じ番号で応える() throws {
        let request = EyeControlRequest(command: .setBrightness(7), transaction: 0x1234_5678 | EyeProtocol.transactionFlag)
        var framer = EyeMessageFramer(maxPayload: 1024)
        let message = try #require(try framer.append(request.encoded).first)
        let received = try #require(SimulatedRequest(message))
        #expect(received == SimulatedRequest(kind: 0x271C, transaction: request.transaction, body: [0x1A, 0x02, 0x08, 7]))
        let reply = try #require(try framer.append(received.reply()).first)
        #expect(EyeControlReply(reply)?.outcome(for: request) == .accepted)
        #expect(SimulatedRequest(EyeMessage(kind: 0x271C, payload: Data([0x80, 0, 0]))) == nil)
    }

    /// 読む側は、ほかの形も受け付けます。読み直すだけでは、違いに気づけません。
    @Test func 省くところと長さも1Sで観測された形にする() throws {
        // 取引番号の最上位ビットを落とします。画面の見せ方が2Dなら、値の欄を省きます。
        let request = SimulatedRequest(kind: 0x2821, transaction: 0x9234_5678, body: [0x18, 0x00])
        var settings = SimulatedSettings()
        let answer = settings.answer(to: request)
        #expect(request.reply(try #require(answer)) == Data([0x28, 0x21, 0, 0, 0, 6, 0x12, 0x34, 0x56, 0x78, 0x22, 0x00]))
        // センサーの番号が0なら、番号の欄を省きます。
        #expect(GlassesEvent.temperature(-14, sensor: 0).message?.payload == Data([0x1A, 0x05, 0x15, 0, 0, 0x60, 0xC1]))
        #expect(MotionSample(timestamp: 0, angularVelocity: .zero, acceleration: .zero).message.payload.count == 128)
    }

    @Test(arguments: [
        ProtobufField(number: 1, value: .number(0)), ProtobufField(number: 15, value: .number(127)), ProtobufField(number: 16, value: .number(128)),
        ProtobufField(number: 3, value: .number(.max)), ProtobufField(number: 2, value: .bytes([])),
        ProtobufField(number: 4, value: .bytes([UInt8](repeating: 0xA5, count: 300))), ProtobufField(number: 5, value: .fixed32(0x0403_0201)),
    ]) func 欄は同じ欄として読める(field: ProtobufField) {
        #expect(ProtobufField.all(in: field.encoded + field.encoded) == [field, field])
    }

    // MARK: - 設定

    @Test func 工場で測った値は代表の値になる() throws {
        let calibration = try GlassesCalibration(factoryRecord: SimulatedSettings().calibration)
        let typical = GlassesCalibration.typical
        let pairs = [
            (calibration.leftEye, typical.leftEye), (calibration.rightEye, typical.rightEye),
            (try #require(calibration.camera), try #require(typical.camera)),
        ]
        for (read, expected) in pairs {
            #expect(simd_distance(read.position, expected.position) < 1e-6)
            #expect(read.orientation.angle(to: expected.orientation) < 0.05)
            // 位置の差は、1280画素の幅で0.1画素より小さくなります。
            for x in stride(from: Float(-0.35), through: 0.35, by: 0.1) {
                let place = SIMD3<Float>(x, x / 2, -1)
                let points = (try #require(read.point(of: place)), try #require(expected.point(of: place)))
                #expect(points.0.isClose(to: points.1, within: 1e-4))
            }
        }
    }

    @Test func 範囲の外の値と記録されていない要求には応えない() {
        var settings = SimulatedSettings()
        let before = settings
        for (kind, body) in [
            (0x271C, [0x1A, 0x02, 0x08, 10]), (0x2727, [0x1A, 0x02, 0x08, 3]), (0x2822, [0x1A, 0x02, 0x08, 2]),
            (0x271C, [0x1A, 0x02, 0x08]), (0x271C, [0x18, 0x00]), (0x2711, [0x18, 0x00]), (0x2781, []),
        ] as [(UInt16, [UInt8])] {
            #expect(settings.answer(to: SimulatedRequest(kind: kind, transaction: 1, body: body)) == nil)
        }
        #expect(settings == before)
    }
}
