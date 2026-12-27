import simd

/// 映像の1コマです。大きさの違う画像を並べて、カメラの視野と合わせて持ちます。
struct CameraPicture: Sendable {
    let lens: LensModel
    /// 半分ずつ縮めた画像です。最初がもとの大きさです。
    let levels: [GrayImage]
    /// 映像に写る方向の、正面からの離れ方の上限です。ゆがみの式は、これより離れると正しくなくなります。
    private let reach: Double

    init(_ image: GrayImage, lens: LensModel) {
        self.lens = lens
        levels = image.pyramid()
        reach = LensModel.corners.map { simd_length(lens.direction(at: $0)) }.reduce(0, max)
    }

    /// この方向が写る、画像の中の位置です。画像の外なら `nil` です。
    func place(toward direction: SIMD2<Double>, level: Int) -> SIMD2<Double>? {
        guard simd_length(direction) <= reach else { return nil }
        let place = lens.projected(direction) * size(of: level) - 0.5
        let end = size(of: level) - 1
        return place.x >= 0 && place.y >= 0 && place.x <= end.x && place.y <= end.y ? place : nil
    }

    /// 画像の中の位置に写る方向です。
    func direction(at place: SIMD2<Double>, level: Int) -> SIMD2<Double> {
        lens.direction(at: (place + 0.5) / size(of: level))
    }

    /// 正面で、見える方向が1だけ変わるときに、画像の中で動く画素の数です。
    func scale(of level: Int) -> SIMD2<Double> { lens.focalLength * size(of: level) }

    private func size(of level: Int) -> SIMD2<Double> { [Double(levels[level].width), Double(levels[level].height)] }
}
