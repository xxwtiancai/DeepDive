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
  let frame = try await Desktop.capture(target)
  try expect(frame.image.width > 100 && !frame.jpeg.isEmpty, "blank frame")
  try expect(
    frame.text.contains("Inbox") || frame.text.contains("Reminders"),
    "failed to recognize fixture heading")
  print(
    "ScreenCaptureKit → Vision: \(frame.image.width) × \(frame.image.height), \(frame.jpeg.count) JPEG bytes, \(frame.marks.count) labels"
  )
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
