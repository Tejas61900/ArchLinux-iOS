// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

actor QMPClient {
    enum QMPError: Error {
        case socketPathTooLong
        case connectFailed(Int32)
        case writeFailed
    }

    private var fd: Int32 = -1
    private let socketURL: URL

    init(socketURL: URL) {
        self.socketURL = socketURL
    }

    func connect() throws {
        if fd >= 0 { return }
        let path = socketURL.path
        guard path.utf8.count < 100 else { throw QMPError.socketPathTooLong }

        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { throw QMPError.connectFailed(errno) }
        var one: Int32 = 1
        _ = setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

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
        try sendRaw("{\"execute\":\"qmp_capabilities\"}\n")
    }

    private func ensureConnected() throws {
        if fd < 0 {
            try connect()
        }
    }

    func pauseVM() throws {
        try ensureConnected()
        try sendRaw("{\"execute\":\"stop\"}\n")
    }

    func resumeVM() throws {
        try ensureConnected()
        try sendRaw("{\"execute\":\"cont\"}\n")
    }

    func saveSnapshot(name: String) throws {
        try ensureConnected()
        try sendRaw("{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"savevm \(name)\"}}\n")
    }

    func loadSnapshot(name: String) throws {
        try ensureConnected()
        try sendRaw("{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"loadvm \(name)\"}}\n")
    }

    func quitVM() throws {
        try ensureConnected()
        try sendRaw("{\"execute\":\"quit\"}\n")
    }

    func disconnect() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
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
}
