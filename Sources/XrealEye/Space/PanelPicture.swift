import CoreVideo
import Foundation
import Metal
import simd
import VideoToolbox

/// 画面に出す、板1枚分の画像と形です。
struct PanelPicture: @unchecked Sendable {
    let content: PanelImage.Content
    let placement: GlassesPanel.Placement

    /// 板の中の位置を、空間か頭の座標に直す行列です。板の中の位置は、中心を原点とし、幅と高さを1とします。
    var transform: simd_float4x4 {
        let pixels = placement.area(for: 0).size * [Float(content.texture.width), Float(content.texture.height)]
        let height = placement.height ?? placement.width * pixels.y / pixels.x
        let orientation = placement.orientation ?? .facingViewer(from: placement.position)
        return simd_float4x4(orientation: orientation, position: placement.position)
            * simd_float4x4(diagonal: [placement.width, height, 1, 1])
    }

    /// 座標の中心から見て、この方向にある板の場所です。板から外れていれば `nil` です。
    ///
    /// - Parameter direction: 空間か頭の座標での方向です。長さは1です。
    /// - Returns: 片目に見せる画像の中の位置と、中心からの距離です。位置は、左上を(0, 0)、右下を(1, 1)とします。
    func place(toward direction: SIMD3<Float>) -> (point: SIMD2<Float>, distance: Float)? {
        let columns = transform.columns
        let (side, up, middle) = (simd_make_float3(columns.0), simd_make_float3(columns.1), simd_make_float3(columns.3))
        // 中心からの線が、板の面に当たる位置です。面と平行なら、答えは数になりません。
        let hit = simd_float3x3(side, up, -direction).inverse * -middle
        guard abs(hit.x) <= 0.5, abs(hit.y) <= 0.5, hit.z > 0 else { return nil }
        return ([hit.x + 0.5, 0.5 - hit.y], hit.z)
    }
}

extension GlassesPanel.Placement {
    /// この目に見せる、画像の中の範囲です。左上を(0, 0)、右下を(1, 1)とします。
    ///
    /// - Parameter eye: 左目と、両目に同じ画面を見せるときは0、右目は1です。
    func area(for eye: Int) -> (origin: SIMD2<Float>, size: SIMD2<Float>) {
        switch stereoLayout {
        case nil: ([0, 0], [1, 1])
        case .sideBySide: ([Float(eye) / 2, 0], [0.5, 1])
        case .topAndBottom: ([0, Float(eye) / 2], [1, 0.5])
        }
    }
}

extension simd_quatf {
    /// 左右の向きが決まる、真上や真下からの傾きの下限です。傾きの正弦です。
    private static let leastSlant: Float = 1e-4

    /// この場所にある板の表を、座標の中心に向ける向きです。左右には傾けません。
    fileprivate static func facingViewer(from position: SIMD3<Float>) -> simd_quatf {
        guard simd_length(position) > 0 else { return simd_quatf(angle: 0, axis: [0, 1, 0]) }
        let front = -simd_normalize(position)
        let side = simd_cross([0, 1, 0], front)
        // 真上と真下では、正面から見上げたときと見下ろしたときの向きにします。
        let right = simd_length(side) > leastSlant ? simd_normalize(side) : [1, 0, 0]
        return simd_quatf(simd_float3x3(right, simd_cross(front, right), front))
    }
}

/// 板に映す画像を、GPUが読める形で持ちます。
final class PanelImage: @unchecked Sendable {
    struct Content {
        let texture: any MTLTexture
        /// テクスチャの中身です。GPUが読み終わるまで持ち、ほかの画像に使い回されないようにします。
        let buffer: CVPixelBuffer
        /// 利用側から受け取った画像です。
        fileprivate let source: CVPixelBuffer

        /// - Parameters:
        ///   - buffer: BGRAに直した画像です。直さなくてよければ、受け取った画像です。
        ///   - source: 利用側から受け取った画像です。
        init(_ buffer: CVPixelBuffer, from source: CVPixelBuffer, device: any MTLDevice) throws {
            texture = try device.makeTexture(sharing: buffer, format: .bgra8Unorm_srgb, usage: .shaderRead)
            self.buffer = buffer
            self.source = source
        }
    }

    private let lock = NSLock()
    // 以下は `lock` で守ります。
    private var latest: Content?
    private var failures = FailureLog("GlassesPanel", "show picture")
    private var converter: VTPixelTransferSession?
    private let buffers = PictureBuffers()

    /// 新しい画像に替えます。`nil` と、読めない画像なら、前の画像のままです。
    ///
    /// - Returns: いま出す画像です。まだ受け取っていなければ `nil` です。
    func update(_ source: CVPixelBuffer?, device: any MTLDevice) -> Content? {
        lock.withLock {
            if let source, source !== latest?.source {
                latest = failures.attempt { try content(source, device: device) } ?? latest
            }
            return latest
        }
    }

    private func content(_ source: CVPixelBuffer, device: any MTLDevice) throws -> Content {
        let isReadable = CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA && CVPixelBufferGetIOSurface(source) != nil
        return try Content(isReadable ? source : converted(source), from: source, device: device)
    }

    /// GPUがそのまま読めない形式の画像を、BGRAに直します。
    private func converted(_ source: CVPixelBuffer) throws -> CVPixelBuffer {
        var status = converter == nil ? VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &converter) : noErr
        guard let converter else { throw NSError(status: status) }
        let buffer = try buffers.buffer(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
        status = VTPixelTransferSessionTransferImage(converter, from: source, to: buffer)
        guard status == noErr else { throw NSError(status: status) }
        return buffer
    }
}
