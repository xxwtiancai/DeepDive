import AppKit
import FreefallKit
import LocalAuthentication
import Security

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
  var window: CGWindowID = 7
  var starts = 0
  s.runPilot = { _, _ in starts += 1 }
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
      target: target, window: window, rect: CGRect(x: 0, y: 0, width: 4, height: 4),
      image: ctx.makeImage()!, jpeg: Data(), marks: [])
  }
  func settle() async throws {
    for _ in 0..<200 where s.phase == .busy { try await Task.sleep(for: .milliseconds(10)) }
  }
  guard case .desktop = try LocalDestination.resolve("桌面", candidates: []),
    case .application(let url) = try LocalDestination.resolve("计算器", candidates: []),
    url.lastPathComponent == "Calculator.app",
    LocalCommand.clean("帮我输入你好。") == "输入你好。",
    LocalCommand.clean("帮我，在输入框输入“你好”。") == "输入“你好”。"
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
  let provider = try Service(s.endpoint, s.model)
  let contextKey = kSecUseAuthenticationContext as String
  guard (provider.readQuery(interactive: false)[contextKey] as? LAContext)?.interactionNotAllowed == true,
    provider.readQuery(interactive: true)[contextKey] == nil
  else { throw Issue("unexpected authentication UI policy") }
  do {
    _ = try provider.decodeKey(errSecInteractionNotAllowed, nil)
    throw Issue("ignored keychain denial")
  } catch let error as Issue where error.message == Service.locked {}
  var circles = 0
  s.drawCircle = { _ in circles += 1 }
  let points = CanvasTools.circlePoints(CGSize(width: 800, height: 600))
  s.start("你好，你好。", spoken: true)
  guard s.phase == .result, s.active == nil else { throw Issue("greeting started a task") }
  s.start("在屏幕上画一个圆圈。", spoken: true)
  guard circles == 1, points.count == 37, points.first == points.last,
    s.phase == .result, !LocalCommand.clearsInk("清空文件夹") else { throw Issue("overlay route") }
  s.start("清除标注")
  guard s.phase == .result else { throw Issue("clear ink") }
  s.draft = "打开浏览器，然后整理资料。"
  s.start()
  try await settle()
  guard s.phase == .problem, s.canOfferPilot, s.draft == s.goal, s.mode == .local,
    captures == 0, starts == 0 else { throw Issue("automatic cloud fallback") }
  s.offerPilot()
  try await settle()
  guard s.phase == .consent, s.mode == .pilot, s.pilot == nil else {
    throw Issue("missing consent")
  }
  let pending = s.goal
  s.takeover()
  s.start("请继续说。", spoken: true)
  guard s.phase == .consent, s.goal == pending, captures == 1, starts == 0 else {
    throw Issue("permission preview changed on ambient input")
  }
  let unicode = String(repeating: "文", count: 19) + "👩🏽‍💻好"
  guard let chunks = UnicodeInput.chunks(unicode), chunks.joined() == unicode,
    chunks.count == 2, chunks.allSatisfy({ $0.utf16.count <= 20 }),
    UnicodeInput.chunks("文本\r") == nil, UnicodeInput.chunks("文本\n") == nil
  else { throw Issue("Unicode event boundaries") }
  var values: [String] = []
  s.prepareEntry = { _, value in
    LocalEntry(review: LocalEntry.needsReview(role: kAXTextAreaRole, subrole: "", context: "", text: value)) {
      values.append(value)
    }
  }
  s.start("在文本框里，帮我输入着，你好。", spoken: true)
  try await settle()
  guard s.phase == .result, values == ["你好"], s.mode == .local, !s.goal.contains("更新：") else {
    throw Issue("local entry stuck in sharing prompt")
  }
  s.start("在文本框里填入「原文。」。", spoken: true)
  try await settle()
  guard values == ["你好", "原文。"] else { throw Issue("quoted punctuation changed") }
  s.start("打开计算器，在文本编辑输入框输入你好")
  guard s.phase == .problem, calls == 3, values.count == 2 else { throw Issue("cross-app mismatch") }
  for input in ["打开文本编辑，在文本编辑输入框输入你好", "在 Text Edit 的输入框里输入你好",
    "打开文本编辑然后输入“你好”", "帮我打开 TextEdit，并在输入框输入你好"] {
    let before = values.count
    s.start(input)
    try await settle()
    guard s.phase == .result, values.count == before + 1, values.last == "你好",
      s.mode == .local, captures == 1 else { throw Issue("named field: " + input + " " + s.status) }
  }
  s.start("输入“你好”并发送")
  guard s.phase == .problem else { throw Issue("compound entry") }
  s.start("输入 123456789")
  try await settle()
  guard s.phase == .review, values.count == 6 else { throw Issue("sensitive input not reviewed") }
  s.stop()
  s.choose(.local)
  s.start("整理资料")
  guard s.phase == .problem, s.mode == .local else { throw Issue("local-only override ignored") }
  guard try LocalCommand.literal("输入着，原文", spoken: false) == "着，原文",
    try LocalCommand.literal("输入「着，原文」", spoken: true) == "着，原文"
  else { throw Issue("over-normalized literal") }
  s.choose(.act)
  s.start("请帮我打开计算器")
  try await settle()
  guard s.phase == .result, s.mode == .local, captures == 1 else { throw Issue("act routed to cloud") }
  s.choose(.pilot)
  s.start("整理资料")
  try await settle()
  guard s.phase == .consent, starts == 0 else { throw Issue("unapproved pilot") }
  s.next()
  func awaitJob(_ expected: Int) async throws {
    for _ in 0..<100 where starts < expected { try await Task.sleep(for: .milliseconds(5)) }
    guard s.phase == .busy, s.pilot != nil, starts == expected else { throw Issue("pilot count") }
  }
  try await awaitJob(1)
  s.turn = 3
  s.pause()
  s.next()
  try await awaitJob(2)
  guard s.turn == 3 else { throw Issue("resume reset step limit") }
  s.pause()
  window += 1
  s.next()
  try await settle()
  guard s.phase == .consent, starts == 2 else { throw Issue("shared a different window") }
  s.next()
  try await awaitJob(3)
  s.pause()
  s.endpoint += "/changed"
  s.next()
  try await settle()
  guard s.phase == .consent, starts == 3 else { throw Issue("shared with a new endpoint") }
  s.stop()
  s.choose(.local)
  s.start("整理资料")
  s.offerPilot()
  try await settle()
  s.stop()
  s.start("整理资料")
  guard s.phase == .problem && s.mode == .local else { throw Issue("pilot became sticky") }
  s.endpoint = ""
  guard windows == 0, captures == 6, calls == 8 else { throw Issue("unexpected side effect") }
  print("Composer passed: local-only routing, private input, explicit sharing, scoped resume, silent key policy")
}

