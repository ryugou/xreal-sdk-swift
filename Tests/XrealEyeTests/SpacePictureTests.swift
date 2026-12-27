import Metal
import simd
import Testing
@testable import XrealEye

struct SpacePictureTests {
    @Test func GPUが読んでいるテクスチャには描かせず終われば使い回す() async throws {
        let compositor = try SpaceCompositor.shared.get()
        let pool = SpacePicturePool(device: compositor.device)
        let layout = SpaceLayout(displayMode: .mono, calibration: .typical, width: 16, height: 9)
        let screen = try TestTexture(width: 16, height: 9, pixelFormat: SpaceCompositor.screenFormat)
        let blocker = try #require(compositor.device.makeSharedEvent())
        var used: Set<ObjectIdentifier> = []
        // 出し終えた画像を持っているのは、GPUだけです。
        for _ in 0..<3 {
            let picture = try pool.picture(for: layout, pose: .front)
            used.insert(ObjectIdentifier(picture.textures[0]))
            let commands = try compositor.compose(picture, [], on: layout.screens, for: .front, onto: screen.texture)
            commands.encodeWaitForEvent(blocker, value: 1)
            commands.commit()
        }
        #expect(used.count == 3)
        blocker.signaledValue = 1
        // GPUが読み終えると戻ります。取り出した画像は持ち続けて、3枚とも出てくるまで待ちます。
        var taken: [SpacePicture] = []
        #expect(await waitUntil {
            if let picture = try? pool.picture(for: layout, pose: .front) { taken.append(picture) }
            return used.isSubset(of: taken.map { ObjectIdentifier($0.textures[0]) })
        })
    }

    @Test func いくつものスレッドから取り出して返しても同じテクスチャを重ねて渡さない() async throws {
        let pool = SpacePicturePool(device: try SpaceCompositor.shared.get().device)
        let layout = SpaceLayout(displayMode: .mono, calibration: .typical, width: 16, height: 9)
        let (used, shared) = (LockedBox<Set<ObjectIdentifier>>([]), LockedBox(0))
        await repeatConcurrently(20_000) { _ in
            guard let picture = try? pool.picture(for: layout, pose: .front) else { return }
            let texture = ObjectIdentifier(picture.textures[0])
            used.mutate { if !$0.insert(texture).inserted { shared.mutate { $0 += 1 } } }
            used.mutate { $0.remove(texture) }
        }
        #expect(shared.value == 0)
    }

    @Test func 渡す姿勢が描くときの姿勢と違っても同じところを描かせる() throws {
        let pool = SpacePicturePool(device: try SpaceCompositor.shared.get().device)
        let layout = SpaceLayout(displayMode: .stereo, calibration: .uneven, width: 32, height: 9)
        let picture = try pool.picture(for: layout, pose: .turned(left: 20, up: -5, tilted: 8))
        #expect(picture.targets(for: picture.pose).map(\.viewpoint) == layout.viewpoints)
        let pose = HeadPose.turned(left: 17, up: 3, tilted: -4)
        let viewpoints = picture.targets(for: pose).map(\.viewpoint)
        #expect(viewpoints.map(\.lens) == layout.viewpoints.map(\.lens))
        for (given, expected) in zip(viewpoints, layout.viewpoints) {
            #expect(simd_almost_equal_elements(given.transform(for: pose), expected.transform(for: picture.pose), 1e-5))
        }
    }
}
