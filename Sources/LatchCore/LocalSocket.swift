import Foundation
import Darwin

public enum LatchPaths {
    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/LatchAgents", isDirectory: true)
    }
    public static var socket: String { directory.appendingPathComponent("control.sock").path }
    public static func prepare(directory: URL = LatchPaths.directory) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), chmod(directory.path, 0o700) == 0 else {
            throw LatchError.message("Cannot secure Latch for Agents's local directory.")
        }
    }
}

private func socketAddress(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw LatchError.message("Local socket path is too long.") }
    withUnsafeMutableBytes(of: &address.sun_path) { target in target.copyBytes(from: bytes) }
    return address
}

private func withAddress<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &address) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

private func configure(_ fd: Int32) {
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
}

private func receive(_ fd: Int32) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    while result.count < 16384 {
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { throw LatchError.message("The local connection timed out.") }
        var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&event, 1, Int32((remaining * 1000).rounded(.up)))
        if ready < 0 && errno == EINTR { continue }
        guard ready > 0 else { throw LatchError.message("The local connection closed or timed out.") }
        let count = recv(fd, &buffer, buffer.count, 0)
        guard count > 0 else { throw LatchError.message("The local connection closed or timed out.") }
        if let newline = buffer.prefix(count).firstIndex(of: 10) {
            result.append(contentsOf: buffer.prefix(newline))
            guard result.count < 16384 else { throw LatchError.message("Request is too large.") }
            return result
        }
        result.append(contentsOf: buffer.prefix(count))
    }
    throw LatchError.message("Request is too large.")
}

private func sendData(_ data: Data, to fd: Int32) throws {
    var framed = data
    framed.append(10)
    try framed.withUnsafeBytes { bytes in
        var offset = 0
        while offset < bytes.count {
            let count = send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            guard count > 0 else { throw LatchError.message("Could not send the local request.") }
            offset += count
        }
    }
}

public final class LocalServer {
    private var descriptor: Int32 = -1
    private var lockDescriptor: Int32 = -1
    private let capacity = DispatchSemaphore(value: 8)
    private let directory: URL
    private var socketPath: String { directory.appendingPathComponent("control.sock").path }
    public init(directory: URL = LatchPaths.directory) { self.directory = directory }

    public func start(handler: @escaping (IPCRequest, @escaping (IPCResponse) -> Void) -> Void) throws {
        try LatchPaths.prepare(directory: directory)
        let lockPath = directory.appendingPathComponent("instance.lock").path
        lockDescriptor = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard lockDescriptor >= 0, flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            throw LatchError.message("Another Latch for Agents instance is already running.")
        }
        _ = fcntl(lockDescriptor, F_SETFD, FD_CLOEXEC)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LatchError.message("Could not create the local socket.") }
        descriptor = fd
        configure(fd)
        unlink(socketPath)
        var address = try socketAddress(socketPath)
        guard withAddress(&address, { Darwin.bind(fd, $0, $1) }) == 0,
              chmod(socketPath, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd); descriptor = -1
            throw LatchError.message("Could not start the local control socket.")
        }
        DispatchQueue.global(qos: .utility).async { [self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { if errno == EINTR { continue }; break }
                var user: uid_t = 0
                var group: gid_t = 0
                guard getpeereid(client, &user, &group) == 0, user == getuid(), capacity.wait(timeout: .now()) == .success else {
                    close(client); continue
                }
                configure(client)
                DispatchQueue.global(qos: .utility).async { [self] in
                    defer { close(client); capacity.signal() }
                    do {
                        let request = try JSONDecoder().decode(IPCRequest.self, from: receive(client))
                        let completed = DispatchSemaphore(value: 0)
                        handler(request) { response in
                            if let data = try? JSONEncoder().encode(response) { try? sendData(data, to: client) }
                            completed.signal()
                        }
                        // Handler always completes on the main actor; never close/reuse its fd early.
                        completed.wait()
                    } catch {
                        if let data = try? JSONEncoder().encode(IPCResponse(ok: false, message: "Invalid or incomplete local request.")) { try? sendData(data, to: client) }
                    }
                }
            }
        }
    }
}

public enum LocalClient {
    public static func send(_ request: IPCRequest, socketPath: String = LatchPaths.socket) throws -> IPCResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LatchError.message("Cannot open a local socket.") }
        defer { close(fd) }
        configure(fd)
        var address = try socketAddress(socketPath)
        guard withAddress(&address, { Darwin.connect(fd, $0, $1) }) == 0 else {
            if errno == ENOENT || errno == ECONNREFUSED {
                throw LatchError.message("Latch for Agents is not running. Open Latch for Agents.app on this Mac first.")
            }
            throw LatchError.message("Cannot connect to Latch for Agents's local socket: \(String(cString: strerror(errno))).")
        }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw LatchError.message("Unexpected socket owner.") }
        try sendData(JSONEncoder().encode(request), to: fd)
        return try JSONDecoder().decode(IPCResponse.self, from: receive(fd))
    }
}
