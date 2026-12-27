import Foundation
import Testing
@testable import XrealEye

/// メガネが自分から送る知らせの読み方です。
struct GlassesEventTests {
    /// ボタンの知らせの本体です。64バイトのうち、先頭のボタンの番号と状態だけに意味を持たせます。
    static func button(_ number: UInt8, state: UInt8) -> [UInt8] {
        [number, 0, 0, 0, state, 0, 0, 0] + [UInt8](repeating: 0xA5, count: 56)
    }

    private static func event(_ kind: UInt16, _ payload: [UInt8]) -> GlassesEvent? {
        GlassesEvent(EyeMessage(kind: kind, payload: Data(payload)))
    }

    @Test(arguments: [(1, .x), (2, .plus), (3, .minus), (4, .quick)] as [(UInt8, GlassesButton)])
    func ボタンの番号と押したか離したかを読む(number: UInt8, button: GlassesButton) {
        #expect(Self.event(0x272E, Self.button(number, state: 1)) == .button(button, isPressed: true))
        #expect(Self.event(0x272E, Self.button(number, state: 2)) == .button(button, isPressed: false))
    }

    @Test func 知らないボタンと状態と長さは読まない() {
        #expect(Self.event(0x272E, Self.button(0, state: 1)) == nil)
        #expect(Self.event(0x272E, Self.button(5, state: 1)) == nil)
        #expect(Self.event(0x272E, Self.button(1, state: 0)) == nil)
        #expect(Self.event(0x272E, Self.button(1, state: 3)) == nil)
        #expect(Self.event(0x272E, Array(Self.button(1, state: 1).dropLast())) == nil)
        #expect(Self.event(0x272E, []) == nil)
        // 番号の上位のバイトも読みます。
        var large = Self.button(1, state: 1)
        large[3] = 1
        #expect(Self.event(0x272E, large) == nil)
    }

    @Test func 温度とセンサーの番号を読み番号が省かれていれば0とする() {
        #expect(Self.event(0x278A, [0x1A, 0x07, 0x08, 0x03, 0x15, 0, 0, 0x2A, 0x42]) == .temperature(42.5, sensor: 3))
        #expect(Self.event(0x278A, [0x1A, 0x05, 0x15, 0, 0, 0x60, 0xC1]) == .temperature(-14, sensor: 0))
    }

    @Test(arguments: [
        [], [0x1A, 0x00], [0x1A, 0x02, 0x08, 0x01], [0x18, 0x01], [0x1A, 0x07, 0x08, 0x01, 0x15, 0, 0, 0x48],
        [0x1A, 0x05, 0x15, 0, 0, 0xC0, 0x7F], [0x1A, 0x05, 0x15, 0, 0, 0x80, 0x7F],
        [0x1A, 0x07, 0x0A, 0x00, 0x15, 0, 0, 0x48, 0x42],
    ] as [[UInt8]])
    func 読めない温度は知らせない(payload: [UInt8]) {
        #expect(Self.event(0x278A, payload) == nil)
    }

    @Test func 画面の信号が届いているかどうかを読む() {
        #expect(Self.event(0x2766, [0x18, 0x01]) == .displaySignal(isPresent: true))
        #expect(Self.event(0x2766, [0x18, 0x02]) == .displaySignal(isPresent: false))
        #expect(Self.event(0x2766, [0x18, 0x03]) == nil)
        #expect(Self.event(0x2766, [0x18]) == nil)
        #expect(Self.event(0x2766, []) == nil)
    }

    @Test(arguments: [0x2712, 0x273D, 0x2785, 0x271D] as [UInt16])
    func 使わない種類は知らせない(kind: UInt16) {
        #expect(Self.event(kind, [0x18, 0x01]) == nil)
        #expect(Self.event(kind, Self.button(1, state: 1)) == nil)
    }
}
