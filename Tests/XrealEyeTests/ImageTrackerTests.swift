import CoreVideo
import Foundation
import simd
import Testing
@testable import XrealEye

/// コマを渡すと、画像の場所と向きを知らせることを確かめます。
struct ImageTrackerTests {
    private static let camera = PosterCamera.small
    private static let sheet = PosterCamera.Sheet(
        poster: Poster(seed: 1), position: [0.1, 0, -0.5], orientation: simd_quatf(angle: 0.4, axis: [0, 1, 0]))

    private static func tracker(
        _ onUpdate: @escaping @Sendable (ImageTrackingResult) -> Void
    ) throws -> ImageTracker {
        let image = try ReferenceImage(name: "表紙", image: sheet.poster.image(width: 800), width: sheet.width)
        return ImageTracker(images: [image], camera: camera.viewpoint, onUpdate: onUpdate)
    }

    /// - Parameter time: 撮影した時刻です。単位は秒です。
    private static func frame(_ buffer: CVPixelBuffer, at time: Double = 0) -> EyeFrame {
        EyeFrame(pixelBuffer: buffer, receivedAt: .now, capturedAt: UInt64(time * 1e9), sequence: 0)
    }

    @Test func 見つけるたびに知らせ見失うと1回だけ知らせる() async throws {
        let head = HeadPose.turned(left: 10, up: -5, tilted: 20)
        let seen = Self.frame(try await Self.camera.frame([Self.sheet], for: head))
        let blank = Self.frame(try await Self.camera.frame([]), at: 0.03)
        let log = LockedBox<[ImageTrackingResult]>([])
        let tracker = try Self.tracker { result in log.mutate { $0.append(result) } }
        for count in 1...2 {
            tracker.update(seen, for: head)
            try #require(await waitUntil { log.value.count == count })
            #expect(log.value[count - 1].failure == nil)
            let found = try #require(log.value[count - 1].image)
            #expect(found.name == "表紙")
            #expect(found.width == 0.3)
            #expect(abs(found.height - 0.21) < 1e-6)
            #expect(simd_distance(found.position, Self.sheet.position) < 0.002)
            #expect(found.orientation.angle(to: Self.sheet.orientation) < 1)
        }
        // 写っていないコマを渡し続けても、知らせるのは1回です。
        let start = ContinuousClock.now
        try #require(await waitUntil {
            tracker.update(blank)
            return log.value.count == 3
        })
        #expect(log.value[2] == ImageTrackingResult(image: nil, failure: nil))
        #expect(ContinuousClock.now - start > .milliseconds(400))
        try await Task.sleep(for: .milliseconds(700))
        tracker.update(blank)
        #expect(log.value.count == 3)
        let again = Self.frame(seen.pixelBuffer, at: 1.3)
        try #require(await waitUntil {
            tracker.update(again, for: head)
            return log.value.count == 4
        })
        #expect(log.value[3].image?.name == "表紙")
    }

    @Test func 調べている間に渡したコマは調べずコマが届かなくなれば見失ったと知らせる() async throws {
        let seen = Self.frame(try await Self.camera.frame([Self.sheet]))
        let log = LockedBox<[ImageTrackingResult]>([])
        let gate = DispatchSemaphore(value: 0)
        let tracker = try Self.tracker { result in
            log.mutate { $0.append(result) }
            // 合図があるまで、最初のコマを調べている途中のままにします。
            if log.value.count == 1 { gate.wait() }
        }
        tracker.update(seen)
        let isFound = await waitUntil { log.value.count == 1 }
        for _ in 0..<5 { tracker.update(seen) }
        gate.signal()
        try #require(isFound)
        try #require(await waitUntil { log.value.last == ImageTrackingResult(image: nil, failure: nil) })
        #expect(log.value.count == 2)
    }

    @Test func 探し直すまでの時間はコマを撮影した時刻で測る() async throws {
        let (blank, picture) = (try await Self.camera.frame([]), try await Self.camera.frame([Self.sheet]))
        let (early, late) = (Self.frame(picture, at: 1.05), Self.frame(picture, at: 1.2))
        let log = LockedBox<[ImageTrackingResult]>([])
        let tracker = try Self.tracker { result in log.mutate { $0.append(result) } }
        tracker.update(Self.frame(blank, at: 1))
        for _ in 0..<15 {
            tracker.update(early)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(log.value.isEmpty)
        try #require(await waitUntil {
            tracker.update(late)
            return !log.value.isEmpty
        })
    }

    @Test(arguments: [(640, 1), (1, 1)]) func 小さすぎる映像では何も知らせず次のコマから調べる(width: Int, height: Int) async throws {
        let small = Self.frame(try TestPicture.blank(width: width, height: height))
        let log = LockedBox<[ImageTrackingResult]>([])
        let tracker = try Self.tracker { result in log.mutate { $0.append(result) } }
        // 見つからなかった後は、0.1秒たってから撮影したコマで探し直します。
        let seen = Self.frame(try await Self.camera.frame([Self.sheet]), at: 1)
        tracker.update(small)
        try #require(await waitUntil {
            tracker.update(seen)
            return !log.value.isEmpty
        })
        #expect(log.value[0].image != nil)
    }

    @Test func 映像を調べられなくなったときと調べられるようになったときに1回ずつ知らせる() async throws {
        let seen = Self.frame(try await Self.camera.frame([Self.sheet]))
        let blank = Self.frame(try await Self.camera.frame([]), at: 1)
        let unreadable = Self.frame(try TestPicture.unreadable(width: 640, height: 360), at: 0.03)
        let log = LockedBox<[ImageTrackingResult]>([])
        let tracker = try Self.tracker { result in log.mutate { $0.append(result) } }
        tracker.update(seen)
        try #require(await waitUntil { log.value.count == 1 })
        let found = try #require(log.value[0].image)
        // 見失うまでの0.5秒の間は、最後に見つけた場所のままです。
        try #require(await waitUntil {
            tracker.update(unreadable)
            return log.value.count == 3
        })
        try #require(await waitUntil {
            tracker.update(blank)
            return log.value.count == 4
        })
        let failure = NSError(status: kCVReturnInvalidPixelFormat)
        #expect(log.value.dropFirst() == [
            ImageTrackingResult(image: found, failure: failure), ImageTrackingResult(image: nil, failure: failure),
            ImageTrackingResult(image: nil, failure: nil),
        ])
    }

    /// 板を描いた画面を、カメラの映像とみなします。
    @Test func 見つけた場所と向きは板を置いた場所と向きに合う() async throws {
        let poster = Self.sheet.poster
        let panel = try GlassesPanel(
            position: [0.1, 0.05, -0.8], width: 0.3, picture: TestPicture.drawing(of: poster.image(width: 800)))
        try panel.turn(to: simd_quatf(angle: 0.6, axis: simd_normalize([1, 1, 0.3])))
        let bench = try SpaceBench(width: 1280, height: 720, displayMode: .mono, panels: [panel])
        await bench.refresh()
        let log = LockedBox<[ImageTrackingResult]>([])
        let image = try ReferenceImage(name: "板", image: poster.image(width: 800), width: panel.width)
        let tracker = ImageTracker(images: [image], camera: GlassesCalibration.typical.centerEye) { result in
            log.mutate { $0.append(result) }
        }
        tracker.update(Self.frame(try bench.screen.picture()))
        try #require(await waitUntil { !log.value.isEmpty })
        let found = try #require(log.value[0].image)
        #expect(simd_distance(found.position, panel.position) < 0.0005)
        #expect(found.orientation.angle(to: try #require(panel.orientation)) < 0.5)
    }
}
