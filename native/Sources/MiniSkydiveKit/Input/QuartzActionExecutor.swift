// MiniSkydive 5af5911, Apache-2.0. See third_party/MiniSkydive/LICENSE.
// Modified for DeepDive: scoped native integration.
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// Parsed representation of a wire GUI action sent over `/v1/session`.
public enum WireGUIAction: Equatable, Sendable {
    case move(x: Double, y: Double)
    case click(x: Double, y: Double, button: String, clicks: Int)
    case drag(x1: Double, y1: Double, x2: Double, y2: Double)
    case scroll(x: Double, y: Double, dx: Int32, dy: Int32)
    case typeText(String)
    case press(keys: [String])
    case wait(milliseconds: Int)
    case done(String)
}

/// Clean-room native macOS Quartz (CGEvent) executor with Retina display coordinate mapping.
public final class QuartzActionExecutor: @unchecked Sendable {
    private static let keycodeMap: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50,
        "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "home": 115, "pageup": 116, "page_up": 116, "forwarddelete": 117, "del": 117,
        "end": 119, "pagedown": 121, "page_down": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]

    public init() {}

    /// Map frame-space coordinates `(x, y)` in `frameSize` to macOS logical display coordinates.
    public static func mapToDisplayPoint(
        x: Double,
        y: Double,
        frameSize: CGSize,
        displayBounds: CGRect
    ) -> CGPoint {
        guard frameSize.width > 0, frameSize.height > 0 else {
            return CGPoint(
                x: displayBounds.origin.x + min(max(0, x), displayBounds.width),
                y: displayBounds.origin.y + min(max(0, y), displayBounds.height)
            )
        }
        let nx = min(max(0.0, x / Double(frameSize.width)), 1.0)
        let ny = min(max(0.0, y / Double(frameSize.height)), 1.0)
        return CGPoint(
            x: displayBounds.origin.x + nx * Double(displayBounds.width),
            y: displayBounds.origin.y + ny * Double(displayBounds.height)
        )
    }

    // DeepDive: called synchronously after the native scope, cancellation and focus gates.
    @MainActor public func performQuartz(action: WireGUIAction, frameSize: CGSize, bounds: CGRect) -> String? {
        guard AXIsProcessTrusted() else { return "accessibility_not_granted" }
        switch action {
        case .move(let x, let y):
            let pt = Self.mapToDisplayPoint(x: x, y: y, frameSize: frameSize, displayBounds: bounds)
            postMouse(.mouseMoved, at: pt, button: .left)
            return nil

        case .click(let x, let y, let btn, let clicks):
            let pt = Self.mapToDisplayPoint(x: x, y: y, frameSize: frameSize, displayBounds: bounds)
            postMouse(.mouseMoved, at: pt, button: .left)
            usleep(12_000)
            let (downType, upType, cgBtn): (CGEventType, CGEventType, CGMouseButton) = {
                switch btn {
                case "right": return (.rightMouseDown, .rightMouseUp, .right)
                case "middle": return (.otherMouseDown, .otherMouseUp, .center)
                default: return (.leftMouseDown, .leftMouseUp, .left)
                }
            }()
            for clickIndex in 1...max(1, clicks) {
                postMouse(downType, at: pt, button: cgBtn, clickState: Int64(clickIndex))
                usleep(22_000)
                postMouse(upType, at: pt, button: cgBtn, clickState: Int64(clickIndex))
                if clickIndex < clicks { usleep(45_000) }
            }
            return nil

        case .drag:
            return "use_interruptible_drag"

        case .scroll(let x, let y, let dx, let dy):
            let pt = Self.mapToDisplayPoint(x: x, y: y, frameSize: frameSize, displayBounds: bounds)
            postMouse(.mouseMoved, at: pt, button: .left)
            usleep(10_000)
            if let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) {
                ev.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
                ev.post(tap: .cghidEventTap)
            }
            return nil

        case .typeText:
            return "use_scoped_ax_fill"
        case .press(let keys):
            var flags: CGEventFlags = []
            var mainKey: String?
            for k in keys {
                switch k {
                case "cmd", "command", "meta", "super": flags.insert(.maskCommand)
                case "ctrl", "control": flags.insert(.maskControl)
                case "alt", "opt", "option": flags.insert(.maskAlternate)
                case "shift": flags.insert(.maskShift)
                default: mainKey = k
                }
            }
            guard let keyName = mainKey, let code = Self.keycodeMap[keyName] else {
                return "unknown_key: \(keys.joined(separator: "+"))"
            }
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) {
                down.flags = flags
                up.flags = flags
                down.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
                up.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
                down.post(tap: .cghidEventTap)
                usleep(20_000)
                up.post(tap: .cghidEventTap)
            }
            return nil

        case .wait, .done:
            return nil
        }
    }

    private func postMouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, clickState: Int64 = 1) {
        guard let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else {
            return
        }
        ev.setIntegerValueField(.eventSourceUserData, value: MiniSkydiveConstants.syntheticEventTag)
        if clickState > 1 {
            ev.setIntegerValueField(.mouseEventClickState, value: clickState)
        }
        ev.post(tap: .cghidEventTap)
    }

}
