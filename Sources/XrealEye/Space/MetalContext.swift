import CoreVideo
import Foundation
import Metal

/// Metalが、理由を示さずに、求めたものを作れませんでした。GPUを使えない環境と、GPUの資源が足りないときに起きます。
struct MetalUnavailable: Error {}

/// テクスチャにできない大きさの画像です。
struct UnsupportedTextureSize: Error, Equatable {
    let width: Int
    let height: Int
}

/// GPUで描くために、最初に一度だけ用意するものです。
struct MetalContext {
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let library: any MTLLibrary

    /// - Parameter source: GPUの処理です。
    init(source: String) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw MetalUnavailable()
        }
        self.device = device
        self.queue = queue
        library = try device.makeLibrary(source: source, options: nil)
    }

    /// 透明なところから、先に描いたものが見えるように重ねる描き方です。
    ///
    /// - Parameters:
    ///   - vertex: 頂点の場所を決める処理の名前です。
    ///   - fragment: 画素の色を決める処理の名前です。色には、不透明度を掛けておきます。
    ///   - format: 描く先の画素の形式です。
    func overlay(vertex: String, fragment: String, format: MTLPixelFormat) throws -> any MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = format
        color.isBlendingEnabled = true
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// 描く命令の入れ物と、命令を入れる口です。描く先は、先に塗りつぶします。
    ///
    /// - Parameter isOpaque: `true` なら黒で、`false` なら透明で塗ります。
    func startDrawing(
        onto target: any MTLTexture, isOpaque: Bool = true
    ) throws(MetalUnavailable) -> (any MTLCommandBuffer, any MTLRenderCommandEncoder) {
        guard let commands = queue.makeCommandBuffer() else { throw MetalUnavailable() }
        return (commands, try commands.startDrawing(onto: target, isOpaque: isOpaque))
    }
}

extension MTLCommandBuffer {
    /// 続けて別の先に描く、命令を入れる口です。描く先の塗り方は、``MetalContext/startDrawing(onto:isOpaque:)`` と同じです。
    func startDrawing(onto target: any MTLTexture, isOpaque: Bool) throws(MetalUnavailable) -> any MTLRenderCommandEncoder {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: isOpaque ? 1 : 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = makeRenderCommandEncoder(descriptor: pass) else { throw MetalUnavailable() }
        return encoder
    }

    /// 命令をGPUに送り、終わるまで待ちます。途中で失敗すれば、理由を投げます。
    func finish() throws {
        commit()
        waitUntilCompleted()
        if let error { throw error }
    }
}

extension MTLDevice {
    /// テクスチャの1辺の画素数の上限です。超えると、Metalは誤りを返さず、アプリが異常終了します。
    ///
    /// 値はAppleの表（https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf）によります。小さい方は、iOSシミュレータの値です。
    var longestTextureSide: Int { supportsFamily(.apple3) || supportsFamily(.mac2) ? 16_384 : 8192 }

    /// GPUだけが読み書きするテクスチャです。
    ///
    /// - Parameter isMipmapped: `true` なら、半分ずつに縮めた画像の入れ物も付けます。
    func makeTexture(
        _ format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage, isMipmapped: Bool = false
    ) throws -> any MTLTexture {
        let shape = try textureShape(format, width: width, height: height, usage: usage, isMipmapped: isMipmapped)
        shape.storageMode = .private
        guard let texture = makeTexture(descriptor: shape) else { throw MetalUnavailable() }
        return texture
    }

    /// 画像の画素を、写さずに使うテクスチャです。画像は、GPUが使い終わるまで持ち続けます。
    func makeTexture(sharing buffer: CVPixelBuffer, format: MTLPixelFormat, usage: MTLTextureUsage) throws -> any MTLTexture {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else {
            throw NSError(status: kCVReturnPixelBufferNotMetalCompatible)
        }
        let shape = try textureShape(
            format, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), usage: usage)
        guard let texture = makeTexture(descriptor: shape, iosurface: surface, plane: 0) else { throw MetalUnavailable() }
        return texture
    }

    /// GPUに渡す値の並びです。
    func makeBuffer(of values: [SIMD2<Float>]) throws(MetalUnavailable) -> any MTLBuffer {
        guard let buffer = makeBuffer(bytes: values, length: MemoryLayout<SIMD2<Float>>.stride * values.count) else {
            throw MetalUnavailable()
        }
        return buffer
    }

    private func textureShape(
        _ format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage, isMipmapped: Bool = false
    ) throws(UnsupportedTextureSize) -> MTLTextureDescriptor {
        guard (1...longestTextureSide).contains(width), (1...longestTextureSide).contains(height) else {
            throw UnsupportedTextureSize(width: width, height: height)
        }
        let shape = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: isMipmapped)
        shape.usage = usage
        return shape
    }
}
