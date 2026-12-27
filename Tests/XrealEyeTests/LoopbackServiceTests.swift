import Dispatch
import Foundation
import Network
import Testing
@testable import XrealEye

/// 模擬のメガネの1つのポートが、つながる相手を正しく扱うことを確かめます。
struct LoopbackServiceTests {
    private let queue = DispatchQueue(label: "test.loopback-service")

    @Test func 閉じた相手を残さない() async throws {
        let service = LoopbackService(queue: queue)
        let viewer = try await connect(to: service)
        viewer.close()
        #expect(await waitUntil { queue.sync { service.connections.isEmpty } })
    }

    @Test func 長すぎる要求を送った相手は切る() async throws {
        let received = LockedBox<[EyeMessage]>([])
        let service = LoopbackService(queue: queue, onMessage: { message, _ in received.mutate { $0.append(message) } })
        let viewer = try await connect(to: service)
        let longest = EyeMessage(kind: 0x2781, payload: Data(count: 1024))
        viewer.send(longest)
        #expect(await waitUntil { received.value == [longest] })
        #expect(!viewer.hasEnded.value)
        viewer.send(EyeMessage(kind: 0x2781, payload: Data(count: 1025)))
        #expect(await waitUntil { viewer.hasEnded.value })
        #expect(received.value == [longest])
    }

    @Test func 待ち受けが整う前に閉じるとそのことを一度だけ知らせ待ち受けない() async throws {
        let service = LoopbackService(queue: queue)
        let answers = LockedBox<[NWError?]>([])
        queue.sync {
            service.open { error in answers.mutate { $0.append(error as? NWError) } }
            service.close()
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(answers.value == [.posix(.ECANCELED)])
        #expect(queue.sync { service.port } == nil)
    }

    @Test(arguments: [nil, .portInUse] as [NWError?])
    func 待ち受けが整う前にもう一度始めると先の分にも新しい待ち受けの結果を一度だけ知らせる(result: NWError?) {
        let openings = LockedBox<[(listener: LoopbackListener, completion: @Sendable ((any Error)?) -> Void)]>([])
        let service = LoopbackService(queue: queue, listen: { listener, completion in
            openings.mutate { $0.append((listener, completion)) }
        })
        let answers = LockedBox<[NWError?]>([])
        queue.sync {
            for _ in 0..<2 { service.open { error in answers.mutate { $0.append(error as? NWError) } } }
            // 入れ替えられた待ち受けの結果は、使いません。
            openings.value[0].completion(NWError.posix(.ETIMEDOUT))
            #expect(answers.value.isEmpty)
            openings.value[1].completion(result)
        }
        #expect(answers.value == [result, result])
    }

    @Test func 待ち受け直せなければ前の待ち受けを続ける() async throws {
        let isBroken = LockedBox(false)
        let service = LoopbackService(queue: queue, listen: LoopbackService.listen(failingWhile: isBroken))
        let viewer = try await connect(to: service)
        let port = try #require(queue.sync { service.port })
        isBroken.mutate { $0 = true }
        #expect(await open(service) as? NWError == .portInUse)
        #expect(queue.sync { service.port } == port)
        let next = try RawConnection(port: port)
        #expect(await waitUntil { queue.sync { service.connections.count == 2 } })
        #expect(!viewer.hasEnded.value && !next.hasEnded.value)
    }

    /// 待ち受けを始め、つながった相手を1つ返します。
    private func connect(to service: LoopbackService) async throws -> RawConnection {
        #expect(await open(service) == nil)
        let viewer = try RawConnection(port: try #require(queue.sync { service.port }))
        try #require(await waitUntil { queue.sync { service.connections.count == 1 } })
        return viewer
    }

    /// 待ち受けを始め、始められなければ理由を返します。
    private func open(_ service: LoopbackService) async -> (any Error)? {
        await withCheckedContinuation { continuation in
            queue.async { service.open { continuation.resume(returning: $0) } }
        }
    }
}
