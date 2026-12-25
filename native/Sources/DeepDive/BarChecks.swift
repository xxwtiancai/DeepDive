#if DEBUG
  import AppKit

  /// Send events to our own test window. Never post global input or change user settings.
  @MainActor func checkFloatingBar() async throws {
    let suite = "DeepDive.bar-test." + UUID().uuidString
    guard let store = UserDefaults(suiteName: suite) else {
      throw Issue("Test defaults unavailable")
    }
    defer { store.removePersistentDomain(forName: suite) }
    let app = DesktopApp(session: Session(dictation: Dictation(hasInput: { false })))
    app.s.remember = false
    app.configurePanel(defaults: store)
    let bar = app.panel
    defer { bar.orderOut(nil) }
    func settle() async throws {
      try await Task.sleep(for: .milliseconds(260))
      app.fit()
      bar.displayIfNeeded()
    }
    func pointer(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws {
      guard
        let event = NSEvent.mouseEvent(
          with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bar.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        )
      else { throw Issue("Cannot create test input") }
      bar.sendEvent(event)
    }
    app.show(false)
    try await settle()
    // The real mic button, with no hardware or permission request. The
    // warning must leave the field usable and the next click must work.
    for _ in 0..<2 {
      try pointer(.leftMouseDown, 439, 29)
      try pointer(.leftMouseUp, 439, 29)
      try await settle()
      guard app.s.phase == .problem, app.s.status == Dictation.noInput,
        !app.s.listening, bar.isVisible, bar.frame.height > 58
      else { throw Issue("Missing microphone did not produce a recoverable warning") }
      try pointer(.leftMouseDown, 300, 91)
      try pointer(.leftMouseUp, 300, 91)
      try await settle()
      guard app.s.phase == .idle && bar.isVisible else { throw Issue("Cannot return to typing") }
    }
    print("Dictation click, missing device, return to typing and retry passed")
    let initial = bar.frame.origin
    try pointer(.leftMouseDown, 19, 29)
    try pointer(.leftMouseDragged, 59, 89)
    try pointer(.leftMouseUp, 19, 29)
    try await settle()
    let at = bar.frame.origin
    guard at.x == initial.x + 40, at.y == initial.y + 60, app.s.phase == .idle else {
      throw Issue("Handle failed to drag without clicking: \(initial) -> \(at)")
    }
    bar.setFrameOrigin(initial)
    bar.restorePosition()
    guard bar.frame.origin == at else { throw Issue("Position did not persist") }
    try pointer(.leftMouseDown, 43, 29)
    try pointer(.leftMouseUp, 43, 29)
    try await settle()
    guard app.s.phase == .home, bar.frame.height > 100 else { throw Issue("Logo failed to expand") }
    try pointer(.leftMouseDown, 403, bar.frame.height - 29)
    try pointer(.leftMouseUp, 403, bar.frame.height - 29)
    try await settle()
    guard !bar.isVisible else { throw Issue("Expanded hide button failed") }
    app.toggle()
    try await settle()
    guard bar.isVisible, bar.frame.origin == at else {
      throw Issue("Failed to show at last position")
    }
    app.s.phase = .idle
    try await settle()
    try pointer(.leftMouseDown, 313, 29)
    try pointer(.leftMouseUp, 313, 29)
    try await settle()
    guard !bar.isVisible else { throw Issue("Compact hide button failed") }
    app.s.draft = "Keep this draft"
    app.s.phase = .busy
    app.show(false)
    bar.resignKey()
    app.toggle()
    guard !bar.isVisible, app.s.phase == .paused, app.s.draft == "Keep this draft" else {
      throw Issue("Non-key hide lost task or draft")
    }
    app.s.stop()
    app.show(false)
    try await settle()
    guard let area = bar.screen?.visibleFrame else { throw Issue("No screen") }
    bar.place(at: NSPoint(x: area.maxX, y: area.maxY), on: bar.screen)
    bar.rememberPosition()
    let top = bar.frame.origin
    app.s.phase = .home
    try await settle()
    guard area.contains(bar.frame) else { throw Issue("Expanded offscreen") }
    app.s.phase = .idle
    try await settle()
    guard bar.frame.origin == top else { throw Issue("Expansion moved saved position") }
    print("Bar drag, click, hide, resume and screen bounds passed")
  }
#endif
