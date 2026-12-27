import Foundation
import Testing
@testable import XrealEye

/// 頭の正面にあるものを、見続けて選ぶ処理です。
struct GazeSelectorTests {
    private static let frame = 1.0 / 60

    private var gaze = GazeSelector<String>()

    /// 同じものを `duration` 秒だけ見て、選ばれたものを順に返します。
    private mutating func look(at seen: String?, for duration: Double) throws -> [String] {
        try (0..<Int((duration / Self.frame).rounded())).compactMap { _ in try gaze.update(seen, elapsed: Self.frame) }
    }

    @Test mutating func 決めた時間だけ見続けると一度だけ選ばれる() throws {
        #expect(try look(at: "再生", for: 0.95).isEmpty)
        #expect(gaze.target == "再生")
        #expect(try look(at: "再生", for: 0.1) == ["再生"])
        #expect(gaze.progress == 1)
        #expect(try look(at: "再生", for: 5).isEmpty)
        #expect(gaze.progress == 1)
    }

    @Test mutating func 進み具合は見続けた時間に合わせて増える() throws {
        #expect(gaze.progress == 0)
        _ = try look(at: "再生", for: 0.5)
        #expect(abs(gaze.progress - 0.5) < 0.02)
        gaze = try GazeSelector(dwell: 2)
        _ = try look(at: "再生", for: 0.5)
        #expect(abs(gaze.progress - 0.25) < 0.02)
    }

    @Test(arguments: [nil, "次へ"] as [String?]) mutating func 少し外れて戻ると続きから数える(other: String?) throws {
        _ = try look(at: "再生", for: 0.6)
        let before = gaze.progress
        #expect(try look(at: other, for: 0.15).isEmpty)
        #expect(gaze.target == "再生")
        #expect(gaze.progress == before)
        #expect(try look(at: "再生", for: 0.35).isEmpty)
        #expect(try look(at: "再生", for: 0.1) == ["再生"])
    }

    @Test mutating func 短く外れることを繰り返しても見続けているとみなす() throws {
        for _ in 0..<5 {
            #expect(try look(at: "再生", for: 0.1).isEmpty)
            #expect(try look(at: nil, for: 0.15).isEmpty)
        }
        #expect(gaze.target == "再生")
        #expect(gaze.progress > 0.3)
    }

    @Test mutating func 長く外れると最初から数え直す() throws {
        _ = try look(at: "再生", for: 0.9)
        _ = try look(at: nil, for: 0.3)
        #expect(gaze.target == nil)
        #expect(gaze.progress == 0)
        #expect(try look(at: "再生", for: 0.9).isEmpty)
    }

    @Test mutating func 別のものを見続けるとそちらに移って最初から数える() throws {
        _ = try look(at: "再生", for: 0.9)
        #expect(try look(at: "次へ", for: 0.3).isEmpty)
        #expect(gaze.target == "次へ")
        #expect(gaze.progress < 0.15)
        #expect(try look(at: "次へ", for: 1) == ["次へ"])
    }

    @Test mutating func いったん外れるともう一度選べる() throws {
        #expect(try look(at: "再生", for: 1.1) == ["再生"])
        _ = try look(at: nil, for: 0.3)
        #expect(try look(at: "再生", for: 1.1) == ["再生"])
    }

    @Test mutating func 描画が止まっていた時間は見続けた時間に数えない() throws {
        _ = try look(at: "再生", for: 0.1)
        #expect(try gaze.update("再生", elapsed: 60) == nil)
        #expect(gaze.progress < 0.21)
    }

    @Test mutating func 時間が進んでいなければ数えない() throws {
        _ = try look(at: "再生", for: 0.5)
        let before = gaze.progress
        #expect(try gaze.update("再生", elapsed: 0) == nil)
        #expect(gaze.progress == before)
    }

    @Test mutating func 見続ける時間を0にすると見てすぐに選ばれる() throws {
        gaze = try GazeSelector(dwell: 0)
        #expect(try look(at: "再生", for: 0.05) == ["再生"])
    }

    @Test mutating func 外れてもよい時間を変えられる() throws {
        gaze = try GazeSelector(dwell: 1, tolerance: 0.5)
        _ = try look(at: "再生", for: 0.5)
        _ = try look(at: nil, for: 0.4)
        #expect(gaze.target == "再生")
        _ = try look(at: nil, for: 0.2)
        #expect(gaze.target == nil)
        gaze = try GazeSelector(dwell: 1, tolerance: 0)
        _ = try look(at: "再生", for: 0.5)
        _ = try look(at: nil, for: Self.frame)
        #expect(gaze.target == nil)
    }

    @Test(arguments: [-0.001, -1, .infinity]) func 使えない時間は拒む(seconds: Double) {
        #expect(throws: GazeSelectorError.invalidDwell(seconds)) { try GazeSelector<String>(dwell: seconds) }
        #expect(throws: GazeSelectorError.invalidTolerance(seconds)) { try GazeSelector<String>(dwell: 1, tolerance: seconds) }
        #expect(throws: GazeSelectorError.invalidElapsed(seconds)) {
            var gaze = GazeSelector<String>()
            return try gaze.update("再生", elapsed: seconds)
        }
    }

    @Test func 数でない時間は拒む() {
        #expect(throws: GazeSelectorError.self) { try GazeSelector<String>(dwell: .nan) }
        #expect(throws: GazeSelectorError.self) { try GazeSelector<String>(dwell: 1, tolerance: .nan) }
    }

    @Test(arguments: [-1, .infinity, .nan], ["再生", "次へ", nil]) mutating func 使えない時間を渡すと何も反映しない(
        elapsed: Double, seen: String?
    ) throws {
        _ = try look(at: "再生", for: 0.5)
        let before = (gaze.target, gaze.progress)
        #expect(throws: GazeSelectorError.self) { try gaze.update(seen, elapsed: elapsed) }
        #expect((gaze.target, gaze.progress) == before)
    }
}
