import SwiftUI
import Testing
@testable import XrealEye

/// 板に映すSwiftUIの表示の中の `Button` を、指して押せることを確かめます。
@MainActor
struct PanelButtonsTests {
    /// 100×40ポイントの `Button` です。
    private static func button(_ name: String, _ log: PressLog, color: PixelColor = .blue) -> some View {
        Button { log.names.append(name) } label: { Color(cgColor: color.cgColor).frame(width: 100, height: 40) }
    }

    private static func panel(
        points: CGFloat = 300, stereoLayout: GlassesPanel.StereoLayout? = nil, @ViewBuilder _ content: @escaping () -> some View
    ) throws -> GlassesPanel {
        let panel = try GlassesPanel(position: [0, 0, -1], width: 0.3, points: points, content: content)
        panel.stereoLayout = stereoLayout
        return panel
    }

    @Test func 指した場所のボタンだけを押す() throws {
        let log = PressLog()
        // 高さは140ポイントです。上に2つ、下に1つ並べます。
        let panel = try Self.panel {
            VStack(spacing: 60) {
                HStack(spacing: 100) {
                    Self.button("左上", log)
                    Self.button("右上", log)
                }
                Self.button("下", log)
            }
        }
        for (place, name) in [
            ([0.05, 0.1], "左上"), ([0.32, 0.27], "左上"), ([0.95, 0.1], "右上"), ([0.5, 0.95], "下"), ([0.5, 0.1], nil), ([0.5, 0.5], nil),
            ([0.05, 0.95], nil),
        ] as [(SIMD2<Float>, String?)] {
            log.names = []
            #expect(panel.press(at: place) == (name != nil), "\(place)")
            #expect(log.names == [name].compactMap { $0 }, "\(place)")
        }
    }

    @Test func 重なったボタンは手前のものを押す() throws {
        let log = PressLog()
        let panel = try Self.panel {
            ZStack {
                Self.button("奥", log).frame(width: 300)
                Self.button("手前", log).offset(x: 50)
            }
        }
        #expect(panel.press(at: [0.6, 0.5]))
        #expect(panel.press(at: [0.4, 0.5]))
        #expect(log.names == ["手前", "奥"])
    }

    @Test func 使えないボタンは押せず使えるようになると押せる() async throws {
        let (log, model) = (PressLog(), Model())
        let panel = try Self.panel { SwitchView(model: model, log: log) }
        #expect(!panel.press(at: [0.5, 0.5]))
        model.isEnabled = true
        #expect(await waitUntil { panel.press(at: [0.5, 0.5]) })
        #expect(log.names == ["押す0"])
    }

