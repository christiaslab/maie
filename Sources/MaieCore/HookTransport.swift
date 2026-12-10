import CryptoKit
import Darwin
import Foundation

public struct HookEnvelope: Codable {
    public let id: UUID
    public let runID: UUID
    public let pid: Int32
    public let created: Date
    public let timeout: TimeInterval
    public let payload: Data

    public init(id: UUID, runID: UUID, pid: Int32, created: Date, timeout: TimeInterval, payload: Data) {
        self.id = id; self.runID = runID; self.pid = pid
        self.created = created; self.timeout = timeout; self.payload = payload
    }
}

public struct HookRequestPacket: Codable {
    public let id: UUID
    public let pid: Int32
    public let created: Date
    public let timeout: TimeInterval
    public let payload: Data

    public init(id: UUID, pid: Int32, created: Date, timeout: TimeInterval, payload: Data) {
        self.id = id; self.pid = pid; self.created = created; self.timeout = timeout; self.payload = payload
    }
}

public struct HookDecision: Codable {
    public let id: UUID
    public let sessionID: String
    public let toolUseID: String
    public let answer: String?
    public var answers: [String: String]? = nil
    public static let maxBytes = 524_288

    public init(id: UUID, sessionID: String, toolUseID: String, answer: String?, answers: [String: String]? = nil) {
        self.id = id; self.sessionID = sessionID; self.toolUseID = toolUseID
        self.answer = answer; self.answers = answers
    }
}

public struct HookReceipt: Codable {
    public let id: UUID
    public let submitted: Bool

    public init(id: UUID, submitted: Bool) {
        self.id = id; self.submitted = submitted
    }
}

public enum HookFiles {
    public static var root: URL { LocalStorage.root.appendingPathComponent("bridge", isDirectory: true) }

    /// Returns a Unix domain socket path that always fits within macOS `sockaddr_un.sun_path` (104 bytes).
    public static var socketURL: URL {
        let direct = root.appendingPathComponent("s")
        if direct.path.utf8.count < 100 {
            return direct
        }
        let hash = SHA256.hash(data: Data(LocalStorage.root.path.utf8))
            .prefix(8).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: "/tmp/maie-u\(getuid())", isDirectory: true)
            .appendingPathComponent("\(hash).s")
    }
}

public protocol HookConnectionHandle: AnyObject {
    func send(_ decision: HookDecision) throws
    func close()
}

enum SocketIO {
    static let maxLineBytes = 600_000

    static func makeAddress(path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else {
            throw MaieError.message("Local bridge socket path exceeds OS limit.")
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: capacity) { dest in
                for i in 0..<bytes.count { dest[i] = CChar(bitPattern: bytes[i]) }
                dest[bytes.count] = 0
            }
        }
        return addr
    }

    static func disableSigPipe(_ fd: Int32) {
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func writeAll(_ fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < data.count {
                let n = Darwin.write(fd, base.advanced(by: written), data.count - written)
                if n > 0 {
                    written += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    throw MaieError.message("Local bridge write failed.")
                }
            }
        }
    }

    static func writeJSONLine<T: Encodable>(_ fd: Int32, value: T, limit: Int? = nil) throws {
        var data = try JSONEncoder().encode(value)
        if let limit, data.count > limit { throw LocalSizeLimitError() }
        data.append(0x0A)
        try writeAll(fd, data: data)
    }

    static func peerIdentity(_ fd: Int32) -> (uid: uid_t, pid: pid_t)? {
        var euid: uid_t = 0
        var egid: gid_t = 0
        guard getpeereid(fd, &euid, &egid) == 0 else { return nil }
        var pid: pid_t = 0
        var len = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) == 0 else { return nil }
        return (euid, pid)
    }

    static func ensureSocketDirectory(_ socketURL: URL) throws {
        let dir = socketURL.deletingLastPathComponent()
        var st = stat()
        if lstat(dir.path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else {
                throw MaieError.message("Bridge socket directory has invalid ownership or type.")
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        } else {
            try LocalStorage.directory(dir)
        }
    }
}

public final class SocketHookConnection: HookConnectionHandle {
    private let fd: Int32
    private let peerPID: pid_t
    private let runID: UUID
    private let queue: DispatchQueue
    private var readSource: DispatchSourceRead?
    private var buffer = Data()
    private var acceptedRequestID: UUID?
    private var closed = false
    private var onEnvelope: ((HookEnvelope, SocketHookConnection) -> Void)?
    private var onReceipt: ((HookReceipt) -> Void)?
    private var onDisconnect: ((UUID?) -> Void)?

    init(fd: Int32, peerPID: pid_t, runID: UUID, queue: DispatchQueue,
         onEnvelope: @escaping (HookEnvelope, SocketHookConnection) -> Void,
         onReceipt: @escaping (HookReceipt) -> Void,
         onDisconnect: @escaping (UUID?) -> Void) {
        self.fd = fd
        self.peerPID = peerPID
        self.runID = runID
        self.queue = queue
        self.onEnvelope = onEnvelope
        self.onReceipt = onReceipt
        self.onDisconnect = onDisconnect
        startReading()
    }

