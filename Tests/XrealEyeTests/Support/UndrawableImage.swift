import CoreImage

/// 描こうとすると、必ず失敗する画像です。
final class UndrawableImage: CIImageProcessorKernel {
    static func make() throws -> CIImage {
        try apply(withExtent: CGRect(x: 0, y: 0, width: 64, height: 32), inputs: nil, arguments: nil)
    }

    override class func process(
        with inputs: [any CIImageProcessorInput]?, arguments: [String: Any]?, output: any CIImageProcessorOutput
    ) throws { throw CocoaError(.featureUnsupported) }
}
