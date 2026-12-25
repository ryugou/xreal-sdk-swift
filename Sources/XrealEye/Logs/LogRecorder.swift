import Foundation
#if os(iOS)
import UIKit
#endif

/// ログを残せない理由です。
public enum LogRecorderError: Error, Equatable, Sendable {
    /// この機器の中のフォルダを表すURL（`file:`）ではありません。
    case invalidFolder(URL)
    /// 残すファイルの数が、1以上ではありません。
    case invalidFileLimit(Int)
    /// 新しいファイルを作れないか、古いファイルを消せませんでした。
    case cannotStart(CocoaError)
}

/// アプリのログを、起動するたびに新しいファイルに残します。
///
/// `Logger` と `NSLog` で出したもの、このパッケージの出来事、OSの仕組みが出したものを、時刻の順に書きます。`print` の出力と、`debug` の段階のログは入りません。`info` の段階のログは、OSがすぐに忘れるため、抜けることがあります。
///
/// 始めた後は、手放しても、止めるまで書き続けます。どのスレッドからでも使えます。
public final class LogRecorder: @unchecked Sendable {
    typealias MakeFile = @Sendable (_ folder: URL) throws(CocoaError) -> LogFile

    private static let log = EventLog("LogRecorder")

    let folder: URL
    private let makeFile: MakeFile
    private let notifications: NotificationCenter
    private let queue: DispatchQueue
    /// `queue` の中だけで使います。
    private let ticker: EyeTicker
    private let lock = NSLock()
    // 以下は `lock` で守ります。
    private(set) var file: LogFile?
    private var observers: [any NSObjectProtocol] = []

    /// ログを、アプリの「Library/Caches/XrealEyeLogs」に残します。``start(fileLimit:)`` を呼ぶまで、ファイルは作りません。
    public convenience init() {
        self.init(
            folder: .cachesDirectory.appending(path: "XrealEyeLogs", directoryHint: .isDirectory), interval: 10,
            notifications: .default, qos: .utility)
    }

    /// ログを残す場所を決めます。``start(fileLimit:)`` を呼ぶまで、ファイルは作りません。
    ///
    /// - Parameter folder: ファイルを置くフォルダです。なければ作ります。
    public convenience init(folder: URL) throws(LogRecorderError) {
        guard folder.isFileURL else { throw .invalidFolder(folder) }
        self.init(folder: folder, interval: 10, notifications: .default, qos: .utility)
    }

    /// - Parameters:
    ///   - folder: ファイルを置く、この機器の中のフォルダです。
    ///   - interval: 書き足す間隔（秒）です。1回ごとに、システムがログを読むために、CPUを約0.5秒使います。長くすると、`info` の段階のログを読む前に、システムが忘れます。測ると、iOS 27.3のシミュレータでは約13秒、macOS 27では約34秒で消え始めました。
    ///   - qos: 定期の書き足しの優先度です。
    ///   - makeFile: 新しいファイルを作ります。
    init(
        folder: URL, interval: TimeInterval, notifications: NotificationCenter, qos: DispatchQoS,
        makeFile: @escaping MakeFile = { (folder) throws(CocoaError) in try LogFile(in: folder) }
    ) {
        self.folder = folder
        self.makeFile = makeFile
        self.notifications = notifications
        queue = DispatchQueue(label: "glasses.log", qos: qos)
        ticker = EyeTicker(queue: queue, interval: interval)
    }

