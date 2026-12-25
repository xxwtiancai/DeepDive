#if DEBUG
  import AppKit
  import FreefallKit

  // This target has one AppKit field in an unpresented window. Only its parent
  // uses its PID, never a supplied process or the user's frontmost app.
  @MainActor func serveTestField() async throws {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 110),
      styleMask: .titled, backing: .buffered, defer: false)
    let control = NSTextField(frame: NSRect(x: 10, y: 28, width: 300, height: 32))
    control.setAccessibilityIdentifier("DeepDiveOwnedField")
    window.contentView?.addSubview(control)
    NSApp.setAccessibilityWindows([window])
    NSApp.setAccessibilityFocusedWindow(window)
    defer { window.orderOut(nil) }
    for _ in 0..<200 {
      if window.isVisible { throw Issue("Test window unexpectedly visible") }
      try await Task.sleep(for: .milliseconds(100))
    }
  }

  @MainActor func checkNativeField(sample: Data? = nil) async throws {
    guard AXIsProcessTrusted() else { throw Issue("AX unavailable for test runner") }
    let child = Process()
    child.executableURL = Bundle.main.executableURL
    child.arguments = ["--check", "--owned-field-target"]
    try child.run()
    defer { if child.isRunning { child.terminate() } }
    let app = AXNode.application(pid: child.processIdentifier)
    for _ in 0..<60 {
      try await Task.sleep(for: .milliseconds(100))
      guard child.isRunning else { throw Issue("Test target exited") }
      let fields = app.windows.flatMap { $0.children }.filter {
        $0.identifier == "DeepDiveOwnedField"
      }
      guard let field = fields.first, fields.count == 1, field.pid == child.processIdentifier else {
        continue
      }
      guard let running = NSRunningApplication(processIdentifier: child.processIdentifier) else {
        throw Issue("missing field process")
      }
      let s = Session(dictation: Dictation(hasInput: { false }))
      defer { s.stop() }
      s.remember = false
      s.target = Target(running)
      s.endpoint = "http://127.0.0.1/chat"
      s.model = "offline"
      s.capture = { _, _, _ in throw Issue("unexpected capture") }
      // Only substitute focus discovery. The hidden window cannot be frontmost.
      s.prepareEntry = { target, text in try LocalEntry.bind(target, text) { field } }
      var focused = field
      let pending = try LocalEntry.bind(Target(running), "不会写入") { focused }
      focused = app
      guard (try? await pending.write()) == nil, field.value == "" else {
        throw Issue("Changed focus accepted")
      }
      if let sample {
        s.dictation.fixturePCM = sample
        s.voice()
      } else {
        s.start("在输入框里，帮我输入着，你好。", spoken: true)
      }
      for _ in 0..<700 where s.phase == .busy || s.phase == .idle {
        try await Task.sleep(for: .milliseconds(20))
      }
      guard s.phase == .result, field.value == "你好", s.mode == .local, s.actions == 1
      else {
        throw Issue(
          "Field route or readback failed: \(s.phase) listening=\(s.listening) ready=\(s.dictation.ready) decoding=\(s.decoding) "
            + s.status)
      }
      s.start("哦，在输入框输入你好。", spoken: true)
      for _ in 0..<50 where s.phase == .busy { try await Task.sleep(for: .milliseconds(20)) }
      guard s.phase == .problem, field.value == "你好", s.status.contains("非空") else {
        throw Issue("overwrite guard")
      }
      if sample != nil { print("Speech to AX without screen sharing passed") }
      print("Owned AppKit field: AX write, readback and overwrite prevention passed")
      return
    }
    throw Issue("No owned AX field in test target")
  }
#endif
