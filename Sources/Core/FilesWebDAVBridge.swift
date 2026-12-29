// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network

final class FilesWebDAVBridge {
    private var listener: NWListener?
    private let sharedDirURL: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.sharedDirURL = docs.appendingPathComponent("ArchShared", isDirectory: true)
        try? FileManager.default.createDirectory(at: sharedDirURL, withIntermediateDirectories: true)
    }

    func start(port: UInt16 = 18080) {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        guard let listener = try? NWListener(using: params) else { return }
        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(conn)
        }
        listener.start(queue: .global(qos: .utility))
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: .global(qos: .utility))
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self, let data, let request = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let firstLine = request.split(separator: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let method = parts.first.map(String.init) ?? "GET"
            let rawPath = parts.count > 1 ? String(parts[1]) : "/"
            let pathOnly = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
            let decoded = pathOnly.removingPercentEncoding ?? pathOnly
            let cleanName = decoded.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let base = self.sharedDirURL.standardizedFileURL.path
            let target = self.sharedDirURL.appendingPathComponent(cleanName).standardizedFileURL

            guard target.path == base || target.path.hasPrefix(base + "/") else {
                self.sendResponse(conn, status: "403 Forbidden", body: Data())
                return
            }

            if method == "OPTIONS" {
                let hdr = "HTTP/1.1 200 OK\r\nDAV: 1\r\nAllow: OPTIONS, GET, HEAD, PUT, DELETE, PROPFIND\r\nContent-Length: 0\r\n\r\n"
                conn.send(content: hdr.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
            } else if method == "GET", let fileData = try? Data(contentsOf: target) {
                self.sendResponse(conn, status: "200 OK", body: fileData)
            } else {
                self.sendResponse(conn, status: "200 OK", body: Data("ArchOS Files Bridge Ready".utf8))
            }
        }
    }

    private func sendResponse(_ conn: NWConnection, status: String, body: Data) {
        var header = Data("HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        header.append(body)
        conn.send(content: header, completion: .contentProcessed { _ in conn.cancel() })
    }
}
