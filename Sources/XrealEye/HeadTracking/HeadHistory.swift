import simd

/// 直前の約2秒間の頭の向きです。映像は撮影から遅れて届くため、撮影した時刻の向きを後から求めるために残します。
struct HeadHistory {
    private struct Entry {
        let timestamp: UInt64
        let head: simd_quatd
        let follower: simd_quatd?
    }

    // 時間の単位は、メガネの時計と同じナノ秒です。
    private static let length: UInt64 = 2_000_000_000
    /// 残す値の間隔です。値は1 msごとに届きますが、これより短い間の動きは滑らかに補えます。
    private static let interval: UInt64 = 4_000_000
    /// 時刻がこれより大きく飛んだら、間の動きは分からないため、前の記録を捨てます。
    private static let longestGap: UInt64 = 100_000_000

    /// 時刻の順に並びます。最後は、いつも最新の値です。
    private var entries: [Entry] = []

    /// 最新の値の時刻です。
    var latest: UInt64? { entries.last?.timestamp }

    /// - Parameter follower: 揺れを抑えるときに、ゆっくり頭を追いかける向きです。
    mutating func record(head: simd_quatd, follower: simd_quatd?, at timestamp: UInt64) {
        if let latest {
            if max(timestamp, latest) - min(timestamp, latest) > Self.longestGap {
                entries = []
            } else if timestamp <= latest {
                return
            }
        }
        if entries.count >= 2, timestamp - entries[entries.count - 2].timestamp <= Self.interval { entries.removeLast() }
        entries.append(Entry(timestamp: timestamp, head: head, follower: follower))
        if timestamp - entries[0].timestamp > Self.length { entries.removeFirst() }
    }

    /// この時刻の向きです。記録の範囲の外なら `nil` を返します。
    func orientation(at timestamp: UInt64) -> (head: simd_quatd, follower: simd_quatd?)? {
        guard let index = entries.lastIndex(where: { $0.timestamp <= timestamp }) else { return nil }
        let before = entries[index]
        if before.timestamp == timestamp { return (before.head, before.follower) }
        guard index + 1 < entries.count else { return nil }
        let after = entries[index + 1]
        let ratio = Double(timestamp - before.timestamp) / Double(after.timestamp - before.timestamp)
        let head = simd_slerp(before.head, after.head, ratio)
        guard let from = before.follower, let to = after.follower else { return (head, after.follower) }
        return (head, simd_slerp(from, to, ratio))
    }
}
