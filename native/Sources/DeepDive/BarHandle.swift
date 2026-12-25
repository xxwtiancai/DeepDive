import SwiftUI

/// The mark doubles as a grab area, even when another app is key.
/// Track in screen coordinates so a moving window cannot feed back into the drag.
struct BarHandle: NSViewRepresentable {
  let click: () -> Void

  final class Handle: NSView {
    var click: () -> Void = {}
    private var start: NSPoint?
    private var origin = NSPoint.zero
    private var moved = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
      guard let window else { return }
      start = window.convertPoint(toScreen: event.locationInWindow)
      origin = window.frame.origin
      moved = false
    }

    override func mouseDragged(with event: NSEvent) {
      guard let start, let bar = window as? Floater else { return }
      let point = bar.convertPoint(toScreen: event.locationInWindow)
      let dx = point.x - start.x
      let dy = point.y - start.y
      guard moved || hypot(dx, dy) >= 3 else { return }
      moved = true
      NSCursor.closedHand.set()
      let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? bar.screen
      bar.place(at: NSPoint(x: origin.x + dx, y: origin.y + dy), on: screen)
    }

    override func mouseUp(with event: NSEvent) {
      guard start != nil else { return }
      start = nil
      if moved {
        moved = false
        (window as? Floater)?.rememberPosition()
        window?.invalidateCursorRects(for: self)
      } else if bounds.contains(convert(event.locationInWindow, from: nil)) {
        click()
      }
    }
  }

  func makeNSView(context: Context) -> Handle { Handle() }
  func updateNSView(_ view: Handle, context: Context) { view.click = click }
}
