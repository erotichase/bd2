import CArchive
import Darwin
import Foundation

public enum PackageInstaller {
    public enum Progress: Sendable {
        case downloading(received: Int64, total: Int64?)
        case extracting(processed: Int64, total: Int64)
    }

    public static func install(
        from source: URL, version: String, tiedSize: Int64, tiedCRC32: UInt32,
        executable: String, into destination: URL,
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws {
        try Task.checkCancellation()
        guard destination.isFileURL, tiedSize > 0, !version.isEmpty else {
            throw PackageError("安装参数无效。")
        }
        let executablePath = try safePath(executable)
        let files = FileManager.default
        guard !files.fileExists(atPath: destination.path) else {
            throw PackageError("目标目录已存在，请选择新的安装目录。")
        }

        let parent = destination.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let workspace = parent.appendingPathComponent(".bd2-install-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: workspace, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: workspace) }
        let staging = workspace.appendingPathComponent("Game", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)

        var package = source
        if !source.isFileURL {
            guard source.scheme == "https" else { throw PackageError("下载地址必须使用 HTTPS。") }
            progress(.downloading(received: 0, total: nil))
            package = workspace.appendingPathComponent("download.dat")
            try await PackageDownload(destination: package, progress: progress).run(source)
        }
        try Task.checkCancellation()

        let outer = try ZIPReader()
        try outer.check(archive_read_support_format_zip_seekable(outer.handle))
        try outer.check(archive_read_open_filename(outer.handle, package.path, 256 * 1024))
        guard let entry = try outer.next(), let name = archive_entry_pathname_utf8(entry),
              String(cString: name) == "\(version).tied",
              archive_entry_filetype(entry) == S_IFREG, archive_entry_hardlink(entry) == nil,
              archive_entry_size(entry) == tiedSize else {
            throw PackageError("安装包中的 .tied 文件与版本或大小不符。")
        }

        progress(.extracting(processed: 0, total: tiedSize))
        let stream = TiedStream(outer: outer, size: tiedSize, progress: progress)
        try unpack(stream: stream, into: staging)
        // 内层 ZIP 读到中央目录即告结束，剩余的中央目录和结束记录也属于清单 CRC。
        while try stream.read() > 0 {}
        guard stream.processed == tiedSize, stream.checksum == tiedCRC32 else {
            throw PackageError("安装包大小或 CRC32 校验失败。")
        }
        guard try outer.next() == nil else { throw PackageError("安装包包含意外的外层文件。") }
        let game = staging.appendingPathComponent(executablePath)
        guard (try? game.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw PackageError("安装包缺少游戏程序 \(executable)。")
        }
        let gameFile = try FileHandle(forReadingFrom: game)
        defer { try? gameFile.close() }
        guard try gameFile.read(upToCount: 2) == Data([0x4d, 0x5a]) else {
            throw PackageError("游戏程序格式无效。")
        }

        try Task.checkCancellation()
        // 同卷原子发布；并发安装不能覆盖率先完成的一方。
        guard renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        progress(.extracting(processed: tiedSize, total: tiedSize))
    }

    private static func safePath(_ name: String) throws -> String {
        let path = name.hasSuffix("/") ? String(name.dropLast()) : name
        guard !path.isEmpty, !path.contains("\\"), !path.contains(":"),
              !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PackageError("压缩包中含有无效的文件路径。")
        }
        return path
    }

    private static func unpack(stream: TiedStream, into staging: URL) throws {
        let inner = try ZIPReader()
        try inner.check(archive_read_support_format_zip_streamable(inner.handle))
        let context = Unmanaged.passUnretained(stream).toOpaque()
        let result = archive_read_open(inner.handle, context, nil, { _, context, output in
            guard let context, let output else { return -1 }
            let stream = Unmanaged<TiedStream>.fromOpaque(context).takeUnretainedValue()
            do {
                let count = try stream.read()
                output.pointee = UnsafeRawPointer(stream.buffer)
                return count
            } catch {
                stream.error = error
                return -1
            }
        }, nil)
        do {
            try inner.check(result)
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: TiedStream.block, alignment: 16)
            defer { buffer.deallocate() }
            var remaining = stream.size
            while let entry = try inner.next() {
                try Task.checkCancellation()
                guard let name = archive_entry_pathname_utf8(entry), archive_entry_hardlink(entry) == nil else {
                    throw PackageError("压缩包中含有不支持的文件类型。")
                }
                let path = try safePath(String(cString: name))
                let url = staging.appendingPathComponent(path)
                let type = archive_entry_filetype(entry)
                if type == S_IFDIR {
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    continue
                }
                guard type == S_IFREG else { throw PackageError("压缩包中含有不支持的文件类型。") }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                // 只创建普通文件。即使 ZIP 的流式头遗漏 Unix 类型，也不会恢复链接或权限。
                let fd = Darwin.open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                var count = try inner.read(into: buffer)
                while count > 0 {
                    try Task.checkCancellation()
                    remaining -= Int64(count)
                    guard remaining >= 0 else { throw PackageError("游戏文件总大小高于清单上限。") }
                    try file.write(contentsOf: Data(bytesNoCopy: buffer, count: count, deallocator: .none))
                    count = try inner.read(into: buffer)
                }
                try file.close()
            }
        } catch {
            throw stream.error ?? error
        }
    }
}