@MainActor func checkSpokenCommands(_ session: Session, frame: Shot, commands: [(String, Data)])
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
  guard let silence = commands.first(where: { $0.0 == "silence" })?.1,
    let correction = commands.first(where: { $0.0 == "consent" })?.1
  else { throw Issue("missing voice fixtures") }
  let local = commands.filter { !["silence", "consent"].contains($0.0) }
  guard local.count >= 2 else { throw Issue("need two spoken commands") }
  let voice = session.dictation.local
  session.dictation.fixturePCM = silence
  defer {
    session.dictation.fixturePCM = nil
    session.stop()
  }
  func waitFor(_ note: String, _ ready: () -> Bool) async throws {
    for _ in 0..<1000 {
      if !session.listening || !voice.active { throw Issue("listener closed: " + note) }
      if ready() { return }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw Issue("voice timeout: " + note)
  }
  try await pressComposer(session)
  try await waitFor("silence") { voice.ready }
  guard routes.isEmpty, session.phase == .idle else { throw Issue("silence dispatched") }
  // Two endpoints in a single write. No reactivation, end signal or waits
  // between the commands, including while MLX decodes the first one.
  voice.submit(local[0].1 + silence + local[1].1 + silence)
  try await waitFor("back-to-back commands") { routes.count >= 2 && session.phase == .result }
  for (index, command) in local.enumerated().dropFirst(2) {
    voice.submit(command.1 + silence)
    try await waitFor("another command") { routes.count > index && session.phase == .result }
  }
  guard routes == local.map({ $0.0 }), session.draft.isEmpty else {
    throw Issue("duplicate, reordered or incorrect voice commands")
  }
  print("One microphone click, silence and", routes.count, "ordered local commands passed")
  voice.submit(correction + silence)
  try await waitFor("unrecognized local speech") { session.phase == .problem }
  guard session.canOfferPilot, routes == local.map({ $0.0 }), session.listening else {
    throw Issue("speech left local mode")
  }
  session.offerPilot()
  try await waitFor("sharing preview") { session.phase == .consent }
  let original = session.goal
  let taskID = session.active
  guard !original.isEmpty, session.pilot == nil else { throw Issue("shared before consent") }
  // Simulate an active task with no connection, screenshots, or real inputs.
  session.phase = .busy
  session.pilot = Pilot(
    session: session, service: try Service(session.endpoint, session.model), first: frame)
  session.handsFree = true
  session.listenForCorrection()
  var pausedAtDecode = false
  let previous = session.dictation.decoding
  session.dictation.decoding = {
    pausedAtDecode = session.phase == .paused && session.pilot == nil
    previous()
  }
  voice.submit(correction + silence)
  try await waitFor("interruption") { session.phase == .consent }
  guard pausedAtDecode, session.goal == original + "\n更新：" + original,
    taskID == session.active, routes == local.map({ $0.0 }) + ["consent", "consent"]
  else { throw Issue("interruption lost task or missed pause") }
  print("Paused before decode, retained task identity, rechecked sharing and kept listening")
  let count = routes.count
  voice.submit(local[0].1 + silence)
  session.voice()
  try await Task.sleep(for: .milliseconds(350))
  guard !session.listening, !voice.active, routes.count == count, session.phase == .consent
  else { throw Issue("muting dispatched late audio or changed the task") }
  print("Muted without dispatching queued speech")

  // A typed task with the hands-free option has a shorter microphone
  // lifetime. It survives a correction, then closes at task completion.
  session.phase = .busy
  session.pilot = Pilot(
    session: session, service: try Service(session.endpoint, session.model), first: frame)
  session.listenForCorrection()
  try await waitFor("task microphone") { voice.ready }
  voice.submit(correction + silence)
  try await waitFor("hands-free revision") { session.phase == .consent }
  guard session.active == taskID, !session.continuousVoice, routes.count == count + 1 else {
    throw Issue("task-scoped microphone lost the revision")
  }
  session.finish("offline")
  guard !session.listening && !voice.active else { throw Issue("task microphone leaked") }
  print("Task microphone retained across correction and released on completion")
}
