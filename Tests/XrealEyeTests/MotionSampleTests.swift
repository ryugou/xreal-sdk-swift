import Foundation
import Testing
@testable import XrealEye

/// 1Sが送るセンサーの値の読み方です。
struct MotionSampleTests {
    @Test(arguments: [0x2836, 0x2736] as [UInt16])
    func 観測された配置から時刻と角速度と加速度を読み上と手前を正にする(kind: UInt16) {
        var payload = Data(repeating: 0xEE, count: 128)
        payload.replaceSubrange(0x08..<0x10, with: [0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])
        payload.replaceSubrange(0x18..<0x1C, with: [0x0B, 0, 0, 0])
        // 角速度は 1、2、-0.5、加速度は 0.25、-8、4 です。
        payload.replaceSubrange(0x1C..<0x28, with: [0, 0, 0x80, 0x3F, 0, 0, 0, 0x40, 0, 0, 0, 0xBF])
        payload.replaceSubrange(0x28..<0x34, with: [0, 0, 0x80, 0x3E, 0, 0, 0, 0xC1, 0, 0, 0x80, 0x40])
        let expected = MotionSample(
            timestamp: 0x0102_0304_0506_0708, angularVelocity: [1, -2, 0.5], acceleration: [0.25, 8, -4])
        #expect(MotionSample(EyeMessage(kind: kind, payload: payload)) == expected)
        #expect(MotionSample(EyeMessage(kind: kind, payload: payload.prefix(0x34))) == expected)
    }

    @Test func 別の種類のメッセージと足りない長さは使わない() {
        let message = MotionSample.message(timestamp: 1, kind: 0x0B, [0, 0, 0, 0, -9.8, 0])
        #expect(MotionSample(message) != nil)
        #expect(MotionSample(EyeMessage(kind: 0x2785, payload: message.payload)) == nil)
        #expect(MotionSample(EyeMessage(kind: 0x2836, payload: message.payload.prefix(0x33))) == nil)
        #expect(MotionSample(EyeMessage(kind: 0x2836, payload: Data())) == nil)
    }

    @Test func 磁気の値とほかの種類の値は使わない() {
        #expect(MotionSample(MotionSample.magneticMessage(timestamp: 1)) == nil)
        #expect(MotionSample(MotionSample.message(timestamp: 1, kind: 0x04, [0, 0, 0, 0, -9.8, 0])) == nil)
        #expect(MotionSample(MotionSample.message(timestamp: 1, kind: 0x0C, [0, 0, 0, 0, -9.8, 0])) == nil)
    }

    @Test(arguments: [Float.nan, .infinity, -.infinity, 1e9, -1e9])
    func 数でない値とありえない大きさの値は使わない(broken: Float) {
        for index in 0..<6 {
            var values: [Float] = [0, 0, 0, 0, -9.8, 0]
            values[index] = broken
            #expect(MotionSample(MotionSample.message(timestamp: 1, kind: 0x0B, values)) == nil)
        }
    }
}
