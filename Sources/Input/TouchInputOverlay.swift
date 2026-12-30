// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

/// Observes live iOS keyboard frame overlap in window coordinates (handles landscape, QuickType, hardware keyboards).
@MainActor
final class KeyboardViewportObserver: ObservableObject {
    @Published var keyboardOverlap: CGFloat = 0
    @Published var animationDuration: Double = 0.25

    private var tokens: [NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        tokens.append(nc.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in
                self?.handle(note, isHiding: false)
            }
        })
        tokens.append(nc.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor [weak self] in
                self?.handle(note, isHiding: true)
            }
        })
    }

    private func handle(_ note: Notification, isHiding: Bool) {
        guard let info = note.userInfo else { return }
        animationDuration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        guard !isHiding,
              let endFrameScreen = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              let window = UIApplication.shared.connectedScenes
                  .compactMap({ $0 as? UIWindowScene })
                  .flatMap({ $0.windows })
                  .first(where: { $0.isKeyWindow })
        else {
            keyboardOverlap = 0
            return
        }
        let endInWindow = window.convert(endFrameScreen, from: window.screen.coordinateSpace)
        let intersection = window.bounds.intersection(endInWindow)
        keyboardOverlap = intersection.isNull ? 0 : max(0, window.bounds.maxY - intersection.minY)
    }

    deinit {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
    }
}

/// Computes the aspect-fit rectangle of a guest framebuffer inside a container size.
func fittedFramebufferRect(container: CGSize, fbWidth: Int, fbHeight: Int) -> CGRect {
    guard container.width > 0, container.height > 0, fbWidth > 0, fbHeight > 0 else {
        return CGRect(origin: .zero, size: container)
    }
    let fbAspect = CGFloat(fbWidth) / CGFloat(fbHeight)
    let viewAspect = container.width / container.height
    if viewAspect > fbAspect {
        let h = container.height
        let w = h * fbAspect
        return CGRect(x: (container.width - w) * 0.5, y: 0, width: w, height: h)
    } else {
        let w = container.width
        let h = w / fbAspect
        return CGRect(x: 0, y: (container.height - h) * 0.5, width: w, height: h)
    }
}

/// Maps a guest framebuffer coordinate to screen coordinates accounting for zoomScale and panOffset.
func guestToScreenPoint(
    guest: CGPoint,
    container: CGSize,
    fbWidth: Int,
    fbHeight: Int,
    zoomScale: CGFloat,
    panOffset: CGSize
) -> CGPoint {
    let fit = fittedFramebufferRect(container: container, fbWidth: fbWidth, fbHeight: fbHeight)
    let ux = fit.minX + (guest.x / CGFloat(max(1, fbWidth))) * fit.width
    let uy = fit.minY + (guest.y / CGFloat(max(1, fbHeight))) * fit.height
    let cx = container.width * 0.5
    let cy = container.height * 0.5
    return CGPoint(
        x: cx + (ux - cx) * zoomScale + panOffset.width,
        y: cy + (uy - cy) * zoomScale + panOffset.height
    )
}

