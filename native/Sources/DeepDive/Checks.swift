import AVFoundation
import AppKit
import SwiftUI

@MainActor func diagnostics() async {
  do {
    try await runDiagnostics()
    print("DeepDive checks passed")
    exit(0)
  } catch {
    fputs("Failed: \(error.localizedDescription)\n", stderr)
    exit(1)
  }
}

@MainActor private func runDiagnostics() async throws {
  func expect(_ pass: Bool, _ message: String) throws {
    if !pass { throw Issue(message) }
  }
  for input in ["", "12", "9+1;exit", "1++2", "1/2\n3", "1+3=4", "-1*2", "2 x 3", "1+2."] {
    try expect((try? Keypad(input)) == nil, "unsafe arithmetic input")
  }
  let arithmetic = try Keypad("12 × 3 + 1.5=")
  try expect(arithmetic.expression == "12*3+1.5", "invalid keypad normalization")
  if CommandLine.arguments.contains("--check-keypad"),
    let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.calculator")
      .first
  {
    let shot = try await Desktop.capture(Target(app), recognize: false)
    let layout = try Keypad.layout(shot)
    print("keys", layout.keys.count, "ready", layout.display == "0")
    try expect(layout.keys.count == Keypad.buttons.count, "incomplete keypad")
    return
  }
  if CommandLine.arguments.contains("--courier-fixture") {
    try await checkCourier()
    return
  }
  if let i = CommandLine.arguments.firstIndex(of: "--live-courier"),
    CommandLine.arguments.indices.contains(i + 1), let seed = UInt64(CommandLine.arguments[i + 1])
  {
    try await runCourier(seed: seed)
    return
  }
  if CommandLine.arguments.contains("--setup") {
    let s = Session()
    let configured =
      s.endpoint == "https://api.deepseek.com/chat/completions" && s.model == "deepseek-flash"
    print(
      "DeepSeek:", configured, "same review model:", s.reviewModel.isEmpty, "steps:", s.stepLimit)
    print("Qwen + Silero:", s.dictation.useLocal)
    print(
      "Screen capture:", CGPreflightScreenCaptureAccess(), "AX:", AXIsProcessTrusted(),
      "mic authorized:", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
    return
  }
  if let index = CommandLine.arguments.firstIndex(of: "--voice-fixture") {
    // Repository speech fixtures only. This path never requests microphone or model credentials.
    guard LocalSpeech.available, CommandLine.arguments.indices.contains(index + 1) else {
      throw Issue("voice pack or fixture not found")
    }
    let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1])
    let data = try Data(contentsOf: folder.appendingPathComponent("clips.json"))
    let clips = try JSONDecoder().decode([[String: String]].self, from: data)
    let session = Session()
    session.remember = false
    let voice = session.dictation.local
    defer { voice.unload() }
    let context = CGContext(
      data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    let frame = Shot(
      target: Target(.current), window: 0, rect: CGRect(x: 0, y: 0, width: 4, height: 4),
      image: context.makeImage()!, jpeg: Data(), marks: [])
    func normalized(_ text: String) -> String {
      text.components(
        separatedBy: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
      ).joined()
    }
    for clip in clips {
      guard let encoded = clip["pcm"], let sample = Data(base64Encoded: encoded),
        let expected = clip["text"]
      else { throw Issue("fixture format") }
      session.handsFree = true
      session.phase = .busy
      session.pilot = Pilot(
        session: session, service: try Service("http://127.0.0.1/chat", "offline"), first: frame)
      var answer: String?
      var fault: String?
      var pausedBeforeDecode = false
      try voice.begin(
        rate: 24000, speech: { session.interruptForSpeech() },
        decoding: {
          pausedBeforeDecode = session.phase == .paused && session.pilot == nil
        },
        result: {
          answer = $0
          fault = $1
        })
      for offset in stride(from: 0, to: sample.count, by: 4096) {
        voice.submit(sample.subdata(in: offset..<min(sample.count, offset + 4096)))
      }
      voice.end()
      for _ in 0..<1500 {
        if answer != nil || fault != nil { break }
        try await Task.sleep(for: .milliseconds(20))
      }
      try expect(fault == nil && answer != nil, fault ?? "voice timeout")
      try expect(pausedBeforeDecode == !expected.isEmpty, "voice interrupt timing")
      try expect(normalized(answer!) == normalized(expected), "unexpected transcription")
      print("Voice fixture:", clip["name"] ?? "sample", "passed")
      session.stop()
    }
    return
  }
  if CommandLine.arguments.contains("--pointer-fixture") {
    // Two owned panels only. No capture, keychain access or synthesized input.
    guard let screen = NSScreen.screens.first else { throw Issue("no screen") }
    let area = screen.visibleFrame
    let box = CGRect(x: area.midX, y: area.minY + area.height / 4, width: 96, height: 64)
    func panel() -> NSPanel {
      let p = NSPanel(
        contentRect: box, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
        defer: false)
      p.hidesOnDeactivate = false
      p.level = .floating
      p.orderFrontRegardless()
      return p
    }
    let base = panel()
    let cover = panel()
    defer {
      cover.orderOut(nil)
      base.orderOut(nil)
    }
    let point = CGPoint(x: box.midX, y: screen.frame.maxY - box.midY)
    let target = CGWindowID(base.windowNumber)
    for passThrough in [false, true, false] {
      cover.ignoresMouseEvents = passThrough
      try await Task.sleep(for: .milliseconds(100))
      try expect(Desktop.receivesPointer(target, at: point) == passThrough, "incorrect hit test")
      let receiver = passThrough ? target : CGWindowID(cover.windowNumber)
      try expect(Desktop.receivesPointer(receiver, at: point), "unexpected recipient")
    }
    return
  }
  for value in [
    #"{"action":"run","message":"arbitrary"}"#,
    #"{"action":"click","message":"test","x":1000,"y":22}"#,
    #"{"action":"fill","message":"test","text":""}"#,
  ] {
    try expect((try? Decision.parse(Data(value.utf8))) == nil, "Unsafe step accepted")
  }
  try expect((try? Service("http://remote.invalid/chat", "test")) == nil, "plain HTTP origin")
  try expect((try? Service("https://a:b@remote.invalid/chat", "test")) == nil, "inline credentials")
  for (verb, args) in [
    ("open_app", ["text": "unselected"] as Packet),
    ("click", ["x": 1000, "y": 0]),
    ("hotkey", ["keys": ["cmd", "q"]]),
    ("drag", ["x1": 0, "y1": 0, "x2": -1, "y2": 5]),
    ("scroll", ["x": 1, "y": 2, "dx": 0, "dy": 9000]),
    ("shell", [:]),
  ] {
    try expect((try? LiveAction(verb, args, apps: [])) == nil, "invalid action accepted")
  }
  let layout = Session()
  layout.mode = .pilot
  layout.goal = String(repeating: "多行任务", count: 60)
  layout.status = String(repeating: "很长的结果\n", count: 100)
  layout.milestones = layout.status
  var homeSize: NSSize?
  for phase in [Phase.home, .consent, .busy, .review, .verify, .result, .paused, .problem] {
    layout.phase = phase
    layout.decision = phase == .review ? Decision(action: "fill", text: layout.status) : nil
    let view = NSHostingView(rootView: Island(s: layout))
    let size = view.fittingSize
    if phase == .home { homeSize = size }
    try expect(
      size == homeSize && size.width == 468 && size.height < 300,
      "continuous panel resized during \(phase) to \(size)")
  }
  let resumed = Session()
  resumed.remember = false
  let checkpoint = Record(
    goal: "Inspect", app: "fixture", status: "已暂停", trail: ["step"], summary: "pending",
    continuous: true)
  resumed.restore(checkpoint)
  try expect(
    resumed.phase == .paused && resumed.pilot == nil && resumed.goal == checkpoint.goal
      && resumed.trail == checkpoint.trail && resumed.milestones == "pending", "manual checkpoint")
  resumed.stop()
  var uncertain = checkpoint
  uncertain.status = "需核对"
  resumed.restore(uncertain)
  try expect(resumed.phase == .idle, "unknown write resumed")
  let choice = try Decision.parse(
    Data(#"{"action":"guide","message":"read","x":250,"y":800}"#.utf8))
  try expect(choice.action == "guide", "decision decoding")
  let s = Session()
  s.remember = false
  s.target = Target(.current)
  s.start("提取文字")
  s.stop()
  try await Task.sleep(for: .milliseconds(250))
  try expect(s.phase == .idle && s.shot == nil, "late observation after stop")
  guard let index = CommandLine.arguments.firstIndex(of: "--fixture"),
    CommandLine.arguments.indices.contains(index + 2),
    let pid = Int32(CommandLine.arguments[index + 1]),
    let app = NSRunningApplication(processIdentifier: pid),
    app.executableURL?.lastPathComponent == "DeepDiveHost"
  else { return }
  let url = CommandLine.arguments[index + 2]
  guard url.hasPrefix("http://127.0.0.1:") else { throw Issue("localhost only") }
  let target = Target(app)
  let pilotTest = CommandLine.arguments.contains("--pilot-test")
  if pilotTest {
    try await Task.sleep(for: .milliseconds(950))
  }
  let frame = try await Desktop.capture(target, recognize: !pilotTest)
  try expect(frame.image.width > 100 && !frame.jpeg.isEmpty, "blank frame")
  try expect(
    pilotTest || frame.text.contains("Inbox") || frame.text.contains("Reminders"),
    "failed to recognize fixture heading")
  print(
    "ScreenCaptureKit: \(frame.image.width) × \(frame.image.height), \(frame.jpeg.count) JPEG bytes, \(frame.marks.count) labels"
  )
  #if DEBUG
    if CommandLine.arguments.contains("--pilot-test") {
      guard let endpoint = URL(string: url), endpoint.host == "127.0.0.1",
        CommandLine.arguments.indices.contains(index + 3)
      else { throw Issue("fixture target") }
      guard let otherPID = Int32(CommandLine.arguments[index + 3]),
        let other = NSRunningApplication(processIdentifier: otherPID),
        other.executableURL?.lastPathComponent == "DeepDiveTarget"
      else { throw Issue("secondary fixture") }
      let second = Target(other)
      print(
        "Pilot scopes:", target.name, second.name, other.activationPolicy.rawValue, other.isActive,
        other.isHidden)
      s.additional = [second]
      s.stepLimit = 30
      s.allowNavigation = false
      s.target = target
      s.mode = .pilot
      s.goal = "Advance through all pages in Inbox."
      s.reviewModel = "review"
      let job = Pilot(session: s, service: try Service(url, "fast"), first: frame)
      s.pilot = job
      s.phase = .busy
      job.fixtureDispatch = { action, shot in
        guard action.verb == "click", action.x == 812, action.y == 925, shot.window == frame.window
        else { throw Issue("unexpected click") }
        let (_, response) = try await URLSession.shared.data(
          from: endpoint.deletingLastPathComponent().appendingPathComponent("next"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
          throw Issue("host dispatch")
        }
      }
      try await job.start(frame)
      for _ in 0..<750 {
        if s.phase == .review && !s.allowNavigation {
          try expect(s.trail.isEmpty && s.shot != nil, "approval before dispatch")
          s.allowNavigation = true
          s.next()
        } else if s.phase != .busy {
          break
        }
        try await Task.sleep(for: .milliseconds(100))
      }
      print(
        "Pilot:", s.phase, s.status, s.trail.count, "actions", s.reviews, "reviews", s.liveFrames,
        "frames", s.trail.last ?? "", s.milestones)
      try expect(
        s.phase == .verify && s.target?.pid == otherPID && s.trail.count == 14 && s.reviews >= 2
          && !s.milestones.isEmpty,
        "incomplete run")
      s.stop()
      s.target = target
      let delayed = Pilot(session: s, service: try Service(url, "fast"), first: frame)
      delayed.fixtureDispatch = job.fixtureDispatch
      s.pilot = delayed
      s.phase = .busy
      try await delayed.start(frame)
      for _ in 0..<60 {
        if s.turn > 0 { break }
        try await Task.sleep(for: .milliseconds(50))
      }
      try await Task.sleep(for: .milliseconds(150))
      s.takeover()
      try await Task.sleep(for: .seconds(1))
      try expect(
        s.phase == .paused && s.trail.isEmpty && !delayed.engine.process.isRunning,
        "late action after pause")
      return
    }
  #endif
  let at = try frame.region(500, 500)
  try expect(at.midX == frame.rect.midX && at.midY == frame.rect.midY, "bad point transform")
  let scope = try Viewport(frame, selection: CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.5))
  let mapped = try scope.convert(choice)
  // Crops use whole pixels inside the selection, including on odd-sized displays.
  let w = CGFloat(frame.image.width)
  let h = CGFloat(frame.image.height)
  let expectedX = (ceil(w / 2) * 750 + w * 250) / w
  let expectedY = (ceil(h / 4) * 200 + floor(3 * h / 4) * 800) / h
  try expect(
    mapped.x == Int(expectedX.rounded()) && mapped.y == Int(expectedY.rounded()),
    "selection coordinate conversion")
  try expect(scope.jpeg.count < frame.jpeg.count, "unexpected crop size")
  try expect((try? scope.convert(Decision(action: "down"))) == nil, "scroll outside selection")
  let svc = try Service(url, "fixture")
  let guide = try await svc.propose(goal: "test", trail: [], image: frame.jpeg, guidance: true)
  try expect(guide.action == "guide", "guide proposal")
  guard
    (try? await svc.propose(goal: "wrong mode", trail: [], image: frame.jpeg, guidance: true))
      == nil
  else {
    throw Issue("guide accepted input action")
  }
  s.target = target
  s.mode = .act
  s.endpoint = url
  s.model = "fixture"
  s.start("stop test")
  for _ in 0..<100 where s.phase == .busy { try await Task.sleep(for: .milliseconds(50)) }
  try expect(s.phase == .consent, "no sharing consent: \(s.status)")
  s.approveShare()
  try await Task.sleep(for: .milliseconds(160))
  s.stop()
  try await Task.sleep(for: .milliseconds(950))
  try expect(s.phase == .idle && s.decision == nil, "late response after cancellation")
  s.mode = .local
  s.start("等待 " + (frame.text.contains("Inbox") ? "Inbox" : "Reminders"))
  for _ in 0..<100 where s.phase == .busy { try await Task.sleep(for: .milliseconds(50)) }
  try expect(s.phase == .result && !s.watching, "local watcher")
}
