import SwiftUI

/// 利用者に知らせることを表示するSwiftUIの部品です。
///
/// 途切れた接続と、iPhoneの電池と温度の問題のうち、いま起きているものを縦に並べます。何もなければ、何も表示しません。文言と見た目は、利用側で決めます。
///
/// 状態が変わってから、1秒待って表示を変えます。短い途切れで表示が点滅しないようにするためです。
public struct GlassesNoticeList<Content: View>: View {
    private let interruptions: [GlassesNotice]
    private let kinds: Set<GlassesNotice>
    private let settleTime: Duration
    private let readPhone: @MainActor (_ watchesBattery: Bool) -> PhoneCondition
    private let content: (GlassesNotice) -> Content
    @State private var phoneNotices: [GlassesNotice] = []
    @State private var shown: [GlassesNotice] = []

    /// - Parameters:
    ///   - video: 映像の受信の状態です。使わないときは省きます。
    ///   - headTracking: 頭の向きの追跡の状態です。使わないときは省きます。
    ///   - control: メガネの操作の状態です。使わないときは省きます。
    ///   - kinds: 表示する種類です。``GlassesNotice/lowBattery`` を含めると、アプリの電池の監視（`UIDevice.isBatteryMonitoringEnabled`）を有効にします。
    ///   - content: 知らせ1つ分の表示です。
    public init(
        video: EyeStreamPhase = .stopped,
        headTracking: HeadTrackingPhase = .stopped,
        control: GlassesControlPhase = .stopped,
        showing kinds: Set<GlassesNotice> = Set(GlassesNotice.allCases),
        @ViewBuilder content: @escaping (GlassesNotice) -> Content
    ) {
        self.init(
            video: video, headTracking: headTracking, control: control, showing: kinds,
            settleTime: .seconds(1), readPhone: PhoneCondition.current, content: content
        )
    }

    init(
        video: EyeStreamPhase = .stopped,
        headTracking: HeadTrackingPhase = .stopped,
        control: GlassesControlPhase = .stopped,
        showing kinds: Set<GlassesNotice> = Set(GlassesNotice.allCases),
        settleTime: Duration,
        readPhone: @escaping @MainActor (_ watchesBattery: Bool) -> PhoneCondition,
        @ViewBuilder content: @escaping (GlassesNotice) -> Content
    ) {
        interruptions = GlassesNotice.interruptions(
            video: video, headTracking: headTracking, control: control, showing: kinds
        )
        self.kinds = kinds
        self.settleTime = settleTime
        self.readPhone = readPhone
        self.content = content
    }

    public var body: some View {
        let notices = interruptions + phoneNotices.filter(kinds.contains)
        VStack(alignment: .leading) {
            ForEach(shown, id: \.self, content: content)
        }
        .onChange(of: kinds, initial: true, checkPhone)
        .onReceive(PhoneCondition.changes, perform: checkPhone)
        .task(id: notices) {
            do { try await Task.sleep(for: settleTime) } catch { return }
            shown = notices
        }
    }

    private func checkPhone() {
        phoneNotices = readPhone(kinds.contains(.lowBattery)).notices
    }
}