/// Inset-aware pan clamping (allows shifting the desktop upward above the iOS keyboard even at 1.0x zoom).
func clampedPanOffset(
    _ proposed: CGSize,
    container: CGSize,
    fbWidth: Int,
    fbHeight: Int,
    zoomScale: CGFloat,
    topInset: CGFloat = 0,
    bottomInset: CGFloat = 0,
    overscrollMargin: CGFloat = 40
) -> CGSize {
    let fit = fittedFramebufferRect(container: container, fbWidth: fbWidth, fbHeight: fbHeight)
    let scaledW = fit.width * zoomScale
    let scaledH = fit.height * zoomScale
    let cy = container.height * 0.5

    let maxPanX: CGFloat = (zoomScale <= 1.01 && bottomInset <= 0)
        ? 0
        : max(0, (scaledW - container.width) * 0.5 + (zoomScale > 1.01 ? overscrollMargin : 0))
    let clampedX = min(max(proposed.width, -maxPanX), maxPanX)

    let contentTopAtZero = cy - scaledH * 0.5
    let contentBottomAtZero = cy + scaledH * 0.5
    let visibleTop = topInset
    let visibleBottom = max(visibleTop + 48, container.height - bottomInset)

    let maxPanY = max(0, visibleTop - contentTopAtZero + (zoomScale > 1.01 ? overscrollMargin : 0))
    let minPanY = min(0, visibleBottom - contentBottomAtZero - (zoomScale > 1.01 ? overscrollMargin : 0))

    let clampedY: CGFloat
    if zoomScale <= 1.01 && bottomInset <= 0 {
        clampedY = 0
    } else if minPanY <= maxPanY {
        clampedY = min(max(proposed.height, minPanY), maxPanY)
    } else {
        let visibleCenterY = (visibleTop + visibleBottom) * 0.5
        clampedY = visibleCenterY - cy
    }

    return CGSize(width: clampedX, height: clampedY)
}

/// Computes a pan offset that keeps `cursorGuest` inside the unobstructed visible rect above the keyboard.
func autoPanOffsetForCursor(
    cursorGuest: CGPoint,
    currentPan: CGSize,
    container: CGSize,
    fbWidth: Int,
    fbHeight: Int,
    zoomScale: CGFloat,
    topInset: CGFloat,
    bottomInset: CGFloat,
    edgeMarginX: CGFloat = 36,
    edgeMarginY: CGFloat = 28
) -> CGSize {
    guard container.width > 0, container.height > 0 else { return currentPan }
    let screen = guestToScreenPoint(
        guest: cursorGuest,
        container: container,
        fbWidth: fbWidth,
        fbHeight: fbHeight,
        zoomScale: zoomScale,
        panOffset: currentPan
    )

    let minX = edgeMarginX
    let maxX = max(minX, container.width - edgeMarginX)
    let minY = topInset + edgeMarginY
    let maxY = max(minY, container.height - bottomInset - edgeMarginY)

    var dx: CGFloat = 0
    var dy: CGFloat = 0

    if screen.x < minX { dx = minX - screen.x }
    else if screen.x > maxX { dx = maxX - screen.x }

    if screen.y < minY { dy = minY - screen.y }
    else if screen.y > maxY { dy = maxY - screen.y }

    let proposed = CGSize(width: currentPan.width + dx, height: currentPan.height + dy)
    return clampedPanOffset(
        proposed,
        container: container,
        fbWidth: fbWidth,
        fbHeight: fbHeight,
        zoomScale: zoomScale,
        topInset: topInset,
        bottomInset: bottomInset
    )
}

/// Chrome Remote Desktop-style touch, trackpad, pinch-to-zoom, pan, long-press drag, 3-finger keyboard/HUD swipes, and edge auto-pan.
struct VNCTouchSurface: UIViewRepresentable {
    let inputMode: DesktopInputMode
    let fbWidth: Int
    let fbHeight: Int
    let dragLockActive: Bool
    let topInset: CGFloat
    let bottomInset: CGFloat
    @Binding var cursorPoint: CGPoint
    @Binding var zoomScale: CGFloat
    @Binding var panOffset: CGSize
    @Binding var isLongPressDragging: Bool
    let onPointerEvent: (UInt16, UInt16, UInt8) -> Void
    let onThreeFingerSwipeUp: () -> Void
    let onThreeFingerSwipeDown: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        context.coordinator.installGestures(on: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: VNCTouchSurface
        private var lastOneFingerPoint: CGPoint = .zero
        private var lastTwoFingerPoint: CGPoint = .zero
        private var pinchStartScale: CGFloat = 1.0
        private var scrollAccumY: CGFloat = 0

        private var singleTap: UITapGestureRecognizer!
        private var doubleTap: UITapGestureRecognizer!
        private var twoFingerTap: UITapGestureRecognizer!
        private var threeFingerTap: UITapGestureRecognizer!
        private var longPress: UILongPressGestureRecognizer!
        private var oneFingerPan: UIPanGestureRecognizer!
        private var twoFingerPan: UIPanGestureRecognizer!
        private var pinch: UIPinchGestureRecognizer!
        private var threeFingerSwipeUp: UISwipeGestureRecognizer!
        private var threeFingerSwipeDown: UISwipeGestureRecognizer!

        init(parent: VNCTouchSurface) {
            self.parent = parent
        }

        func installGestures(on view: UIView) {
            doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.numberOfTouchesRequired = 1
            doubleTap.cancelsTouchesInView = false

            singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
            singleTap.numberOfTapsRequired = 1
            singleTap.numberOfTouchesRequired = 1

            twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
            twoFingerTap.numberOfTapsRequired = 1
            twoFingerTap.numberOfTouchesRequired = 2

            threeFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerTap(_:)))
            threeFingerTap.numberOfTapsRequired = 1
            threeFingerTap.numberOfTouchesRequired = 3

            longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            longPress.minimumPressDuration = 0.45
            longPress.allowableMovement = 12

            oneFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleOneFingerPan(_:)))
            oneFingerPan.minimumNumberOfTouches = 1
            oneFingerPan.maximumNumberOfTouches = 1
            oneFingerPan.delegate = self

            twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
            twoFingerPan.minimumNumberOfTouches = 2
            twoFingerPan.maximumNumberOfTouches = 2
            twoFingerPan.delegate = self

            pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinch.delegate = self

            threeFingerSwipeUp = UISwipeGestureRecognizer(target: self, action: #selector(handleThreeFingerSwipeUp(_:)))
            threeFingerSwipeUp.numberOfTouchesRequired = 3
            threeFingerSwipeUp.direction = .up

            threeFingerSwipeDown = UISwipeGestureRecognizer(target: self, action: #selector(handleThreeFingerSwipeDown(_:)))
            threeFingerSwipeDown.numberOfTouchesRequired = 3
            threeFingerSwipeDown.direction = .down

            singleTap.require(toFail: doubleTap)
            singleTap.require(toFail: oneFingerPan)
            singleTap.require(toFail: longPress)
            twoFingerTap.require(toFail: twoFingerPan)
            twoFingerTap.require(toFail: pinch)
            threeFingerTap.require(toFail: threeFingerSwipeUp)
            threeFingerTap.require(toFail: threeFingerSwipeDown)

            [doubleTap, singleTap, twoFingerTap, threeFingerTap,
             longPress, oneFingerPan, twoFingerPan, pinch,
             threeFingerSwipeUp, threeFingerSwipeDown].forEach { view.addGestureRecognizer($0) }
        }

        // Allow pinch-to-zoom and 2-finger viewport pan simultaneously (exact identity match only)
        nonisolated func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            MainActor.assumeIsolated {
                (gestureRecognizer === pinch && otherGestureRecognizer === twoFingerPan) ||
                (gestureRecognizer === twoFingerPan && otherGestureRecognizer === pinch)
            }
        }

        nonisolated func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated {
                if gestureRecognizer === oneFingerPan {
                    return longPress.state != .began && longPress.state != .changed
                }
                return true
            }
        }

        private func clampCursor(_ pt: CGPoint) -> CGPoint {
            let maxX = CGFloat(max(1, parent.fbWidth - 1))
            let maxY = CGFloat(max(1, parent.fbHeight - 1))
            return CGPoint(
                x: min(max(0, pt.x), maxX),
                y: min(max(0, pt.y), maxY)
            )
        }

        private func mapScreenPointToGuest(_ point: CGPoint, in view: UIView) -> CGPoint {
            let container = view.bounds.size
            let fit = fittedFramebufferRect(container: container, fbWidth: parent.fbWidth, fbHeight: parent.fbHeight)
            guard fit.width > 0, fit.height > 0 else { return parent.cursorPoint }

            let cx = container.width * 0.5
            let cy = container.height * 0.5
            let scale = max(1.0, parent.zoomScale)
            let ux = cx + (point.x - cx - parent.panOffset.width) / scale
            let uy = cy + (point.y - cy - parent.panOffset.height) / scale

            let nx = (ux - fit.minX) / fit.width
            let ny = (uy - fit.minY) / fit.height
            return clampCursor(CGPoint(x: nx * CGFloat(parent.fbWidth), y: ny * CGFloat(parent.fbHeight)))
        }

        private func sendClick(at pt: CGPoint, buttonMask: UInt8) {
            let x = UInt16(pt.x)
            let y = UInt16(pt.y)
            parent.onPointerEvent(x, y, 0)
            parent.onPointerEvent(x, y, buttonMask)
            parent.onPointerEvent(x, y, 0)
        }

        @objc func handleSingleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let view = gr.view else { return }
            let target: CGPoint
            if parent.inputMode == .directTouch {
                target = mapScreenPointToGuest(gr.location(in: view), in: view)
                parent.cursorPoint = target
            } else {
                target = clampCursor(parent.cursorPoint)
            }
            sendClick(at: target, buttonMask: 0x01)
        }

        @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let view = gr.view else { return }
            let target: CGPoint
            if parent.inputMode == .directTouch {
                target = mapScreenPointToGuest(gr.location(in: view), in: view)
                parent.cursorPoint = target
            } else {
                target = clampCursor(parent.cursorPoint)
            }
            sendClick(at: target, buttonMask: 0x01)
            sendClick(at: target, buttonMask: 0x01)
        }

        @objc func handleTwoFingerTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let view = gr.view else { return }
            let target: CGPoint
            if parent.inputMode == .directTouch {
                target = mapScreenPointToGuest(gr.location(in: view), in: view)
                parent.cursorPoint = target
            } else {
                target = clampCursor(parent.cursorPoint)
            }
            sendClick(at: target, buttonMask: 0x04)
        }

        @objc func handleThreeFingerTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let view = gr.view else { return }
            let target: CGPoint
            if parent.inputMode == .directTouch {
                target = mapScreenPointToGuest(gr.location(in: view), in: view)
                parent.cursorPoint = target
            } else {
                target = clampCursor(parent.cursorPoint)
            }
            sendClick(at: target, buttonMask: 0x02)
        }

        @objc func handleThreeFingerSwipeUp(_ gr: UISwipeGestureRecognizer) {
            guard gr.state == .ended else { return }
            parent.onThreeFingerSwipeUp()
        }

        @objc func handleThreeFingerSwipeDown(_ gr: UISwipeGestureRecognizer) {
            guard gr.state == .ended else { return }
            parent.onThreeFingerSwipeDown()
        }

        @objc func handleLongPress(_ gr: UILongPressGestureRecognizer) {
            guard let view = gr.view else { return }
            if parent.inputMode == .directTouch {
                if gr.state == .began {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    let target = mapScreenPointToGuest(gr.location(in: view), in: view)
                    parent.cursorPoint = target
                    sendClick(at: target, buttonMask: 0x04)
                }
            } else {
                // Chrome Remote Desktop Trackpad mode: long-press + drag with gray ring feedback
                let loc = gr.location(in: view)
                switch gr.state {
                case .began:
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    parent.isLongPressDragging = true
                    lastOneFingerPoint = loc
                    let pt = clampCursor(parent.cursorPoint)
                    parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), 0x01)
                case .changed:
                    guard parent.isLongPressDragging else { return }
                    moveTrackpadCursor(to: loc, in: view, buttonMask: 0x01)
                case .ended, .cancelled, .failed:
                    if parent.isLongPressDragging {
                        parent.isLongPressDragging = false
                        let pt = clampCursor(parent.cursorPoint)
                        parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), 0x00)
                    }
                default:
                    break
                }
            }
        }

        private func moveTrackpadCursor(to loc: CGPoint, in view: UIView, buttonMask: UInt8) {
            let dx = loc.x - lastOneFingerPoint.x
            let dy = loc.y - lastOneFingerPoint.y
            lastOneFingerPoint = loc
            let fit = fittedFramebufferRect(container: view.bounds.size, fbWidth: parent.fbWidth, fbHeight: parent.fbHeight)
            let zoomDiv = max(1.0, parent.zoomScale)
            let scaleX = fit.width > 0 ? (CGFloat(parent.fbWidth) / (fit.width * zoomDiv)) * 1.35 : 1.4
            let scaleY = fit.height > 0 ? (CGFloat(parent.fbHeight) / (fit.height * zoomDiv)) * 1.35 : 1.4
            let next = clampCursor(CGPoint(
                x: parent.cursorPoint.x + dx * scaleX,
                y: parent.cursorPoint.y + dy * scaleY
            ))
            parent.cursorPoint = next
            parent.onPointerEvent(UInt16(next.x), UInt16(next.y), buttonMask)

            // Smoothly auto-pan viewport when zoomed in or keyboard is open so cursor never leaves visible area
            if parent.zoomScale > 1.02 || parent.bottomInset > 0 {
                parent.panOffset = autoPanOffsetForCursor(
                    cursorGuest: next,
                    currentPan: parent.panOffset,
                    container: view.bounds.size,
                    fbWidth: parent.fbWidth,
                    fbHeight: parent.fbHeight,
                    zoomScale: parent.zoomScale,
                    topInset: parent.topInset,
                    bottomInset: parent.bottomInset
                )
            }
        }

        @objc func handleOneFingerPan(_ gr: UIPanGestureRecognizer) {
            guard let view = gr.view else { return }
            let loc = gr.location(in: view)

            if parent.inputMode == .trackpad {
                let activeMask: UInt8 = parent.dragLockActive ? 0x01 : 0x00
                switch gr.state {
                case .began:
                    lastOneFingerPoint = loc
                case .changed:
                    moveTrackpadCursor(to: loc, in: view, buttonMask: activeMask)
                case .ended, .cancelled, .failed:
                    if parent.dragLockActive {
                        let pt = clampCursor(parent.cursorPoint)
                        parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), 0x00)
                    }
                default:
                    break
                }
            } else {
                let pt = mapScreenPointToGuest(loc, in: view)
                parent.cursorPoint = pt
                switch gr.state {
                case .began, .changed:
                    parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), 0x01)
                case .ended, .cancelled, .failed:
                    parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), 0x00)
                default:
                    break
                }
            }
        }

        @objc func handlePinch(_ gr: UIPinchGestureRecognizer) {
            guard let view = gr.view else { return }
            switch gr.state {
            case .began:
                pinchStartScale = parent.zoomScale
            case .changed:
                let newScale = min(max(pinchStartScale * gr.scale, 1.0), 4.0)
                parent.zoomScale = newScale
                parent.panOffset = clampedPanOffset(
                    parent.panOffset,
                    container: view.bounds.size,
                    fbWidth: parent.fbWidth,
                    fbHeight: parent.fbHeight,
                    zoomScale: newScale,
                    topInset: parent.topInset,
                    bottomInset: parent.bottomInset
                )
            case .ended, .cancelled:
                if parent.zoomScale < 1.05 {
                    parent.zoomScale = 1.0
                    parent.panOffset = clampedPanOffset(
                        parent.panOffset,
                        container: view.bounds.size,
                        fbWidth: parent.fbWidth,
                        fbHeight: parent.fbHeight,
                        zoomScale: 1.0,
                        topInset: parent.topInset,
                        bottomInset: parent.bottomInset
                    )
                }
            default:
                break
            }
        }

        @objc func handleTwoFingerPan(_ gr: UIPanGestureRecognizer) {
            guard let view = gr.view else { return }
            if parent.zoomScale > 1.05 || parent.bottomInset > 0 {
                // Guard 2 touches to eliminate centroid jump when lifting 1 finger
                guard gr.numberOfTouches == 2 else {
                    lastTwoFingerPoint = gr.location(in: view)
                    return
                }
                let loc = gr.location(in: view)
                switch gr.state {
                case .began:
                    lastTwoFingerPoint = loc
                case .changed:
                    let dx = loc.x - lastTwoFingerPoint.x
                    let dy = loc.y - lastTwoFingerPoint.y
                    lastTwoFingerPoint = loc
                    let proposed = CGSize(
                        width: parent.panOffset.width + dx,
                        height: parent.panOffset.height + dy
                    )
                    parent.panOffset = clampedPanOffset(
                        proposed,
                        container: view.bounds.size,
                        fbWidth: parent.fbWidth,
                        fbHeight: parent.fbHeight,
                        zoomScale: parent.zoomScale,
                        topInset: parent.topInset,
                        bottomInset: parent.bottomInset
                    )
                default:
                    break
                }
            } else {
                sendScrollFromPan(gr)
            }
        }

        private func sendScrollFromPan(_ gr: UIPanGestureRecognizer) {
            guard let view = gr.view else { return }
            let translation = gr.translation(in: view)
            switch gr.state {
            case .began:
                scrollAccumY = 0
            case .changed:
                let delta = translation.y - scrollAccumY
                let step: CGFloat = 18
                if abs(delta) >= step {
                    let pt = clampCursor(parent.cursorPoint)
                    let wheelBit: UInt8 = delta > 0 ? 0x08 : 0x10
                    parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), wheelBit)
                    parent.onPointerEvent(UInt16(pt.x), UInt16(pt.y), 0x00)
                    scrollAccumY = translation.y
                }
            default:
                scrollAccumY = 0
            }
        }
    }
}

