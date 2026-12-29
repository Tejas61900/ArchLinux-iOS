// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import AVFoundation
import Network

final class AudioBridge {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var connection: NWConnection?
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48_000, channels: 2, interleaved: true)
    private var isRunning = false
    private var remainder = Data()

    func start(host: String = "127.0.0.1", port: UInt16 = 4714) {
        guard !isRunning, let format, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        isRunning = true
        remainder.removeAll(keepingCapacity: true)

        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)

        if player.engine == nil {
            engine.attach(player)
        }
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
        player.play()

        let conn = NWConnection(host: .init(host), port: nwPort, using: .tcp)
        self.connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.readLoop()
            }
        }
        conn.start(queue: .global(qos: .userInitiated))
    }

    func stop() {
        isRunning = false
        connection?.cancel()
        connection = nil
        player.stop()
        engine.stop()
    }

    private func readLoop() {
        guard isRunning, let conn = connection else { return }
        conn.receive(minimumIncompleteLength: 4096, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self, self.isRunning else { return }
            if let data, !data.isEmpty {
                self.schedulePCM(data)
            }
            if !isComplete && error == nil {
                self.readLoop()
            }
        }
    }

    private func schedulePCM(_ data: Data) {
        guard let format else { return }
        var combined = remainder
        combined.append(data)
        let usable = (combined.count / 4) * 4
        remainder = Data(combined.dropFirst(usable))
        let frameCount = UInt32(usable / 4)
        guard frameCount > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        if let channelData = buffer.int16ChannelData {
            combined.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    memcpy(channelData[0], base, usable)
                }
            }
            player.scheduleBuffer(buffer, completionHandler: nil)
        }
    }
}