    /// 新しいファイルを作り、ログを書き始めます。すでに始めているときは何もしません。
    ///
    /// 始める前に出ていたログも、アプリの起動までさかのぼって書きます。その後は、10秒ごとと、アプリが背面に移るとき、終わるときに書き足します。書けなかったときは、次のときに、同じところから書きます。
    ///
    /// - Parameter fileLimit: 残すファイルの数です。新しいファイルを作った後で、古いものから消し、この数にします。同じフォルダにある、ほかのファイルは消しません。
    public func start(fileLimit: Int = 10) throws(LogRecorderError) {
        guard fileLimit > 0 else { throw .invalidFileLimit(fileLimit) }
        lock.lock()
        defer { lock.unlock() }
        guard file == nil else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let old = try files.dropFirst(fileLimit - 1)
            let new = try makeFile(folder)
            try CocoaError.perform {
                for url in old.reversed() { try FileManager.default.removeFileIfPresent(at: url) }
            } undo: {
                try FileManager.default.removeFileIfPresent(at: new.url)
            }
            file = new
        } catch {
            throw .cannotStart(CocoaError(wrapping: error))
        }
        queue.async { [self] in ticker.run(true) { [self] in writeInBackground() } }
        #if os(iOS)
        observe(UIApplication.didEnterBackgroundNotification) { [self] in
            // 書き終えるまで、アプリを止めないように求めます。
            ProcessInfo.processInfo.performExpiringActivity(withReason: "ログの保存") { [self] isExpired in
                if !isExpired { queue.sync { writeInBackground() } }
            }
        }
        observe(UIApplication.willTerminateNotification) { [self] in queue.sync { writeInBackground() } }
        #endif
    }

    /// 残りのログを書いて終えます。次に始めると、新しいファイルに、アプリの起動からのログを書きます。
    ///
    /// 1秒ほどかかります。始めていないときは何もしません。残りを書けなければ、理由を投げます。そのときも、終わっています。ファイルには、前に書き足したときまでのログが残ります。
    public func stop() async throws(CocoaError) {
        let result = await withCheckedContinuation { continuation in
            lock.withLock {
                let last = file
                observers.forEach(notifications.removeObserver)
                (file, observers) = (nil, [])
                // `lock` を持っている間に加え、次に始めたときの処理より先に行います。
                enqueue(continuation) { [self] () throws(CocoaError) in
                    guard let last else { return }
                    ticker.run(false) {}
                    try last.append()
                }
            }
        }
        try result.get()
    }

    /// いままでに出たログを、すぐに書き足します。ファイルを利用者に渡す前などに呼びます。
    ///
    /// 1秒ほどかかります。始めていないときは何もしません。
    public func save() async throws(CocoaError) {
        let result = await withCheckedContinuation { continuation in
            enqueue(continuation) { [self] () throws(CocoaError) in try write() }
        }
        try result.get()
    }

    /// 残っているファイルです。新しい順に並びます。始めていなくても読めます。書いている途中のファイルも含みます。
    public var files: [URL] {
        get throws(CocoaError) {
            do {
                return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .compactMap { url in LogFile.startDate(of: url).map { (url, $0) } }.sorted { $0.1 > $1.1 }.map(\.0)
            } catch CocoaError.fileReadNoSuchFile {
                return [] // まだ一度も始めていません。
            } catch {
                throw CocoaError(wrapping: error)
            }
        }
    }

    /// 待っている呼び出し元のために、`work` を `queue` で行い、結果を渡します。
    private func enqueue(
        _ caller: CheckedContinuation<Result<Void, CocoaError>, Never>, _ work: @escaping @Sendable () throws(CocoaError) -> Void
    ) {
        // 定期の書き足しと同じ優先度では、描画などの負荷が高いときに、何十秒も待つことがあります。
        queue.async(qos: .userInitiated, flags: .enforceQoS) { caller.resume(returning: Result(catching: work)) }
    }

    /// `queue` の中で呼びます。
    private func write() throws(CocoaError) {
        try lock.withLock { file }?.append()
    }

    /// 呼び出し元のない書き足しです。できなければログに出し、次のときに同じところから書きます。
    private func writeInBackground() {
        do { try write() } catch { Self.log.failed(to: "write log", error) }
    }

    /// `lock` を持っている間に呼びます。
    private func observe(_ name: Notification.Name, _ action: @escaping @Sendable () -> Void) {
        observers.append(notifications.addObserver(forName: name, object: nil, queue: nil) { _ in action() })
    }
}