/// Hidden UIKeyInput bridge that brings up the native iOS keyboard and forwards typed keys to X11/VNC.
struct SoftKeyboardInputView: UIViewRepresentable {
    @Binding var isActive: Bool
    let onSendKey: (UInt32, Bool) -> Void
    let onTypedText: (String) -> Void
    let onBackspace: () -> Void

    func makeUIView(context: Context) -> KeyInputResponderView {
        let view = KeyInputResponderView()
        view.onSendKey = onSendKey
        view.onTypedText = onTypedText
        view.onBackspace = onBackspace
        view.onResign = {
            Task { @MainActor in
                if isActive { isActive = false }
            }
        }
        return view
    }

    func updateUIView(_ uiView: KeyInputResponderView, context: Context) {
        uiView.onSendKey = onSendKey
        uiView.onTypedText = onTypedText
        uiView.onBackspace = onBackspace
        if isActive && !uiView.isFirstResponder {
            uiView.becomeFirstResponder()
        } else if !isActive && uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }
}

final class KeyInputResponderView: UIView, UIKeyInput {
    var onSendKey: ((UInt32, Bool) -> Void)?
    var onTypedText: ((String) -> Void)?
    var onBackspace: (() -> Void)?
    var onResign: (() -> Void)?

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark

    override var canBecomeFirstResponder: Bool { true }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        onResign?()
        return result
    }

    var hasText: Bool { true }

    func insertText(_ text: String) {
        onTypedText?(text)
        for scalar in text.unicodeScalars {
            let sym: UInt32
            switch scalar.value {
            case 0x0A, 0x0D:
                sym = X11Keysym.returnKey
            case 0x09:
                sym = X11Keysym.tab
            case 0x20...0x7E:
                sym = scalar.value
            default:
                sym = 0x01000000 | scalar.value
            }
            onSendKey?(sym, true)
            onSendKey?(sym, false)
        }
    }

    func deleteBackward() {
        onBackspace?()
        onSendKey?(X11Keysym.backspace, true)
        onSendKey?(X11Keysym.backspace, false)
    }
}
