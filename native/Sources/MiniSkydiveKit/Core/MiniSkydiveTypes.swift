// MiniSkydive 5af5911, Apache-2.0. See third_party/MiniSkydive/LICENSE.
// Modified for DeepDive: scoped native integration.
import AppKit
import Foundation
import SwiftUI

/// Core identifiers and defaults shared across MiniSkydiveKit and MiniSkydiveApp.
public enum MiniSkydiveConstants {
    public static let appName = "MiniSkydive"
    public static let clientName = "MiniSkydive.app/1.0"
    public static let defaultBrainWSURL = "ws://127.0.0.1:8790/v1/session"
    public static let defaultBrainHTTPURL = "http://127.0.0.1:8790"
    /// Tag attached to `kCGEventSourceUserData` on every synthetic input event so our global
    /// keyboard monitor distinguishes agent actions from physical user input.
    public static let syntheticEventTag: Int64 = 0x44454550
    public static let escapeKeyCode: UInt16 = 53
}

/// Kept as concise alias for Metal ink shortcut monitor.
enum Keys {
    static let escapeKeyCode: UInt16 = MiniSkydiveConstants.escapeKeyCode
}

/// Kept as concise alias for Metal ink shortcut monitor.
enum MiniSkydive {
    static let eventTag: Int64 = MiniSkydiveConstants.syntheticEventTag
}

// MARK: - Connection & Agent Phase

public enum InkToolKind: String, CaseIterable, Equatable, Sendable {
    case pen
    case marker
}

public enum InkPalette {
    public static let names: [String] = [
        "coral", "amber", "sky", "mint", "violet", "white", "ink",
    ]

    public static func color(_ rawName: String?) -> NSColor {
        let name = (rawName ?? "coral").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.first == "#", name.count == 7, let hex = UInt32(name.dropFirst(), radix: 16) {
            return NSColor(hex: hex)
        }
        switch name {
        case "coral": return NSColor(hex: 0xFF685C)
        case "amber", "yellow", "gold": return NSColor(hex: 0xFFD451)
        case "sky", "blue", "cyan", "teal": return NSColor(hex: 0x45B8FF)
        case "mint", "green", "emerald", "lime": return NSColor(hex: 0x43DCA4)
        case "violet", "purple", "indigo": return NSColor(hex: 0xAC8BFF)
        case "white", "cream": return .white
        case "ink", "black", "navy": return NSColor(hex: 0x162235)
        case "gray", "grey", "silver": return NSColor(hex: 0x94A3B8)
        case "red", "crimson", "maroon": return NSColor(hex: 0xFF4149)
        case "pink", "rose", "magenta": return NSColor(hex: 0xFF78AE)
        case "orange", "peach": return NSColor(hex: 0xFF923F)
        case "brown", "chocolate", "tan", "beige": return NSColor(hex: 0xA16207)
        default: return NSColor(hex: 0xFF685C)
        }
    }

    public static func swiftUIColor(_ rawName: String?) -> Color {
        Color(nsColor: color(rawName))
    }
}

public extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

// MARK: - Wire Payloads

public struct InkDrawInstruction: Equatable, Sendable {
    public let shape: String
    public let color: String?
    public let ttlMs: Int?
    public let text: String?
    public let points: [[Double]]
    public let normPoints: [[Double]]
    public let frameWidth: Double
    public let frameHeight: Double
    public let width: Double?
    public let x: Double?
    public let y: Double?
    public let nx: Double?
    public let ny: Double?
    public let bg: Bool

    public init(
        shape: String,
        color: String? = nil,
        ttlMs: Int? = nil,
        text: String? = nil,
        points: [[Double]] = [],
        normPoints: [[Double]] = [],
        frameWidth: Double = 0,
        frameHeight: Double = 0,
        width: Double? = nil,
        x: Double? = nil,
        y: Double? = nil,
        nx: Double? = nil,
        ny: Double? = nil,
        bg: Bool = true
    ) {
        self.shape = shape
        self.color = color
        self.ttlMs = ttlMs
        self.text = text
        self.points = points
        self.normPoints = normPoints
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.width = width
        self.x = x
        self.y = y
        self.nx = nx
        self.ny = ny
        self.bg = bg
    }
}
