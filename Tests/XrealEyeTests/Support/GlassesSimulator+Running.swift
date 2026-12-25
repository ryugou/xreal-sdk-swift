import Foundation
import Testing
@testable import XrealEye

extension GlassesSimulator {
    /// 動かしている間に `body` を行い、終えてからはじめの状態に戻します。
    func whileRunning(_ body: () async throws -> Void) async throws {
        try start()
        defer { reset() }
        try await body()
    }

    /// 動かして、3つの型がつながってから `body` を行い、終えてからはじめの状態に戻します。
    ///
    /// - Parameter app: つなぐ3つの型です。省くと、公開の作り方で作ります。
    func whileConnected(_ app: GlassesApp = GlassesApp(), _ body: (GlassesApp) async throws -> Void) async throws {
        try await whileRunning {
            app.start()
            defer { app.stop() }
            try #require(await waitUntil { app.isConnected })
            try await body(app)
        }
    }

    /// 映像の開始を求め、映像のポートにつなぎます。
    func watch() async throws -> RawConnection {
        let endpoint = try #require(try endpoint())
        let (viewer, control) = try (RawConnection(port: endpoint.videoPort), RawConnection(port: endpoint.controlPort))
        control.send(EyeMessage(kind: 0x2781, payload: Data([0, 0, 0, 1, 0x1A, 0])))
        #expect(await waitUntil { control.count.value == 1 })
        return viewer
    }

    /// 止めて、頭とまわりのものを、はじめの状態に戻します。
    func reset() {
        stop()
        turnHead(toward: HeadPose.front.orientation)
        pictures = []
        cameraImage = nil
        isPluggedIn = true
    }
}
