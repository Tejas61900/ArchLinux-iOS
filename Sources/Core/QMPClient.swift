// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

struct QMPStatus: Sendable, Equatable {
    let status: String
    let running: Bool
    let singlestep: Bool
}

struct QMPCPUInfo: Sendable, Equatable {
    let cpuIndex: Int
    let threadId: Int?
    let halted: Bool?
}

actor QMPClient {
    enum QMPError: Error {
        case socketPathTooLong(Int)
        case connectFailed(Int32)
        case writeFailed
        case readFailed(Int32)
        case connectionClosed
        case invalidResponse
        case remoteError(String)
    }

    private var fd: Int32 = -1
    private var lineBuffer = Data()
    private let socketURL: URL

    init(socketURL: URL) {
        self.socketURL = socketURL
    }

    func connect() throws {
        if fd >= 0 { return }
        let path = socketURL.path
        let utf8Count = path.utf8.count
        guard utf8Count < 100 else { throw QMPError.socketPathTooLong(utf8Count) }

        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { throw QMPError.connectFailed(errno) }
        var one: Int32 = 1
        _ = setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        _ = setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            path.utf8CString.withUnsafeBytes { src in
                raw.copyMemory(from: UnsafeRawBufferPointer(start: src.baseAddress, count: min(raw.count, src.count)))
            }
        }

        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(sock, $0, len)
            }
        }
        guard rc == 0 else {
            let err = errno
            Darwin.close(sock)
            throw QMPError.connectFailed(err)
        }
        self.fd = sock
        self.lineBuffer.removeAll(keepingCapacity: true)

        do {
            // Read QEMU's initial {"QMP": ...} greeting and negotiate capabilities
            _ = try readJSONLine()
            try sendRaw("{\"execute\":\"qmp_capabilities\"}\n")
            _ = try readCommandResponse()
        } catch {
            disconnect()
            throw error
        }
    }

    private func ensureConnected() throws {
        if fd < 0 {
            try connect()
        }
    }

    func execute(_ command: String, arguments: [String: Any]? = nil) throws -> Any {
        try ensureConnected()
        var payload: [String: Any] = ["execute": command]
        if let arguments {
            payload["arguments"] = arguments
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard var line = String(data: data, encoding: .utf8) else {
            throw QMPError.writeFailed
        }
        line.append("\n")
        try sendRaw(line)
        return try readCommandResponse()
    }

    func queryStatus() throws -> QMPStatus {
        let ret = try execute("query-status") as? [String: Any] ?? [:]
        return QMPStatus(
            status: (ret["status"] as? String) ?? "unknown",
            running: (ret["running"] as? Bool) ?? false,
            singlestep: (ret["singlestep"] as? Bool) ?? false
        )
    }

    func queryCPUsFast() throws -> [QMPCPUInfo] {
        let arr = try execute("query-cpus-fast") as? [[String: Any]] ?? []
        return arr.compactMap { entry in
            guard let idx = entry["cpu-index"] as? Int else { return nil }
            return QMPCPUInfo(
                cpuIndex: idx,
                threadId: entry["thread-id"] as? Int,
                halted: entry["halted"] as? Bool
            )
        }
    }

    func humanMonitorCommand(_ commandLine: String) throws -> String {
        let ret = try execute("human-monitor-command", arguments: ["command-line": commandLine])
        return (ret as? String) ?? ""
    }

    func pauseVM() throws {
        _ = try execute("stop")
    }

    func resumeVM() throws {
        _ = try execute("cont")
    }

    func saveSnapshot(name: String) throws {
        _ = try execute("human-monitor-command", arguments: ["command-line": "savevm \(name)"])
    }

    func loadSnapshot(name: String) throws {
        _ = try execute("human-monitor-command", arguments: ["command-line": "loadvm \(name)"])
    }

    func quitVM() throws {
        _ = try execute("quit")
    }

    func disconnect() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
        lineBuffer.removeAll(keepingCapacity: false)
    }

    private func sendRaw(_ command: String) throws {
        guard fd >= 0, let data = command.data(using: .utf8) else { throw QMPError.writeFailed }
        let written = data.withUnsafeBytes { ptr in
            Darwin.write(fd, ptr.baseAddress, ptr.count)
        }
        if written < 0 {
            disconnect()
            throw QMPError.writeFailed
        }
    }

    private func readJSONLine() throws -> [String: Any] {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let nlIndex = lineBuffer.firstIndex(of: 0x0A) {
                let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<nlIndex)
                lineBuffer.removeSubrange(lineBuffer.startIndex...nlIndex)
                if lineData.isEmpty { continue }
                guard let obj = try JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    throw QMPError.invalidResponse
                }
                return obj
            }
            guard fd >= 0 else { throw QMPError.connectionClosed }
            let n = Darwin.recv(fd, &chunk, chunk.count, 0)
            if n == 0 {
                disconnect()
                throw QMPError.connectionClosed
            }
            if n < 0 {
                let err = errno
                if err == EINTR { continue }
                disconnect()
                throw QMPError.readFailed(err)
            }
            lineBuffer.append(contentsOf: chunk[0..<n])
        }
    }

    private func readCommandResponse() throws -> Any {
        for _ in 0..<32 {
            let msg = try readJSONLine()
            if msg["event"] != nil {
                continue
            }
            if let errObj = msg["error"] as? [String: Any] {
                let desc = (errObj["desc"] as? String) ?? "QMP error"
                throw QMPError.remoteError(desc)
            }
            if let ret = msg["return"] {
                return ret
            }
        }
        throw QMPError.invalidResponse
    }
}
