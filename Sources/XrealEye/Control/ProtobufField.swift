/// 制御のメッセージの中身を作る、protobufの形の欄です。
struct ProtobufField: Equatable {
    enum Value: Equatable {
        case number(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
    }

    /// 値の形を表す番号です。欄の見出しは、欄の番号を3ビット上げ、この番号を足したものです。
    private enum WireType {
        static let number: UInt64 = 0
        static let bytes: UInt64 = 2
        static let fixed32: UInt64 = 5
    }

    let number: UInt64
    let value: Value

    /// 並んだ欄を最後まで読みます。途中で切れているか、知らない形が混ざっていれば `nil` を返します。
    static func all(in bytes: [UInt8]) -> [ProtobufField]? {
        var rest = bytes[...]
        var fields: [ProtobufField] = []
        while !rest.isEmpty {
            guard let tag = varint(&rest), tag >> 3 > 0, let value = value(wireType: tag & 7, &rest) else { return nil }
            fields.append(ProtobufField(number: tag >> 3, value: value))
        }
        return fields
    }

    private static func value(wireType: UInt64, _ rest: inout ArraySlice<UInt8>) -> Value? {
        switch wireType {
        case WireType.number:
            return varint(&rest).map { .number($0) }
        case WireType.bytes:
            guard let length = varint(&rest), length <= rest.count else { return nil }
            defer { rest = rest.dropFirst(Int(length)) }
            return .bytes(Array(rest.prefix(Int(length))))
        case WireType.fixed32:
            let size = MemoryLayout<UInt32>.size
            guard rest.count >= size else { return nil }
            defer { rest = rest.dropFirst(size) }
            return .fixed32(Array(rest.prefix(size)).littleEndian(UInt32.self, at: 0))
        default:
            return nil
        }
    }

    /// 下位から7ビットずつ、最上位ビットが0のバイトまで続く整数です。
    private static func varint(_ rest: inout ArraySlice<UInt8>) -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: 0, to: UInt64.bitWidth, by: 7) {
            guard let byte = rest.popFirst() else { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }
}
