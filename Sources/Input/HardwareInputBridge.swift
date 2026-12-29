// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import GameController

enum X11Keysym {
    static let escape: UInt32 = 0xFF1B
    static let tab: UInt32 = 0xFF09
    static let returnKey: UInt32 = 0xFF0D
    static let backspace: UInt32 = 0xFF08
    static let superL: UInt32 = 0xFFEB
    static let controlL: UInt32 = 0xFFE3
    static let altL: UInt32 = 0xFFE9
    static let left: UInt32 = 0xFF51
    static let up: UInt32 = 0xFF52
    static let right: UInt32 = 0xFF53
    static let down: UInt32 = 0xFF54
    static let f1: UInt32 = 0xFFBE

    static func fromHID(_ code: GCKeyCode) -> UInt32? {
        switch code {
        case .escape: return escape
        case .tab: return tab
        case .returnOrEnter: return returnKey
        case .deleteOrBackspace: return backspace
        case .leftGUI, .rightGUI: return superL
        case .leftControl, .rightControl: return controlL
        case .leftAlt, .rightAlt: return altL
        case .leftArrow: return left
        case .upArrow: return up
        case .rightArrow: return right
        case .downArrow: return down
        default: return nil
        }
    }
}

@MainActor
final class HardwareInputBridge {
    private let rfb: RFBClient
    private var cursorX: Double = 640
    private var cursorY: Double = 360
    private var buttonMask: UInt8 = 0
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(rfb: RFBClient) {
        self.rfb = rfb
        let kbObs = NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let kb = note.object as? GCKeyboard else { return }
            Task { @MainActor [weak self] in self?.bind(kb) }
        }
        let mouseObs = NotificationCenter.default.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let mouse = note.object as? GCMouse else { return }
            Task { @MainActor [weak self] in self?.bind(mouse) }
        }
        observers = [kbObs, mouseObs]
        if let kb = GCKeyboard.coalesced { bind(kb) }
        if let mouse = GCMouse.current { bind(mouse) }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func bind(_ keyboard: GCKeyboard) {
        keyboard.keyboardInput?.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            guard let sym = X11Keysym.fromHID(keyCode) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                try? await self.rfb.sendKey(keysym: sym, down: pressed)
            }
        }
    }

    private func bind(_ mouse: GCMouse) {
        guard let input = mouse.mouseInput else { return }
        input.mouseMovedHandler = { [weak self] _, dx, dy in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.cursorX = max(0, min(self.cursorX + Double(dx), 1919))
                self.cursorY = max(0, min(self.cursorY - Double(dy), 1079))
                let x = UInt16(self.cursorX), y = UInt16(self.cursorY)
                try? await self.rfb.sendPointer(x: x, y: y, buttonMask: self.buttonMask)
            }
        }
        input.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
            Task { @MainActor [weak self] in self?.updateButton(bit: 0x01, pressed: pressed) }
        }
        input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
            Task { @MainActor [weak self] in self?.updateButton(bit: 0x04, pressed: pressed) }
        }
        input.scroll.valueChangedHandler = { [weak self] _, _, yVal in
            guard abs(yVal) > 0.2 else { return }
            let wheelBit: UInt8 = yVal > 0 ? 0x08 : 0x10
            Task { @MainActor [weak self] in
                guard let self else { return }
                let x = UInt16(self.cursorX), y = UInt16(self.cursorY)
                try? await self.rfb.sendPointer(x: x, y: y, buttonMask: self.buttonMask | wheelBit)
                try? await self.rfb.sendPointer(x: x, y: y, buttonMask: self.buttonMask)
            }
        }
    }

    private func updateButton(bit: UInt8, pressed: Bool) {
        if pressed { buttonMask |= bit } else { buttonMask &= ~bit }
        let x = UInt16(cursorX), y = UInt16(cursorY)
        Task { try? await rfb.sendPointer(x: x, y: y, buttonMask: buttonMask) }
    }
}
