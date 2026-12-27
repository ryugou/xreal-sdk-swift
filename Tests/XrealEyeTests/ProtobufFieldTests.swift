import Testing
@testable import XrealEye

/// protobufの形の欄の読み方です。
struct ProtobufFieldTests {
    @Test func 数と並んだバイトと固定長の欄を届いた順に読む() {
        let bytes: [UInt8] = [0x08, 0x96, 0x01, 0x12, 0x02, 0xAA, 0xBB, 0x1D, 0x01, 0x02, 0x03, 0x04]
        #expect(ProtobufField.all(in: bytes) == [
            ProtobufField(number: 1, value: .number(150)),
            ProtobufField(number: 2, value: .bytes([0xAA, 0xBB])),
            ProtobufField(number: 3, value: .fixed32(0x0403_0201)),
        ])
        #expect(ProtobufField.all(in: []) == [])
        #expect(ProtobufField.all(in: [0x12, 0x00]) == [ProtobufField(number: 2, value: .bytes([]))])
    }

    @Test func 最も大きい数と2バイトの欄の番号を読む() {
        let largest = [0x08] + [UInt8](repeating: 0xFF, count: 9) + [0x01]
        #expect(ProtobufField.all(in: largest) == [ProtobufField(number: 1, value: .number(.max))])
        #expect(ProtobufField.all(in: [0x80, 0x01, 0x05]) == [ProtobufField(number: 16, value: .number(5))])
    }

    static let unreadable: [[UInt8]] = [
        [0x08], [0x08, 0x80], [0x12, 0x03, 0xAA, 0xBB], [0x12], [0x1D, 0x01, 0x02, 0x03], [0x80],
        // 欄の番号が0です。
        [0x00, 0x01],
        // 使わない形です。
        [0x09, 0, 0, 0, 0, 0, 0, 0, 0], [0x0B], [0x0C], [0x0E], [0x0F],
        // 数が64ビットを超えて続きます。
        [0x08] + [UInt8](repeating: 0x80, count: 10) + [0x01],
        // 長さが残りよりずっと大きいです。
        [0x12] + [UInt8](repeating: 0xFF, count: 9) + [0x01],
        // 読める欄の後ろが途切れています。
        [0x08, 0x01, 0x12],
    ]

    @Test(arguments: unreadable)
    func 途中で切れているか知らない形なら読まない(bytes: [UInt8]) {
        #expect(ProtobufField.all(in: bytes) == nil)
    }
}
