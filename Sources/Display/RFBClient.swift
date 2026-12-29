// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import Network
import UIKit

actor RFBClient {
    enum Encoding: Int32 {
        case raw = 0
        case copyRect = 1
        case tight = 7
        case zrle = 16
        case cursor = -239
        case desktopSize = -223
        case extendedDesktopSize = -308
    }

    private var connection: NWConnection?
    private(set) var framebufferWidth: Int = 1280
    private(set) var framebufferHeight: Int = 720
    private(set) var supportsExtendedDesktopSize = true
    private(set) var isConnected = false

    func connect(host: String = "127.0.0.1", port: UInt16 = 5900) async throws {
        let params = NWParameters.tcp
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
        }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let conn = NWConnection(host: .init(host), port: nwPort, using: params)
        self.connection = conn
        conn.start(queue: .global(qos: .userInteractive))
        try await sendVersionHandshake()
        try await sendSetPixelFormatBGRA8()
        try await sendSetEncodings([.zrle, .tight, .copyRect, .raw, .extendedDesktopSize, .desktopSize, .cursor])
        try await requestFramebufferUpdate(incremental: false)
        isConnected = true
    }

    func disconnect() {
        isConnected = false
        connection?.cancel()
        connection = nil
    }

    func sendKey(keysym: UInt32, down: Bool) async throws {
        let pkt: [UInt8] = [
            4, down ? 1 : 0, 0, 0,
            UInt8((keysym >> 24) & 0xFF),
            UInt8((keysym >> 16) & 0xFF),
            UInt8((keysym >> 8) & 0xFF),
            UInt8(keysym & 0xFF)
        ]
        try await send(pkt)
    }

    func sendPointer(x: UInt16, y: UInt16, buttonMask: UInt8) async throws {
        let pkt: [UInt8] = [
            5, buttonMask,
            UInt8((x >> 8) & 0xFF), UInt8(x & 0xFF),
            UInt8((y >> 8) & 0xFF), UInt8(y & 0xFF)
        ]
        try await send(pkt)
    }

    func sendClientCutText(_ text: String) async throws {
        let payload = Array(text.utf8)
        let len = UInt32(payload.count)
        var pkt: [UInt8] = [
            6, 0, 0, 0,
            UInt8((len >> 24) & 0xFF),
            UInt8((len >> 16) & 0xFF),
            UInt8((len >> 8) & 0xFF),
            UInt8(len & 0xFF)
        ]
        pkt.append(contentsOf: payload)
        try await send(pkt)
    }

    func sendSetDesktopSize(width: UInt16, height: UInt16) async throws {
        guard supportsExtendedDesktopSize else { return }
        let w = max(640, width & ~1)
        let h = max(480, height & ~1)
        framebufferWidth = Int(w)
        framebufferHeight = Int(h)
        let pkt: [UInt8] = [
            251, 0,
            UInt8(w >> 8), UInt8(w & 0xFF),
            UInt8(h >> 8), UInt8(h & 0xFF),
            1, 0,
            0, 0, 0, 0,
            0, 0, 0, 0,
            UInt8(w >> 8), UInt8(w & 0xFF),
            UInt8(h >> 8), UInt8(h & 0xFF),
            0, 0, 0, 0
        ]
        try await send(pkt)
    }

    func requestFramebufferUpdate(incremental: Bool) async throws {
        let w = UInt16(framebufferWidth)
        let h = UInt16(framebufferHeight)
        let pkt: [UInt8] = [
            3, incremental ? 1 : 0,
            0, 0, 0, 0,
            UInt8(w >> 8), UInt8(w & 0xFF),
            UInt8(h >> 8), UInt8(h & 0xFF)
        ]
        try await send(pkt)
    }

    private func sendVersionHandshake() async throws {
        try await send(Array("RFB 003.008\n".utf8))
    }

    private func sendSetPixelFormatBGRA8() async throws {
        let pkt: [UInt8] = [
            0, 0, 0, 0,
            32, 24, 0, 1,
            0, 255, 0, 255, 0, 255,
            16, 8, 0,
            0, 0, 0
        ]
        try await send(pkt)
    }

    private func sendSetEncodings(_ encodings: [Encoding]) async throws {
        let count = UInt16(encodings.count)
        var pkt: [UInt8] = [2, 0, UInt8(count >> 8), UInt8(count & 0xFF)]
        for enc in encodings {
            let v = UInt32(bitPattern: enc.rawValue)
            pkt.append(UInt8((v >> 24) & 0xFF))
            pkt.append(UInt8((v >> 16) & 0xFF))
            pkt.append(UInt8((v >> 8) & 0xFF))
            pkt.append(UInt8(v & 0xFF))
        }
        try await send(pkt)
    }

    private func send(_ bytes: [UInt8]) async throws {
        guard let conn = connection else { return }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: Data(bytes), completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }
    }
}