    private func startReading() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.handleReadable()
        }
        source.setCancelHandler { [fd] in
            Darwin.close(fd)
        }
        self.readSource = source
        source.resume()
    }

    private func handleReadable() {
        guard !closed else { return }
        var chunk = [UInt8](repeating: 0, count: 4096)
        while !closed {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(contentsOf: chunk[0..<n])
                if buffer.count > SocketIO.maxLineBytes {
                    finish(notifyDisconnect: true)
                    return
                }
                drainBuffer()
            } else if n == 0 {
                finish(notifyDisconnect: true)
                return
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else if errno == EINTR {
                continue
            } else {
                finish(notifyDisconnect: true)
                return
            }
        }
    }

    private func drainBuffer() {
        while !closed, let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if acceptedRequestID == nil {
                guard let packet = try? JSONDecoder().decode(HookRequestPacket.self, from: line),
                      packet.pid == peerPID else {
                    finish(notifyDisconnect: false)
                    return
                }
                acceptedRequestID = packet.id
                let envelope = HookEnvelope(id: packet.id, runID: runID, pid: peerPID,
                                            created: packet.created, timeout: packet.timeout, payload: packet.payload)
                let handler = onEnvelope
                onEnvelope = nil
                handler?(envelope, self)
            } else if let receipt = try? JSONDecoder().decode(HookReceipt.self, from: line) {
                let handler = onReceipt
                onReceipt = nil
                onDisconnect = nil
                handler?(receipt)
                finish(notifyDisconnect: false)
                return
            }
        }
    }

    public func send(_ decision: HookDecision) throws {
        try queue.sync {
            guard !closed else { throw MaieError.message("Hook client is no longer connected.") }
            try SocketIO.writeJSONLine(fd, value: decision, limit: HookDecision.maxBytes)
        }
    }

    public func close() {
        queue.async { [weak self] in
            self?.finish(notifyDisconnect: false)
        }
    }

    private func finish(notifyDisconnect: Bool) {
        guard !closed else { return }
        closed = true
        let disconnect = notifyDisconnect ? onDisconnect : nil
        let id = acceptedRequestID
        onEnvelope = nil
        onReceipt = nil
        onDisconnect = nil
        readSource?.cancel()
        readSource = nil
        disconnect?(id)
    }
}

/// Event-driven Unix domain socket server hosted by Maie.
/// Eliminates idle disk writes and polling timers while enforcing kernel-verified peer UID & PID.
public final class HookBridgeServer {
    public let runID: UUID
    public let socketURL: URL
    private let queue = DispatchQueue(label: "local.maie.hook-bridge", qos: .userInitiated)
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var pendingConnections: [ObjectIdentifier: SocketHookConnection] = [:]
    private var activeConnections: [UUID: SocketHookConnection] = [:]
    private let onRequest: @MainActor (HookEnvelope, HookConnectionHandle) -> Void
    private let onReceipt: @MainActor (HookReceipt) -> Void
    private let onDisconnect: @MainActor (UUID) -> Void

    public init(
        runID: UUID,
        socketURL: URL = HookFiles.socketURL,
        onRequest: @escaping @MainActor (HookEnvelope, HookConnectionHandle) -> Void,
        onReceipt: @escaping @MainActor (HookReceipt) -> Void,
        onDisconnect: @escaping @MainActor (UUID) -> Void
    ) {
        self.runID = runID
        self.socketURL = socketURL
        self.onRequest = onRequest
        self.onReceipt = onReceipt
        self.onDisconnect = onDisconnect
    }

