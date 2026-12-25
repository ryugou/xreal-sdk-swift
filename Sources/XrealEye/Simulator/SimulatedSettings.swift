/// 模擬のメガネの情報と設定です。1Sで記録された形で、読み取りと変更に応えます。
struct SimulatedSettings: Sendable, Equatable {
    var softwareVersion = "0.0.0.simulator"
    var dspVersion = "0.0.0.simulator"
    /// 工場で測った値の記録（JSON）です。
    var calibration = Self.typicalRecord
    var brightness: UInt8 = 5
    var dimming = GlassesDimming.medium
    var displayMode = GlassesDisplayMode.mono
    /// 映像の開始を求められ、まだ停止を求められていなければ `true` です。
    var isStreaming = false

    /// ケーブルを抜いたときの状態にします。明るさなどは残り、映像は止まり、画面は2Dに戻ります。
    mutating func unplug() {
        isStreaming = false
        displayMode = .mono
    }

    /// メガネに送ってよい要求のすべてです。
    private static let commands: [EyeCommand] =
        [.startStream, .stopStream, .softwareVersion, .dspVersion, .displayMode, .calibration]
        + GlassesControl.brightnessLevels.map { .setBrightness(UInt8($0)) }
        + GlassesDimming.allCases.map { .setDimming($0) }
        + GlassesDisplayMode.allCases.map { .setDisplayMode($0) }

    /// 応答の本体です。1Sでの動作が記録されていない番号と形には `nil` を返します。
    mutating func answer(to request: SimulatedRequest) -> [UInt8]? {
        guard let command = Self.commands.first(where: { $0.kind == request.kind && $0.body == request.body }) else { return nil }
        switch command {
        case .startStream: isStreaming = true
        case .stopStream: isStreaming = false
        case .softwareVersion: return EyeControlReply.body(.bytes(Array(softwareVersion.utf8)))
        case .dspVersion: return EyeControlReply.body(.bytes(Array(dspVersion.utf8)))
        case .calibration: return EyeControlReply.body(.bytes(Array(calibration.utf8)))
        case .displayMode:
            // 1Sと同じく、値が0なら、値の欄を省きます。
            return displayMode == .mono ? EyeControlReply.body() : EyeControlReply.body(.number(UInt64(displayMode.value)))
        case .setBrightness(let level): brightness = level
        case .setDimming(let level): dimming = level
        case .setDisplayMode(let mode): displayMode = mode
        }
        return EyeControlReply.body()
    }

    /// ``GlassesCalibration/typical`` になる記録です。
    private static let typicalRecord = """
        {
          "display": {
            "target_type": "IMU", "resolution": [1920, 1080],
            "k_left_display": [2490.24, 0, 960, 0, 2465.64, 540, 0, 0, 1],
            "target_p_left_display": [-0.032, 0, 0], "target_q_left_display": [0, 0.00384999, 0, 0.99999259],
            "k_right_display": [2490.24, 0, 960, 0, 2465.64, 540, 0, 0, 1],
            "target_p_right_display": [0.032, 0, 0], "target_q_right_display": [0, -0.00384999, 0, 0.99999259]
          },
          "RGB_camera": {"device_1": {
            "camera_model": "radial", "resolution": [1280, 720], "fc": [608, 607.68], "cc": [640, 360],
            "kc": [-0.055, 0.07, 0, 0, -0.034]
          }},
          "SLAM_camera": {"device_1": {"imu_p_cam": [0, -0.0075, 0.03], "imu_q_cam": [0, 0, 0, 1]}}
        }
        """
}
