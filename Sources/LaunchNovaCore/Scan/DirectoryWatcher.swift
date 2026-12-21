import Foundation
import CoreServices

/// 基于 FSEvents 的应用目录监听器（延迟 1 秒聚合事件，实时感知新安装与删除的应用）
public final class DirectoryWatcher: @unchecked Sendable {
    private var streamRef: FSEventStreamRef?
    private let queue = DispatchQueue(label: "com.llw.LaunchNova.DirectoryWatcher", qos: .utility)
    private var onChange: (@Sendable () -> Void)?

    public init() {}

    deinit {
        stop()
    }

    /// 开始监听一组目录
    public func start(directories: [String], latency: CFTimeInterval = 1.0, onChange: @escaping @Sendable () -> Void) {
        stop()
        let fm = FileManager.default
        let validPaths = directories
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { fm.fileExists(atPath: $0) }

        guard !validPaths.isEmpty else { return }
        self.onChange = onChange

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let info = clientCallBackInfo else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            watcher.handleEvent()
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            validPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.streamRef = stream
    }

    /// 停止监听
    public func stop() {
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
        onChange = nil
    }

    private func handleEvent() {
        onChange?()
    }
}
