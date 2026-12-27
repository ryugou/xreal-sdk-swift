/// 模擬メガネの情報と設定です。1Sで記録された形で、読み取りと変更に応えます。
struct MockGlassesSettings: Sendable, Equatable {
    var softwareVersion = "1.2.3.20260102030405"
    var dspVersion = "15.A.01.002_20260102"
    var calibration = ""
    var brightness: UInt8 = 5
    var dimming: UInt8 = 1
    var displayMode: UInt8 = 0

    /// 応答の本体です。1Sでの動作が記録されていない番号と形には `nil` を返します。
    mutating func answer(kind: UInt16, body: [UInt8]) -> [UInt8]? {
        switch (kind, body) {
        case (0x271D, [0x18, 0x00]): Self.text(softwareVersion)
        case (0x272D, [0x18, 0x00]): Self.text(dspVersion)
        case (0x271F, [0x18, 0x00]): Self.text(calibration)
        case (0x2821, [0x18, 0x00]): displayMode == 0 ? [0x22, 0x00] : [0x22, 0x02, 0x10, displayMode]
        case (0x271C, _): set(\.brightness, 0...9, body)
        case (0x2727, _): set(\.dimming, 0...2, body)
        case (0x2822, _): set(\.displayMode, 0...1, body)
        default: nil
        }
    }

    private mutating func set(
        _ setting: WritableKeyPath<Self, UInt8>, _ values: ClosedRange<UInt8>, _ body: [UInt8]
    ) -> [UInt8]? {
        guard body.count == 4, body.starts(with: [0x1A, 0x02, 0x08]), values.contains(body[3]) else { return nil }
        self[keyPath: setting] = body[3]
        return [0x22, 0x00]
    }

    private static func text(_ text: String) -> [UInt8] {
        let value = field(0x12, [UInt8](text.utf8))
        return field(0x22, value)
    }

    /// 長さは、下位から7ビットずつに分け、続きがあるバイトの最上位ビットを立てます。
    private static func field(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        var (length, bytes) = (content.count, [tag])
        while length > 0x7F {
            bytes.append(UInt8(length & 0x7F) | 0x80)
            length >>= 7
        }
        return bytes + [UInt8(length)] + content
    }
}