private struct PackageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private final class ZIPReader {
    let handle: OpaquePointer

    init() throws {
        guard let handle = archive_read_new() else { throw PackageError("无法创建 ZIP 读取器。") }
        self.handle = handle
    }

    deinit { archive_read_free(handle) }

    func check(_ status: Int32) throws {
        guard status == 0 else {
            let detail = archive_error_string(handle).map(String.init(cString:)) ?? "数据损坏"
            throw PackageError("无法读取 ZIP：\(detail)")
        }
    }

    func next() throws -> OpaquePointer? {
        var entry: OpaquePointer?
        let status = archive_read_next_header(handle, &entry)
        if status == 1 { return nil } // ARCHIVE_EOF
        try check(status)
        return entry
    }

    func read(into buffer: UnsafeMutableRawPointer) throws -> Int {
        let count = archive_read_data(handle, buffer, TiedStream.block)
        if count < 0 { try check(Int32(count)) }
        return count
    }
}

private final class TiedStream {
    static let block = 256 * 1024
    let buffer = UnsafeMutableRawPointer.allocate(byteCount: block, alignment: 16)
    let outer: ZIPReader
    let size: Int64
    let progress: @Sendable (PackageInstaller.Progress) -> Void
    var processed: Int64 = 0
    var checksum: UInt32 = 0
    var error: Error?

    init(outer: ZIPReader, size: Int64, progress: @escaping @Sendable (PackageInstaller.Progress) -> Void) {
        self.outer = outer
        self.size = size
        self.progress = progress
    }

    deinit { buffer.deallocate() }

    func read() throws -> Int {
        try Task.checkCancellation()
        let count = try outer.read(into: buffer)
        let previous = processed
        processed += Int64(count)
        guard processed <= size else { throw PackageError("解压大小超出清单上限。") }
        checksum = UInt32(crc32(uLong(checksum), buffer.assumingMemoryBound(to: UInt8.self), uInt(count)))
        if processed / 1_048_576 != previous / 1_048_576 {
            progress(.extracting(processed: processed, total: size))
        }
        return count
    }
}

// URLSession 的 async download 方法不转发下载字节进度，使用串行下载委托。
private final class PackageDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let progress: @Sendable (PackageInstaller.Progress) -> Void
    let destination: URL
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<Void, Error>?
    private var cancelled = false
    private var resultError: Error?

    init(destination: URL, progress: @escaping @Sendable (PackageInstaller.Progress) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func run(_ source: URL) async throws {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let download = session.downloadTask(with: source)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { reply in
                lock.lock()
                continuation = reply
                task = download
                download.resume()
                if cancelled { download.cancel() }
                lock.unlock()
            }
        } onCancel: {
            self.lock.lock()
            self.cancelled = true
            self.task?.cancel()
            self.lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytes: Int64, totalBytesWritten total: Int64,
                    totalBytesExpectedToWrite expected: Int64) {
        if total == expected || total / 1_048_576 != (total - bytes) / 1_048_576 {
            progress(.downloading(received: total, total: expected > 0 ? expected : nil))
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200 else {
                let code = (downloadTask.response as? HTTPURLResponse)?.statusCode
                throw PackageError("下载失败，服务器返回 \(code.map(String.init) ?? "未知状态")。")
            }
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            resultError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let reply = continuation
        continuation = nil
        let cancelled = self.cancelled
        self.task = nil
        lock.unlock()
        if cancelled { reply?.resume(throwing: CancellationError()) }
        else if let failure = resultError ?? error { reply?.resume(throwing: failure) }
        else { reply?.resume() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let allowed = request.url?.scheme == "https" && request.url?.host == task.originalRequest?.url?.host
        completionHandler(allowed ? request : nil)
    }
}
