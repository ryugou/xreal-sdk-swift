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

    /// - Parameters:
    ///   - vertex: 頂点の場所を決める処理の名前です。
    ///   - fragment: 画素の色を決める処理の名前です。
    ///   - format: 描く先の画素の形式です。
    func pipeline(vertex: String, fragment: String, format: MTLPixelFormat) throws -> any MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: vertex)
        descriptor.fragmentFunction = library.makeFunction(name: fragment)
        descriptor.colorAttachments[0].pixelFormat = format
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// 描く命令の入れ物と、命令を入れる口です。描く先は、黒で塗ってから使います。
    func startDrawing(onto target: any MTLTexture) throws(MetalUnavailable) -> (any MTLCommandBuffer, any MTLRenderCommandEncoder) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw MetalUnavailable() }
        return (commands, encoder)
    }
}

extension MTLDevice {
    /// テクスチャの1辺の画素数の上限です。超えると、Metalは誤りを返さず、アプリが異常終了します。
    ///
    /// 値はAppleの表（https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf）によります。小さい方は、iOSシミュレータの値です。
    var longestTextureSide: Int { supportsFamily(.apple3) || supportsFamily(.mac2) ? 16_384 : 8192 }

    /// GPUだけが読み書きするテクスチャです。
    func makeTexture(_ format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage) throws -> any MTLTexture {
        guard (1...longestTextureSide).contains(width), (1...longestTextureSide).contains(height) else {
            throw UnsupportedTextureSize(width: width, height: height)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = usage
        descriptor.storageMode = .private
        guard let texture = makeTexture(descriptor: descriptor) else { throw MetalUnavailable() }
        return texture
    }
}