    public func start() throws {
        try SocketIO.ensureSocketDirectory(socketURL)
        _ = unlink(socketURL.path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MaieError.message("Could not create local hook socket.") }
        SocketIO.disableSigPipe(fd)
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var addr = try SocketIO.makeAddress(path: socketURL.path)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            Darwin.close(fd)
            throw MaieError.message("Could not bind local hook socket.")
        }
        _ = chmod(socketURL.path, 0o600)
        guard listen(fd, 32) == 0 else {
            Darwin.close(fd)
            _ = unlink(socketURL.path)
            throw MaieError.message("Could not listen on local hook socket.")
        }
        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.setCancelHandler { [fd, path = socketURL.path] in
            Darwin.close(fd)
            _ = unlink(path)
        }
        acceptSource = source
        source.resume()
    }

    public func stop() {
        queue.sync {
            for conn in pendingConnections.values { conn.close() }
            pendingConnections.removeAll()
            for conn in activeConnections.values { conn.close() }
            activeConnections.removeAll()
            acceptSource?.cancel()
            acceptSource = nil
            listenFD = -1
        }
    }

    private func acceptPending() {
        guard listenFD >= 0 else { return }
        while true {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                if errno == EINTR { continue }
                break
            }
            SocketIO.disableSigPipe(clientFD)
            handleClient(clientFD)
        }
    }

    private func handleClient(_ clientFD: Int32) {
        // Verify peer UID & PID via macOS kernel before reading any payload.
        guard let peer = SocketIO.peerIdentity(clientFD), peer.uid == geteuid(), peer.pid > 1 else {
            Darwin.close(clientFD)
            return
        }
        let flags = fcntl(clientFD, F_GETFL, 0)
        _ = fcntl(clientFD, F_SETFL, flags | O_NONBLOCK)
        var connRef: SocketHookConnection?
        let conn = SocketHookConnection(
            fd: clientFD,
            peerPID: peer.pid,
            runID: runID,
            queue: queue,
            onEnvelope: { [weak self] envelope, connection in
                guard let self else { return }
                self.pendingConnections.removeValue(forKey: ObjectIdentifier(connection))
                self.activeConnections[envelope.id] = connection
                let requestHandler = self.onRequest
                Task { @MainActor in requestHandler(envelope, connection) }
            },
            onReceipt: { [weak self] receipt in
                guard let self else { return }
                self.activeConnections.removeValue(forKey: receipt.id)
                let handler = self.onReceipt
                Task { @MainActor in handler(receipt) }
            },
            onDisconnect: { [weak self] id in
                guard let self else { return }
                if let connRef { self.pendingConnections.removeValue(forKey: ObjectIdentifier(connRef)) }
                if let id {
                    self.activeConnections.removeValue(forKey: id)
                    let handler = self.onDisconnect
                    Task { @MainActor in handler(id) }
                }
            }
        )
        connRef = conn
        pendingConnections[ObjectIdentifier(conn)] = conn
    }
}

public struct HookClientResult {
    public let output: [String: Any]
    public let id: UUID?
    private let socketFD: Int32?

    public init(output: [String: Any], id: UUID?, socketFD: Int32?) {
        self.output = output
        self.id = id
        self.socketFD = socketFD
    }

    public func sendReceipt(submitted: Bool) {
        guard let fd = socketFD, let id else { return }
        try? SocketIO.writeJSONLine(fd, value: HookReceipt(id: id, submitted: submitted))
        Darwin.close(fd)
    }

    public func closeWithoutReceipt() {
        if let fd = socketFD { Darwin.close(fd) }
    }
}

// Each helper remains the only process allowed to return its originating hook's output.
// IPC does not transfer the authority to approve an expired request.
public enum HookBridgeClient {
    public static func wait(payload: Data, timeout: TimeInterval, socketURL: URL = HookFiles.socketURL) throws -> HookClientResult {
        guard let request = try QuestionRequest.parse(payload) else {
            return HookClientResult(output: [:], id: nil, socketFD: nil)
        }
        let lifetime = RequestLifetime(parentID: getppid(), timeout: timeout)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            return HookClientResult(output: [:], id: nil, socketFD: nil)
        }
        SocketIO.disableSigPipe(fd)
        var addr = try SocketIO.makeAddress(path: socketURL.path)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connected != 0 {
            // No listener means Maie is not running. Return no decision so Claude Code shows its
            // own AskUserQuestion prompt instead of stopping the turn with a deny.
            Darwin.close(fd)
            return HookClientResult(output: [:], id: nil, socketFD: nil)
        }
        let id = UUID()
        let packet = HookRequestPacket(id: id, pid: getpid(), created: Date(), timeout: timeout, payload: payload)
        do {
            try SocketIO.writeJSONLine(fd, value: packet)
        } catch {
            Darwin.close(fd)
            return HookClientResult(output: unansweredOutput("Maie: request cancelled, disconnected, or expired."), id: id, socketFD: nil)
        }

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while lifetime.isActive(parentID: getppid()) {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = Darwin.poll(&pfd, 1, 150)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                continue
            }
            if (pfd.revents & Int16(POLLIN)) != 0 {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n <= 0 {
                    // Server closed the socket (Maie quit or restarted).
                    break
                }
                buffer.append(contentsOf: chunk[0..<n])
                if buffer.count > HookDecision.maxBytes + 16 { break }
                if let nl = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<nl])
                    guard let response = try? JSONDecoder().decode(HookDecision.self, from: line),
                          response.id == id, response.sessionID == request.sessionID,
                          response.toolUseID == request.toolUseID,
                          lifetime.isActive(parentID: getppid()) else { break }
                    if let answers = response.answers {
                        guard response.answer == nil else { break }
                        let out = try request.approvedOutput(answers: answers)
                        return HookClientResult(output: out, id: id, socketFD: fd)
                    }
                    guard let answer = response.answer else { break }
                    let out = try request.approvedOutput(answer: answer)
                    return HookClientResult(output: out, id: id, socketFD: fd)
                }
            }
            if (pfd.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                break
            }
        }
        return HookClientResult(output: unansweredOutput("Maie: request cancelled, disconnected, or expired."), id: id, socketFD: fd)
    }
}