    @Test func 描き直した後は新しい動きをする() async throws {
        let (log, model) = (PressLog(), Model())
        model.isEnabled = true
        let panel = try Self.panel { SwitchView(model: model, log: log) }
        #expect(panel.press(at: [0.5, 0.5]))
        // 場所を変えずに、動きだけを変えます。
        model.count = 1
        #expect(await waitUntil {
            log.names = []
            return panel.press(at: [0.5, 0.5]) && log.names == ["押す1"]
        })
        model.isShown = false
        #expect(await waitUntil { !panel.press(at: [0.5, 0.5]) })
    }

    @Test func 表示の中の値も変えられる() async throws {
        let log = PressLog()
        let panel = try Self.panel { CounterView(log: log) }
        // 描き直すまでは、前の動きのままです。
        for count in 0..<3 {
            #expect(await waitUntil {
                log.names = []
                return panel.press(at: [0.5, 0.5]) && log.names == ["\(count)"]
            })
        }
    }

    @Test(arguments: [GlassesPanel.StereoLayout.sideBySide, .topAndBottom])
    func 並んだ左右の画像では左目に見えるボタンを押す(layout: GlassesPanel.StereoLayout) throws {
        let log = PressLog()
        let panel = try Self.panel(points: 200, stereoLayout: layout) {
            let views = ForEach(["左目", "右目"], id: \.self) { name in Self.button(name, log) }
            if layout == .sideBySide { HStack(spacing: 0) { views } } else { VStack(spacing: 0) { views } }
        }
        #expect(panel.press(at: [0.5, 0.9]))
        #expect(panel.press(at: [0.7, 0.5]))
        #expect(log.names == ["左目", "左目"])
    }

    @Test func 動画などの板にはボタンがない() throws {
        let panel = try GlassesPanel(position: [0, 0, -1], width: 0.3, picture: TestPicture.split())
        #expect(!panel.press(at: [0.5, 0.5]))
    }

    @Test func 指している間だけ見た目を変える() async throws {
        let log = PressLog()
        let content = PanelContent(width: 300) {
            AnyView(HStack(spacing: 100) {
                Self.button("左", log)
                Self.button("右", log)
            }.frame(height: 100))
        }
        /// 左右のボタンのすぐ外側の明るさです。
        func edges() -> [UInt8] {
            [104, 196].compactMap { x in content.latest.flatMap { PixelProbe.color(in: $0, x: x * 3, y: 150)?.red } }
        }
        #expect(edges() == [0, 0])
        content.buttons.point(at: [0.1, 0.5])
        #expect(await waitUntil { edges()[0] > 40 && edges()[1] == 0 })
        content.buttons.point(at: [0.9, 0.5])
        #expect(await waitUntil { edges()[0] == 0 && edges()[1] > 40 })
        content.buttons.point(at: [0.5, 0.5])
        #expect(await waitUntil { edges() == [0, 0] })
        content.buttons.point(at: [0.1, 0.5])
        #expect(await waitUntil { edges()[0] > 40 })
        // 同じボタンを指し続けている間は、描き直しません。
        try await Task.sleep(for: .milliseconds(100))
        let picture = try #require(content.latest)
        for x in [0.12, 0.2, 0.3] as [Float] {
            content.buttons.point(at: [x, 0.5])
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(content.latest === picture)
        content.buttons.point(at: nil)
        #expect(await waitUntil { edges() == [0, 0] })
        #expect(log.names.isEmpty)
    }

    @Test func 場所を伝える間にほかのスレッドから指しても壊れない() async {
        let (buttons, action) = (PanelButtons(), PanelButtons.Action())
        let spot = PanelButtons.Spot(action: action, frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        await repeatConcurrently(20_000) { index in
            buttons.resize(to: CGSize(width: 10, height: 10))
            buttons.place([PanelButtons.Spot](repeating: spot, count: index % 3))
            buttons.point(at: [0.5, 0.5])
        }
        buttons.place([spot])
        buttons.point(at: [0.5, 0.5])
        #expect(await waitUntil { buttons.pointed === action })
    }

    @Test func 指している板の見た目だけを変え外れると戻す() async throws {
        let log = PressLog()
        let panels = try [-0.3, 0.3].map { x in
            try GlassesPanel(position: [x, 0, -1], width: 0.2) { Self.button("", log).padding(30) }
        }
        let direction = LockedBox<SIMD3<Float>?>(nil)
        let bench = try SpaceBench(
            width: 480, height: 270, displayMode: .mono, panels: panels, pointer: GlassesPointer { _ in direction.value })
        /// 画面を更新しながら、明るい背景が、左右の決めた方だけに出るのを待ちます。
        func waitForLight(left: Bool, right: Bool) async -> Bool {
            for _ in 0..<500 {
                await bench.refresh()
                let light = PixelColor(red: 77, green: 77, blue: 77)
                let columns = Set(bench.screen.colors.enumerated().lazy.filter { $1.isClose(to: light, tolerance: 8) }.map { $0.offset % 480 })
                if columns.contains(where: { $0 < 240 }) == left, columns.contains(where: { $0 >= 240 }) == right { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        for (x, isPointed) in [(-0.3, true), (0.3, true), (0, false), (-0.3, true), (nil, false)] as [(Float?, Bool)] {
            direction.mutate { $0 = x.map { [$0, 0, -1] } }
            #expect(await waitForLight(left: isPointed && x == -0.3, right: isPointed && x == 0.3), "\(String(describing: x))")
        }
    }

    @Test func 指した板のボタンを押す() async throws {
        let log = PressLog()
        let panels = try ["左", "右"].enumerated().map { index, name in
            try GlassesPanel(position: [Float(index) * 0.4 - 0.2, 0, -1], width: 0.1) { Self.button(name, log) }
        }
        let direction = LockedBox<SIMD3<Float>?>([-0.2, 0, -1])
        let pointer = GlassesPointer { _ in direction.value }
        #expect(!pointer.press())
        let bench = try SpaceBench(width: 64, height: 36, displayMode: .mono, panels: panels, pointer: pointer)
        await bench.refresh()
        #expect(pointer.press())
        direction.mutate { $0 = [0.2, 0, -1] }
        // 画面に出ているものを押します。次の更新までは、前に指していたものです。
        #expect(pointer.press())
        await bench.refresh()
        #expect(pointer.press())
        direction.mutate { $0 = [0, 0, -1] }
        await bench.refresh()
        #expect(!pointer.press())
        #expect(log.names == ["左", "左", "右"])
    }
}

/// 押したボタンの名前です。
@MainActor
private final class PressLog {
    var names: [String] = []
}

private final class Model: ObservableObject {
    @Published var isEnabled = false
    @Published var isShown = true
    @Published var count = 0
}

/// 使えるかどうかと、押したときの動きが、モデルの値で変わる表示です。
private struct SwitchView: View {
    @ObservedObject var model: Model
    let log: PressLog

    var body: some View {
        let count = model.count
        ZStack {
            Color.clear.frame(height: 100)
            if model.isShown {
                Button { log.names.append("押す\(count)") } label: { Color.blue.frame(width: 100, height: 40) }
                    .disabled(!model.isEnabled)
            }
        }
    }
}

/// 自分の `@State` を変える表示です。
private struct CounterView: View {
    let log: PressLog
    @State private var count = 0

    var body: some View {
        Button {
            log.names.append("\(count)")
            count += 1
        } label: { Text("\(count)").frame(width: 100, height: 40) }
    }
}
