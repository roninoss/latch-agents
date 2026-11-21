import Foundation
import Darwin

/// Separate socket and process: never changes the running Latch for Agents installation.
public enum AccessSocket {
    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LatchAgentsAccess")
    }
    public static var path: String { directory.appendingPathComponent("access.sock").path }
    private static let responseLimit = 65536

    private static func address(_ path: String) throws -> sockaddr_un {
        var result = sockaddr_un()
        result.sun_family = sa_family_t(AF_UNIX)
        result.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: result.sun_path) else { throw AccessError.denied("Socket path too long.") }
        withUnsafeMutableBytes(of: &result.sun_path) { $0.copyBytes(from: bytes) }
        return result
    }

    private static func withAddress<T>(_ value: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func configure(_ fd: Int32) {
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    private static func checkPeer(_ fd: Int32) throws {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw AccessError.denied("Unexpected socket owner.") }
    }

    private static func receive(_ fd: Int32, limit: Int) throws -> Data {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        while result.count < limit, ProcessInfo.processInfo.systemUptime < deadline {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { throw AccessError.denied("Connection closed or timed out.") }
            if let end = buffer.prefix(count).firstIndex(of: 10) {
                guard result.count + end < limit else { throw AccessError.denied("Frame too large.") }
                result.append(contentsOf: buffer.prefix(end))
                return result
            }
            result.append(contentsOf: buffer.prefix(count))
        }
        throw AccessError.denied("Frame too large or timed out.")
    }

    private static func send(_ data: Data, to fd: Int32) throws {
        guard data.count < responseLimit else { throw AccessError.denied("Response too large. Inspect a smaller subtree.") }
        var framed = data
        framed.append(10)
        try framed.withUnsafeBytes { bytes in
            var offset = 0
            let deadline = ProcessInfo.processInfo.systemUptime + 6
            while offset < bytes.count, ProcessInfo.processInfo.systemUptime < deadline {
                let count = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                guard count > 0 else { throw AccessError.denied("Could not send response.") }
                offset += count
            }
            guard offset == bytes.count else { throw AccessError.denied("Sending timed out.") }
        }
    }

    public static func call(_ request: AccessRequest, socketPath: String = AccessSocket.path) throws -> AccessResponse {
        try request.validate()
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AccessError.denied("Cannot open socket.") }
        defer { close(fd) }
        configure(fd)
        var addr = try address(socketPath)
        guard withAddress(&addr, { connect(fd, $0, $1) }) == 0 else { throw AccessError.denied("Open Latch for Agents Access.app on this Mac first.") }
        try checkPeer(fd)
        let encoded = try JSONEncoder().encode(request)
        guard encoded.count < 4096 else { throw AccessError.denied("Request too large.") }
        try send(encoded, to: fd)
        return try JSONDecoder().decode(AccessResponse.self, from: receive(fd, limit: responseLimit))
    }

    /// The server is deliberately serial and rejects excess callers rather than queuing actions.
    /// This process lives for the logged-in session; no helper auto-unlock or auto-renew loop exists.
    public final class Server {
        private var descriptor: Int32 = -1
        private var lockDescriptor: Int32 = -1
        private let busy = DispatchSemaphore(value: 1)
        private let directory: URL
        public init(directory: URL = AccessSocket.directory) { self.directory = directory }

        public func start(handler: @escaping (AccessRequest) -> AccessResponse) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var info = stat()
            guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
                  chmod(directory.path, 0o700) == 0 else { throw AccessError.denied("Unsafe helper directory.") }
            lockDescriptor = open(directory.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            guard lockDescriptor >= 0, flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0 else { throw AccessError.denied("Helper already running.") }
            _ = fcntl(lockDescriptor, F_SETFD, FD_CLOEXEC)
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw AccessError.denied("Cannot create socket.") }
            descriptor = fd
            configure(fd)
            let path = directory.appendingPathComponent("access.sock").path
            unlink(path)
            var addr = try address(path)
            guard withAddress(&addr, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 4) == 0 else {
                throw AccessError.denied("Cannot secure helper socket.")
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                // Lifetime accept loop; per-client input, concurrency, and work are bounded.
                while true {
                    let client = accept(fd, nil, nil)
                    if client < 0 { if errno == EINTR { continue }; break }
                    do { try checkPeer(client) } catch { close(client); continue }
                    guard busy.wait(timeout: .now()) == .success else { close(client); continue }
                    configure(client)
                    DispatchQueue.global(qos: .userInitiated).async { [self] in
                        defer { close(client); busy.signal() }
                        do {
                            let request = try JSONDecoder().decode(AccessRequest.self, from: receive(client, limit: 4096))
                            try request.validate()
                            let response = handler(request)
                            try send(JSONEncoder().encode(response), to: client)
                        } catch {
                            // Fixed response: malformed input and app data never enter logs/errors.
                            let failure = AccessResponse(ok: false, message: "Invalid request, unavailable connection, or response too large.")
                            if let data = try? JSONEncoder().encode(failure) { try? send(data, to: client) }
                        }
                    }
                }
            }
        }
    }
}
