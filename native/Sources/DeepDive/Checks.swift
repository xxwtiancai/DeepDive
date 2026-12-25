import AppKit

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
  try expect(mapped.x == 625 && mapped.y == 650, "selection coordinate conversion")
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
