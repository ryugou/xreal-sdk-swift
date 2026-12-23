import Foundation
import Metal

/// 目ごとの画像を描くテクスチャです。使う処理がすべて終わると、次の画像のために返します。
final class SpacePicture: @unchecked Sendable {
    let layout: SpaceLayout
    /// 描く処理に渡した、頭の姿勢です。
    let pose: HeadPose
    let textures: [any MTLTexture]
    let pool: SpacePicturePool

    fileprivate init(layout: SpaceLayout, pose: HeadPose, textures: [any MTLTexture], pool: SpacePicturePool) {
        self.layout = layout
        self.pose = pose
        self.textures = textures
        self.pool = pool
    }

    deinit {
        pool.recycle(textures)
    }
}

/// 使い終わったテクスチャを取っておき、使い回します。
final class SpacePicturePool: @unchecked Sendable {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm_srgb

    private let device: any MTLDevice
    private let lock = NSLock()
    private var free: [[any MTLTexture]] = []

    init(device: any MTLDevice) {
        self.device = device
    }

    /// 大きさと枚数の合う画像です。
    func picture(for layout: SpaceLayout, pose: HeadPose) throws -> SpacePicture {
        let reused = lock.withLock {
            free.removeAll { $0.count != layout.viewpoints.count || $0[0].width != layout.width || $0[0].height != layout.height }
            return free.popLast()
        }
        let textures = try reused ?? layout.viewpoints.map { _ in
            try device.makeTexture(Self.pixelFormat, width: layout.width, height: layout.height, usage: [.renderTarget, .shaderRead])
        }
        return SpacePicture(layout: layout, pose: pose, textures: textures, pool: self)
    }

    fileprivate func recycle(_ textures: [any MTLTexture]) {
        lock.withLock { free.append(textures) }
    }
}
