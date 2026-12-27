import simd
import SwiftUI

/// 模擬のメガネを、画面から動かす部品です。
///
/// 上の枠に触れるかドラッグすると、頭がその方を向きます。枠の中央が正面で、左右の端は90度、上下の端は45度です。下には、メガネのボタンと、ケーブルの抜き差しの切り替えが並びます。メガネのボタンは、触れている間、押したままになります。
public struct GlassesSimulatorView: View {
    @Bindable private var simulator = GlassesSimulator.shared

    public init() {}

    public var body: some View {
        VStack(spacing: 12) {
            HeadPad(orientation: Binding { simulator.headOrientation } set: { simulator.turnHead(toward: $0) })
            HStack(spacing: 8) {
                GlassesButtonKey(button: .x, title: "X")
                GlassesButtonKey(button: .plus, title: "+")
                GlassesButtonKey(button: .minus, title: "−")
                GlassesButtonKey(button: .quick, title: "Quick")
                Toggle(isOn: $simulator.isPluggedIn) {
                    Image(systemName: simulator.isPluggedIn ? "cable.connector" : "cable.connector.slash")
                }
                .toggleStyle(.button)
            }
        }
    }
}

/// 触れたところの方へ、頭を向ける枠です。
struct HeadPad: View {
    /// 枠の端の、左右と上下の角度（rad）です。
    static let reach = SIMD2<Float>(.pi / 2, .pi / 4)

    @Binding var orientation: simd_quatf

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary)
                Rectangle().fill(.secondary).frame(height: 1)
                Rectangle().fill(.secondary).frame(width: 1)
                Circle().fill(.tint).frame(width: 24, height: 24)
                    .position(Self.point(toward: orientation, in: geometry.size))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                orientation = Self.orientation(toward: $0.location, in: geometry.size)
            })
        }
        .aspectRatio(2, contentMode: .fit)
    }

    /// 枠の中の位置が表す、頭の向きです。枠の外は、いちばん近い端とします。
    static func orientation(toward point: CGPoint, in size: CGSize) -> simd_quatf {
        let place = simd_clamp(
            SIMD2(Float(point.x / size.width), Float(point.y / size.height)) * 2 - 1, [-1, -1], [1, 1])
        let angles = -place * reach
        return simd_quatf(angle: angles.x, axis: [0, 1, 0]) * simd_quatf(angle: angles.y, axis: [1, 0, 0])
    }

    /// 頭の向きを表す、枠の中の位置です。枠に入らない向きは、いちばん近い端とします。
    static func point(toward orientation: simd_quatf, in size: CGSize) -> CGPoint {
        let front = HeadPose(orientation: orientation).direction
        let angles = SIMD2(atan2(front.x, -front.z), -asin(min(max(front.y, -1), 1)))
        let place = (simd_clamp(angles / reach, [-1, -1], [1, 1]) + 1) / 2
        return CGPoint(x: size.width * CGFloat(place.x), y: size.height * CGFloat(place.y))
    }
}

/// 触れている間、メガネのボタンを押したままにします。
private struct GlassesButtonKey: View {
    let button: GlassesButton
    let title: String
    @GestureState private var isPressed = false

    var body: some View {
        Text(verbatim: title)
            .fontWeight(.semibold)
            .frame(minWidth: 28)
            .padding(8)
            .background(isPressed ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 8))
            .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { _, isPressed, _ in isPressed = true })
            .onChange(of: isPressed) { GlassesSimulator.shared.press(button, isPressed: isPressed) }
    }
}
