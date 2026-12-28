import CoreServices
import Foundation

enum AppChanges: Equatable, Sendable {
    case paths(Set<URL>)
    case full

    mutating func record(_ path: String, flags: FSEventStreamEventFlags, roots: [URL]) {
        guard case .paths(var paths) = self else { return }
        if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged) != 0 {
            self = .full
            return
        }
        guard flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0,
              !path.contains(".app/") else { return }
        let url = URL(filePath: path, directoryHint: .isDirectory)
        let parent = url.deletingLastPathComponent().path
        // A moved folder can add or remove an entire tree of applications.
        guard url.pathExtension == "app", roots.contains(where: { $0.path == parent }) else {
            self = .full
            return
        }
        paths.insert(url)
        self = .paths(paths)
    }
}

@MainActor
final class ApplicationMonitor {
    private var stream: FSEventStreamRef?
    private var pending: Task<Void, Never>?
    private var changes = AppChanges.paths([])
    private let roots: [URL]
    private let changed: @MainActor (AppChanges) -> Void

    private var accessed: [URL] = []

    init?(roots: [URL], scoped: Bool = false, changed: @escaping @MainActor (AppChanges) -> Void) {
        self.roots = roots
        self.changed = changed
        if scoped {
            accessed = roots.filter { $0.startAccessingSecurityScopedResource() }
            guard accessed.count == roots.count else { return nil }
        }
        // The stream and its unretained callback context are confined to the main queue.
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                          retain: nil, release: nil, copyDescription: nil)
        let paths = roots.map(\.path) as CFArray
        let options = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            guard let info else { return }
            let monitor = Unmanaged<ApplicationMonitor>.fromOpaque(info).takeUnretainedValue()
            let names = Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue() as! [String]
            let events = Array(UnsafeBufferPointer(start: flags, count: count))
            MainActor.assumeIsolated { monitor.receive(names, events) }
        }, &context, paths, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, options) else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    private func receive(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        for (path, flags) in zip(paths, flags) {
            changes.record(path, flags: flags, roots: roots)
            if case .full = changes { break }
        }
        guard changes != .paths([]), pending == nil else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self else { return }
            pending = nil
            let batch = changes
            changes = .paths([])
            changed(batch)
        }
    }

    func stop() {
        pending?.cancel()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        for root in accessed { root.stopAccessingSecurityScopedResource() }
        accessed = []
    }

    isolated deinit { stop() }
}
