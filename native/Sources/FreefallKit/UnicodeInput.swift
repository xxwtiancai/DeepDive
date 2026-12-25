// Adapted from Freefall act/events.py and act/quartz.py (MIT).
import CoreGraphics
import Foundation

public enum UnicodeInput {
    /// Respect Quartz's UTF-16 limit without breaking a grapheme cluster.
    public static func chunks(_ text: String) -> [String]? {
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control }),
              text.rangeOfCharacter(from: .newlines) == nil else { return nil }
        var result: [String] = []
        var current = ""
        for character in text {
            let size = String(character).utf16.count
            guard size <= 20 else { return nil }
            if current.utf16.count + size > 20 {
                result.append(current)
                current = ""
            }
            current.append(character)
        }
        result.append(current)
        return result
    }

    /// Address the selected process, never the global keyboard stream.
    public static func post(_ chunk: String, to pid: pid_t, tag: Int64) -> Bool {
        guard pid > 0, chunks(chunk) == [chunk],
              let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return false }
        let units = Array(chunk.utf16)
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            event.postToPid(pid)
        }
        return true
    }
}
