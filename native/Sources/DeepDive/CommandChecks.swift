import AppKit

/// Press the actual SwiftUI button in an unpresented panel. No global events.
@MainActor private func pressComposer(_ session: Session) async throws {
  let app = DesktopApp(session: session)
  let showLibrary = session.showLibrary
  app.configurePanel(defaults: nil)
  session.showLibrary = showLibrary
  defer {
    session.layout = {}
    session.point = { _ in }
  }
  let bar = app.panel
  bar.alphaValue = 0
  app.fit()
  app.host.layoutSubtreeIfNeeded()
  bar.display()
  try await Task.sleep(for: .milliseconds(100))
  if let bitmap = app.host.bitmapImageRepForCachingDisplay(in: app.host.bounds) {
    app.host.cacheDisplay(in: app.host.bounds, to: bitmap)
  }
  let pt = NSPoint(x: 439, y: 29)
  for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
    guard
      let event = NSEvent.mouseEvent(
        with: type, location: pt, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bar.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
    else { throw Issue("Local event") }
    if type == .leftMouseDown {
      app.host.mouseDown(with: event)
    } else {
      app.host.mouseUp(with: event)
    }
  }
  try await Task.sleep(for: .milliseconds(50))
  guard !app.panel.isVisible else { throw Issue("Hidden panel became visible") }
  if session.phase == .result || session.phase == .problem {
    app.fit()
    guard bar.frame.height > 58 else { throw Issue("Result did not expand the composer") }
  }
}

/// Uses the production composer callbacks but neither brings an application to
/// the foreground nor captures anything on the user's screen.
@MainActor func checkComposer() async throws {
  let s = Session(dictation: Dictation(hasInput: { false }))
  s.remember = false
  s.endpoint = "http://127.0.0.1/chat"
  s.model = "offline"
  let target = Target(.current)
  s.target = target
  try await pressComposer(s)
  guard s.phase == .problem, s.status == Dictation.noInput, !s.microphoneAvailable else {
    throw Issue("Missing device warning")
  }
  s.back()
  var calls = 0
  var captures = 0
  var windows = 0
  s.showLibrary = { _ in windows += 1 }
  s.launch = { _ in
    calls += 1
    return target
  }
  s.capture = { _, _, _ in
    captures += 1
    let ctx = CGContext(
      data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    return Shot(
      target: target, window: 0, rect: CGRect(x: 0, y: 0, width: 4, height: 4),
      image: ctx.makeImage()!, jpeg: Data(), marks: [])
  }
  func settle() async throws {
    for _ in 0..<200 where s.phase == .busy { try await Task.sleep(for: .milliseconds(10)) }
  }
  guard case .desktop = try LocalDestination.resolve("桌面", candidates: []),
    case .application(let url) = try LocalDestination.resolve("计算器", candidates: []),
    url.lastPathComponent == "Calculator.app",
    LocalCommand.clean("帮我输入你好。") == "输入你好。"
  else { throw Issue("local command parsing or alias lookup") }
  if let name = ProcessInfo.processInfo.environment["DEEPDIVE_CHECK_APP"] {
    guard case .application(let url) = try LocalDestination.resolve(name, candidates: []),
      LocalDestination.key(url.deletingPathExtension().lastPathComponent)
        == LocalDestination.key(name)
    else { throw Issue("installed app matching") }
  }
  for line in ["帮我打开桌面。", "请帮我打开一下 Calcu lator！", "打开计算器"] {
    s.draft = line
    try await pressComposer(s)
    try await settle()
    guard s.phase == .result, s.draft.isEmpty, s.goal == line else { throw Issue("local dispatch") }
  }
  s.draft = "打开不存在的应用-!@#"
  s.start()
  guard s.phase == .problem, !s.draft.isEmpty else { throw Issue("lost failed command") }
  s.draft = "打开浏览器，然后整理资料。"
  s.start()
  try await settle()
  guard s.phase == .consent, s.mode == .pilot, s.pilot == nil else {
    throw Issue("missing consent")
  }
  s.stop()
  s.choose(.local)
  s.start("整理资料")
  guard s.phase == .problem, s.mode == .local else { throw Issue("local-only override ignored") }
  s.endpoint = ""
  s.choose(.pilot)
  guard windows == 0, captures == 1, calls == 3 else { throw Issue("unexpected side effect") }
  print("Composer passed: local dispatch, retry, consent, explicit local mode, no settings popups")
}

@MainActor func checkSpokenCommand(_ session: Session, frame: Shot, sample: Data, kind: String)
  async throws
{
  session.stop()
  session.draft = ""
  session.target = frame.target
  session.model = "offline"
  session.endpoint = "http://127.0.0.1/chat"
  session.handsFree = false
  session.mode = .local
  var routes: [String] = []
  session.launch = { destination in
    switch destination {
    case .running(let target):
      routes.append(
        LocalDestination.key(
          target.app?.bundleURL?.deletingPathExtension().lastPathComponent ?? target.name))
    case .application(let url):
      routes.append(LocalDestination.key(url.deletingPathExtension().lastPathComponent))
    case .desktop: routes.append("desktop")
    }
    return frame.target
  }
  session.capture = { _, _, _ in
    routes.append("consent")
    return frame
  }
  session.dictation.fixturePCM = sample
  defer { session.dictation.fixturePCM = nil }
  try await pressComposer(session)
  if kind == "silence" { session.voice() }  // End an empty recording explicitly.
  for _ in 0..<1500 where session.listening || session.phase == .busy {
    try await Task.sleep(for: .milliseconds(20))
  }
  if kind == "silence" {
    guard routes.isEmpty, session.phase == .problem, session.goal.isEmpty else {
      throw Issue("empty utterance dispatched")
    }
  } else {
    let expected: Phase = kind == "consent" ? .consent : .result
    guard routes == [kind], session.phase == expected, session.draft.isEmpty, !session.goal.isEmpty,
      session.pilot == nil
    else { throw Issue("spoken command did not reach expected destination once") }
  }
  print("Voice composer passed:", kind == "consent" || kind == "silence" ? kind : "local command")
  session.stop()
}
