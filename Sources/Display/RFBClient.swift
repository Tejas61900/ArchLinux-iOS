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
        case fence = -312
        case continuousUpdates = -313
    }

    enum RFBError: Error {
        case notConnected
        case connectionClosed
        case protocolError(String)
    }

    private var connection: NWConnection?
    private var readBuffer = Data()
    private var readOffset: Int = 0
    private var receiveTask: Task<Void, Never>?
    private var framebuffer = Data()
    private var textureStore: MetalFramebufferStore?
    private var frameEventCallback: (@Sendable (Int, Int) -> Void)?

    private(set) var framebufferWidth: Int = 1280
    private(set) var framebufferHeight: Int = 720
    private(set) var supportsExtendedDesktopSize = true
    private(set) var isConnected = false
    private var supportsContinuousUpdates = false
    private var continuousUpdatesActive = false
    private var supportsFence = false

    func attachTextureStore(_ store: MetalFramebufferStore?, onFrameCommitted: (@Sendable (Int, Int) -> Void)?) {
        self.textureStore = store
        self.frameEventCallback = onFrameCommitted
    }

    func connect(host: String = "127.0.0.1", port: UInt16 = 5900) async throws {
        disconnect()
        let params = NWParameters.tcp
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
            tcp.connectionTimeout = 5
        }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let conn = NWConnection(host: .init(host), port: nwPort, using: params)
        self.connection = conn

        try await waitUntilReady(conn)

        // 1. ProtocolVersion handshake (12 bytes)
        let serverVersion = try await readExact(12)
        guard let versionStr = String(data: serverVersion, encoding: .ascii),
              versionStr.hasPrefix("RFB ") else {
            throw RFBError.protocolError("Invalid RFB banner")
        }
        try await send(Array("RFB 003.008\n".utf8))

        // 2. Security handshake (RFB 3.8: count + types; pick type 1 = None)
        let secCountData = try await readExact(1)
        let secCount = Int(secCountData[0])
        if secCount == 0 {
            throw RFBError.protocolError("Server offered 0 security types")
        }
        let secTypes = try await readExact(secCount)
        guard secTypes.contains(1) else {
            throw RFBError.protocolError("VNC server requires unsupported auth")
        }
        try await send([1])

        let secResult = try await readExact(4)
        if readUInt32(secResult, offset: 0) != 0 {
            throw RFBError.protocolError("VNC security handshake rejected")
        }

        // 3. ClientInit (shared = 1)
        try await send([1])

        // 4. ServerInit (2B w + 2B h + 16B pixelFormat + 4B nameLen + name)
        let initHdr = try await readExact(24)
        let w = Int(readUInt16(initHdr, offset: 0))
        let h = Int(readUInt16(initHdr, offset: 2))
        let nameLen = Int(readUInt32(initHdr, offset: 20))
        if nameLen > 0 {
            _ = try await readExact(nameLen)
        }
        resizeFramebuffer(width: max(1, w), height: max(1, h))

        // 5. Pixel format (BGRA8888 LE) + Encodings (Raw + CopyRect + Resize + ContinuousUpdates + Fence)
        try await sendSetPixelFormatBGRA8()
        try await sendSetEncodings([
            .copyRect, .raw,
            .extendedDesktopSize, .desktopSize,
            .continuousUpdates, .fence
        ])
        isConnected = true
        try await requestFramebufferUpdate(incremental: false)

        // 6. Start background 60 FPS frame decoder loop
        receiveTask = Task { [weak self] in
            await self?.runReceiveLoop()
        }
    }

    func disconnect() {
        receiveTask?.cancel()
        receiveTask = nil
        isConnected = false
        supportsContinuousUpdates = false
        continuousUpdatesActive = false
        supportsFence = false
        readBuffer.removeAll(keepingCapacity: false)
        readOffset = 0
        connection?.cancel()
        connection = nil
    }

    func sendKey(keysym: UInt32, down: Bool) async throws {
        guard isConnected else { return }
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
        guard isConnected else { return }
        let pkt: [UInt8] = [
            5, buttonMask,
            UInt8((x >> 8) & 0xFF), UInt8(x & 0xFF),
            UInt8((y >> 8) & 0xFF), UInt8(y & 0xFF)
        ]
        try await send(pkt)
    }

    func sendClientCutText(_ text: String) async throws {
        guard isConnected else { return }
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
        guard isConnected, supportsExtendedDesktopSize else { return }
        let w = max(640, width & ~1)
        let h = max(480, height & ~1)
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
        guard isConnected else { return }
        let w = UInt16(min(65535, framebufferWidth))
        let h = UInt16(min(65535, framebufferHeight))
        let pkt: [UInt8] = [
            3, incremental ? 1 : 0,
            0, 0, 0, 0,
            UInt8(w >> 8), UInt8(w & 0xFF),
            UInt8(h >> 8), UInt8(h & 0xFF)
        ]
        try await send(pkt)
    }

    private func sendEnableContinuousUpdates(enable: Bool, x: UInt16, y: UInt16, w: UInt16, h: UInt16) async throws {
        guard isConnected else { return }
        let pkt: [UInt8] = [
            150, enable ? 1 : 0,
            UInt8(x >> 8), UInt8(x & 0xFF),
            UInt8(y >> 8), UInt8(y & 0xFF),
            UInt8(w >> 8), UInt8(w & 0xFF),
            UInt8(h >> 8), UInt8(h & 0xFF)
        ]
        try await send(pkt)
    }

    private func sendFence(flags: UInt32, payload: Data) async throws {
        guard isConnected else { return }
        let trimmed = payload.prefix(64)
        var pkt: [UInt8] = [
            248, 0, 0, 0,
            UInt8((flags >> 24) & 0xFF),
            UInt8((flags >> 16) & 0xFF),
            UInt8((flags >> 8) & 0xFF),
            UInt8(flags & 0xFF),
            UInt8(trimmed.count)
        ]
        pkt.append(contentsOf: trimmed)
        try await send(pkt)
    }

    // MARK: - Receive Loop

    private func runReceiveLoop() async {
        while !Task.isCancelled && isConnected {
            do {
                let msgType = (try await readExact(1))[0]
                switch msgType {
                case 0: // FramebufferUpdate
                    let hdr = try await readExact(3)
                    let rectCount = Int(readUInt16(hdr, offset: 1))
                    var dirty = false
                    var resized = false
                    for _ in 0..<rectCount {
                        let rh = try await readExact(12)
                        let rx = Int(readUInt16(rh, offset: 0))
                        let ry = Int(readUInt16(rh, offset: 2))
                        let rw = Int(readUInt16(rh, offset: 4))
                        let rhgt = Int(readUInt16(rh, offset: 6))
                        let enc = Int32(bitPattern: readUInt32(rh, offset: 8))

                        switch enc {
                        case Encoding.raw.rawValue:
                            let byteCount = rw * rhgt * 4
                            let pixels = try await readExact(byteCount)
                            blitRaw(pixels: pixels, x: rx, y: ry, w: rw, h: rhgt)
                            textureStore?.uploadRect(
                                pixels: pixels,
                                x: rx, y: ry, w: rw, h: rhgt,
                                fbWidth: framebufferWidth, fbHeight: framebufferHeight
                            )
                            dirty = true
                        case Encoding.copyRect.rawValue:
                            let src = try await readExact(4)
                            let sx = Int(readUInt16(src, offset: 0))
                            let sy = Int(readUInt16(src, offset: 2))
                            let copied = copyRect(srcX: sx, srcY: sy, dstX: rx, dstY: ry, w: rw, h: rhgt)
                            if let copied {
                                textureStore?.uploadRect(
                                    pixels: copied,
                                    x: rx, y: ry, w: rw, h: rhgt,
                                    fbWidth: framebufferWidth, fbHeight: framebufferHeight
                                )
                            }
                            dirty = true
                        case Encoding.desktopSize.rawValue:
                            resizeFramebuffer(width: max(1, rw), height: max(1, rhgt))
                            resized = true
                        case Encoding.extendedDesktopSize.rawValue:
                            let extHdr = try await readExact(4)
                            let numScreens = Int(extHdr[0])
                            if numScreens > 0 {
                                _ = try await readExact(numScreens * 16)
                            }
                            resizeFramebuffer(width: max(1, rw), height: max(1, rhgt))
                            resized = true
                        default:
                            throw RFBError.protocolError("Unsupported encoding \(enc)")
                        }
                    }

                    if resized {
                        if supportsContinuousUpdates {
                            continuousUpdatesActive = true
                            try await sendEnableContinuousUpdates(
                                enable: true,
                                x: 0, y: 0,
                                w: UInt16(min(65535, framebufferWidth)),
                                h: UInt16(min(65535, framebufferHeight))
                            )
                        }
                        try await requestFramebufferUpdate(incremental: false)
                    }

                    if dirty {
                        textureStore?.requestDraw()
                        frameEventCallback?(framebufferWidth, framebufferHeight)
                    }

                    if !continuousUpdatesActive {
                        try await requestFramebufferUpdate(incremental: true)
                    }

                case 1: // SetColourMapEntries
                    let hdr = try await readExact(5)
                    let numColors = Int(readUInt16(hdr, offset: 3))
                    if numColors > 0 { _ = try await readExact(numColors * 6) }

                case 2: // Bell
                    break

                case 3: // ServerCutText
                    let hdr = try await readExact(7)
                    let len = Int(readUInt32(hdr, offset: 3))
                    if len > 0 {
                        let textData = try await readExact(len)
                        if let text = String(data: textData, encoding: .utf8) ?? String(data: textData, encoding: .isoLatin1) {
                            await MainActor.run { UIPasteboard.general.string = text }
                        }
                    }

                case 150: // EndOfContinuousUpdates (TigerVNC confirms -313 support)
                    supportsContinuousUpdates = true
                    if !continuousUpdatesActive {
                        continuousUpdatesActive = true
                        try await sendEnableContinuousUpdates(
                            enable: true,
                            x: 0, y: 0,
                            w: UInt16(min(65535, framebufferWidth)),
                            h: UInt16(min(65535, framebufferHeight))
                        )
                    }

                case 248: // ServerFence
                    supportsFence = true
                    let hdr = try await readExact(8)
                    let flags = readUInt32(hdr, offset: 3)
                    let len = Int(hdr[7])
                    let payload = len > 0 ? try await readExact(len) : Data()
                    if (flags & 0x8000_0000) != 0 {
                        try await sendFence(flags: flags & 0x7FFF_FFFF, payload: payload)
                    }

                default:
                    throw RFBError.protocolError("Unknown RFB server message \(msgType)")
                }
            } catch {
                fputs("[ArchOS][RFB] Receive loop ended: \(error)\n", stderr)
                fflush(stderr)
                isConnected = false
                break
            }
        }
    }

    private func resizeFramebuffer(width: Int, height: Int) {
        framebufferWidth = width
        framebufferHeight = height
        framebuffer = Data(count: width * height * 4)
        textureStore?.resize(width: width, height: height)
    }

    private func blitRaw(pixels: Data, x: Int, y: Int, w: Int, h: Int) {
        guard w > 0, h > 0, x >= 0, y >= 0,
              x + w <= framebufferWidth, y + h <= framebufferHeight else { return }
        let stride = framebufferWidth * 4
        let rowBytes = w * 4
        framebuffer.withUnsafeMutableBytes { dstRaw in
            pixels.withUnsafeBytes { srcRaw in
                guard let dstBase = dstRaw.baseAddress, let srcBase = srcRaw.baseAddress else { return }
                for row in 0..<h {
                    let dstOffset = (y + row) * stride + x * 4
                    let srcOffset = row * rowBytes
                    memcpy(dstBase.advanced(by: dstOffset), srcBase.advanced(by: srcOffset), rowBytes)
                }
            }
        }
    }

    private func copyRect(srcX: Int, srcY: Int, dstX: Int, dstY: Int, w: Int, h: Int) -> Data? {
        guard w > 0, h > 0,
              srcX >= 0, srcY >= 0, srcX + w <= framebufferWidth, srcY + h <= framebufferHeight,
              dstX >= 0, dstY >= 0, dstX + w <= framebufferWidth, dstY + h <= framebufferHeight else { return nil }
        let stride = framebufferWidth * 4
        let rowBytes = w * 4
        var temp = Data(count: rowBytes * h)
        framebuffer.withUnsafeBytes { srcRaw in
            temp.withUnsafeMutableBytes { tmpRaw in
                guard let srcBase = srcRaw.baseAddress, let tmpBase = tmpRaw.baseAddress else { return }
                for row in 0..<h {
                    memcpy(tmpBase.advanced(by: row * rowBytes),
                           srcBase.advanced(by: (srcY + row) * stride + srcX * 4),
                           rowBytes)
                }
            }
        }
        blitRaw(pixels: temp, x: dstX, y: dstY, w: w, h: h)
        return temp
    }

    // MARK: - Wire Helpers

    private func waitUntilReady(_ conn: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            conn.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    conn.stateUpdateHandler = nil
                    cont.resume()
                case .failed(let err):
                    resumed = true
                    conn.stateUpdateHandler = nil
                    cont.resume(throwing: err)
                case .cancelled:
                    resumed = true
                    conn.stateUpdateHandler = nil
                    cont.resume(throwing: RFBError.connectionClosed)
                default:
                    break
                }
            }
            conn.start(queue: .global(qos: .userInteractive))
        }
    }

    private func readExact(_ count: Int) async throws -> Data {
        while (readBuffer.count - readOffset) < count {
            guard let conn = connection else { throw RFBError.notConnected }
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                conn.receive(minimumIncompleteLength: 1, maximumLength: 262144) { data, _, isComplete, err in
                    if let err {
                        cont.resume(throwing: err)
                    } else if let data, !data.isEmpty {
                        cont.resume(returning: data)
                    } else if isComplete {
                        cont.resume(throwing: RFBError.connectionClosed)
                    } else {
                        cont.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty { throw RFBError.connectionClosed }
            readBuffer.append(chunk)
        }
        let start = readBuffer.startIndex + readOffset
        let end = start + count
        let result = Data(readBuffer[start..<end])
        readOffset += count
        if readOffset >= 65536 || readOffset * 2 >= readBuffer.count {
            readBuffer.removeFirst(readOffset)
            readOffset = 0
        }
        return result
    }

    private func readUInt16(_ data: Data, offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private func readUInt32(_ data: Data, offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
        (UInt32(data[offset + 1]) << 16) |
        (UInt32(data[offset + 2]) << 8) |
        UInt32(data[offset + 3])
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
        guard let conn = connection else { throw RFBError.notConnected }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: Data(bytes), completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }
    }
}
