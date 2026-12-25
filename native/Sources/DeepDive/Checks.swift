import AVFoundation
import FreefallKit
import MiniSkydiveKit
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
  #if DEBUG
  if CommandLine.arguments.contains("--owned-field-target") { try await serveTestField(); return }
  if CommandLine.arguments.contains("--check-field") { try await checkNativeField(); return }
  #endif
  if CommandLine.arguments.contains("--app-permissions") {
    // Query a separate LaunchServices instance, never a shell child that
    // might be attributed to a terminal. Do not request access or open UI.
    guard getppid() == 1, Bundle.main.bundleIdentifier == "io.github.xxwtiancai.DeepDive" else {
      throw Issue("Run make permissions to check the installed app through LaunchServices.")
    }
    print("App:", Bundle.main.bundleURL.path, "PID:", getpid())
    for item in [AppPermission.screen, .accessibility, .microphone] {
      print(item.rawValue, item.action() == .granted ? "allowed" : "unavailable")
    }
    return
  }
  // MiniSkydive #27. Exercise the same Session entry as the bar and hotkey.
  // Never request permission, start an audio device or use a real microphone here.
  let noMic = Session(dictation: Dictation(hasInput: { false }))
  noMic.draft = "保留草稿"
  for _ in 0..<10 {
    noMic.voice()
    try expect(!noMic.listening && !noMic.dictation.ready && !noMic.dictation.local.active,
      "dictation started without an input device")
    try expect(noMic.phase == .problem && noMic.status == Dictation.noInput, "missing input warning")
    noMic.mute()
    noMic.back()
    try expect(noMic.phase == .idle && noMic.draft == "保留草稿", "lost typed draft")
  }
  if CommandLine.arguments.contains("--check-no-input") {
    try expect(AppPermission.desktopAction(granted: true, requested: false) == .granted &&
      AppPermission.desktopAction(granted: true, requested: true) == .granted &&
      AppPermission.desktopAction(granted: false, requested: false) == .request &&
      AppPermission.desktopAction(granted: false, requested: true) == .settings &&
      !AppPermission.isPermissionError(Dictation.noInput), "desktop permission state")
    try expect(AppPermission.audioAction(.authorized) == .granted &&
      AppPermission.speechAction(.authorized) == .granted &&
      AppPermission.audioAction(.notDetermined) == .request &&
      AppPermission.speechAction(.notDetermined) == .request &&
      AppPermission.audioAction(.denied) == .settings &&
      AppPermission.speechAction(.denied) == .settings &&
      AppPermission.audioAction(.restricted) == .settings &&
      AppPermission.speechAction(.restricted) == .settings, "audio permission state")
    try await checkComposer()
    let available = MicCaptureEngine.systemHasDefaultAudioInputDevice()
    print("No-input regression passed 10 times. Default input available:", available)
    return
  }
  #if DEBUG
  if CommandLine.arguments.contains("--bar-fixture") {
    try await checkFloatingBar()
    return
  }
  if let i = CommandLine.arguments.firstIndex(of: "--check-web-controls"),
     let raw = CommandLine.arguments.dropFirst(i + 1).first, let pid = Int32(raw),
     let application = NSRunningApplication(processIdentifier: pid) {
    let target = Target(application)
    guard BrowserVisit.browser(target.bundle), AXIsProcessTrusted() else { throw Issue("browser or AX unavailable") }
    ManualAccessibility.enableManualAccessibility(pid: pid)
    defer { ManualAccessibility.restoreManualAccessibility() }
    for _ in 0..<10 {
      try await Task.sleep(for:.milliseconds(240))
      let frame = try await Desktop.capture(target, recognize: false)
      let table = await Task.detached { WindowElements.read(frame) }.value
      let links = table?.entries.filter { $0.info.role == "AXLink" } ?? []
      let actionable = links.filter { BrowserVisit.observedLink($0, in: frame) != nil }
      print("controls",table?.entries.count ?? 0,"links",links.count,"resolved",actionable.count)
      if !actionable.isEmpty, let table {
        let privateRows = table.wire(publicSearch: false)
        try expect(privateRows.allSatisfy { $0["title"] == nil && $0["id"] == nil }, "AX leak")
        try expect(table.wire(publicSearch: true).contains { $0["title"] != nil }, "missing public links")
        return
      }
    }
    throw Issue("No actionable visible HTTPS link")
  }
  #endif
  for text in ["https://example.org/logout", "https://example.org/path?token=1",
    "https://example.org/approve.dmg", "https://example.org/%64elete", "https://example.org/redirect"] {
    let page = try BrowserVisit(text)
    try expect(!page.articleCandidate, "action link classified as article")
  }
  let paper = try BrowserVisit("https://example.org/articles/history")
  try expect(paper.articleCandidate && !paper.routine(in: [],publicSearch: true), "unobserved article link")
  let query = try BrowserVisit("https://www.bing.com/search?q=public+query")
  try expect(!query.routine(in: []) && query.routine(in: [], publicSearch: true), "search consent")
  for url in ["https://example.com/search?q=public", "https://www.google.com/search?q=term&next=here",
    "https://www.bing.com/search?q=secret", "https://www.google.com/search?q=x%26a", "https://www.google.com/search?q=x#fragment"] {
    let page = try BrowserVisit(url)
    try expect(!page.routine(in: [], publicSearch: true), "out of scope search")
  }
  try expect(ActionRisk.documentReturn(bundle: "com.apple.TextEdit", role: "AXTextArea", context: ["body"]), "editor Return")
  try expect(!ActionRisk.documentReturn(bundle: "com.apple.Notes", role: "AXTextArea", context: ["AI_chat"]), "chat Return")
  try expect(!ActionRisk.documentReturn(bundle: "com.google.Chrome", role: "AXTextArea", context: ["body"]), "form Return")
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
  if CommandLine.arguments.contains("--border-fixture") {
    let app = DesktopApp()
    let session = app.s
    session.remember = false
    session.mode = .pilot
    session.phase = .busy
    session.goal = "边框动效测试"
    session.status = "正在检查动效…"
    app.panel.backgroundColor = .clear
    app.panel.isOpaque = false
    app.panel.level = .floating
    let view = NSHostingView(rootView: Island(s: session))
    app.host = view
    app.panel.contentView = view
    app.center()
    app.show(false)
    defer { app.panel.orderOut(nil) }
    func tracks(_ layer: CALayer) -> [CAKeyframeAnimation] {
      let own = (layer.animation(forKey: "lap") as? CAKeyframeAnimation).map { [$0] } ?? []
      return own + (layer.sublayers ?? []).flatMap(tracks)
    }
    try await Task.sleep(for: .milliseconds(300))
    guard let root = view.layer else { throw Issue("missing host layer") }
    let current = tracks(root)
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      try expect(current.isEmpty, "motion enabled with Reduce Motion")
      return
    }
    try expect(
      current.count == 2 && current.allSatisfy { $0.calculationMode == .paced },
      "missing paced tracks")
    for i in 1...12 {
      session.liveFrames = i
      session.status = "正在检查动效 · 第 \(i) 次更新"
      app.fit()
      try await Task.sleep(for: .milliseconds(105))
      try expect(tracks(root).map(\.beginTime) == current.map(\.beginTime), "animation restarted")
    }
    session.phase = .result
    try await Task.sleep(for: .milliseconds(250))
    try expect(tracks(root).isEmpty, "border still running")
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
    // A shell-launched child can inherit the terminal's responsibility.
    // Do not report its permission checks as grants for the Finder app.
    print("Check permissions inside the launched app under 系统权限:", Bundle.main.bundleURL.path)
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
    var commands: [(String, Data)] = []
    for clip in clips {
      guard let encoded = clip["pcm"], let sample = Data(base64Encoded: encoded),
        let expected = clip["text"]
      else { throw Issue("fixture format") }
      if let route = clip["route"] {
        if route == "entry" {
          #if DEBUG
          if CommandLine.arguments.contains("--check-voice-field") {
            voice.unload()
            try await checkNativeField(sample: sample)
          }
          #endif
        } else {
          commands.append((route, sample))
        }
        continue
      }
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
    try await checkSpokenCommands(session, frame: frame, commands: commands)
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
  for name in ["删除", "付款", "发送消息", "Pay now", "Share", "允许访问", "覆盖文件", "Submit"] {
    try expect(ActionRisk.click(role: "AXRow", labels: [name]) != .routine, "unsafe row")
    try expect(
      ActionRisk.click(role: "AXButton", labels: ["返回", name]) != .routine, "unsafe button")
  }
  try expect(ActionRisk.click(role: "AXButton", labels: ["下一页"]) == .routine, "navigation")
  try expect(ActionRisk.click(role: "AXButton", labels: []) != .routine, "unknown button")
  try expect(
    ActionRisk.click(role: "AXTextField", labels: [], secure: true) != .routine, "secure field")
  try expect(
    ActionRisk.keys(["return"]) != .routine && ActionRisk.keys(["cmd", "s"]) != .routine,
    "commit key")
  try expect(ActionRisk.keys(["cmd", "f"]) == .routine, "find shortcut")
  try expect(
    ActionRisk.keys(["cmd", "l"], bundle: "com.apple.finder") != .routine
      && ActionRisk.keys(["cmd", "l"], bundle: "com.apple.Safari") == .routine,
    "application-specific shortcut")
  for (role, sub, empty, editor, expected) in [
    ("AXTextArea", "", true, true, true), ("AXTextArea", "", false, true, false),
    ("AXTextArea", "", true, false, false), ("AXTextField", "AXSecureTextField", true, true, false),
    ("AXTextField", "", true, true, false),
  ] {
    let risk = ActionRisk.input(
      role: role, subrole: sub, empty: empty, textEdit: editor, text: "test")
    try expect((risk == .routine) == expected, "incorrect input policy")
  }
  let term = ActionRisk.searchTerm("搜索「SwiftUI」，比较前两名")
  try expect(term == "SwiftUI" && ActionRisk.searchTerm("不搜索「SwiftUI」") == nil, "literal search")
  try expect(ActionRisk.searchTerm("搜索「SwiftUI」\n更新：停止") == nil, "stale search")
  for query in ["1234567", "token", "a@b", "SwiftUI ", ""] {
    try expect(ActionRisk.searchTerm("搜索「\(query)」") == nil, "unsafe search term")
  }
  for (role, query, allowed) in [
    ("AXSearchField", "SwiftUI", true), ("AXSearchField", "other", false), ("", "SwiftUI", false),
  ] {
    let risk = ActionRisk.input(
      role: kAXTextFieldRole, subrole: role, empty: true,
      textEdit: false, text: query, approvedTerm: term)
    try expect((risk == .routine) == allowed, "bound search")
  }
  for (local, query, safe) in [
    (true, "notes", true), (false, "notes", false), (true, "123456789", false),
    (true, "notes\n", false),
  ] {
    let risk = ActionRisk.input(
      role: kAXTextFieldRole, subrole: kAXSearchFieldSubrole, empty: true, textEdit: false,
      text: query, localSearch: local)
    try expect((risk == .routine) == safe, "search scope")
  }
  let urls = BrowserVisit.approved("Bing 搜索「test case」并查英文维基\n更新：查「other」")
  try expect(urls.count == 2, "unexpected browser authorization")
  try expect(try BrowserVisit("https://www.bing.com/search?q=test%20case").routine(in: urls),
    "escaped query")
  let group = BrowserVisit.approved("Bing 分别搜索「甲」「乙」、「丙」，用「草稿」作标题")
  try expect(group.count == 3 && group[0] == "https://www.bing.com/search?q=%E7%94%B2",
    "only explicit query literals")
  try expect(BrowserVisit.approved("Google 搜索「密码」").isEmpty, "sensitive query")
  try expect(BrowserVisit.approved("搜索「test」写入 Google 文档").isEmpty, "ambiguous engine")
  try expect(BrowserVisit.browser("com.apple.Safari") && BrowserVisit.browser("com.google.Chrome")
    && !BrowserVisit.browser("com.apple.TextEdit"), "browser scope")
  for denied in ["https://private.LOCAL/", "http://www.bing.com", "file:///etc", "javascript:void(0)",
                 "https://a@www.bing.com/", "https://127.0.0.1/", "https://localhost/"] {
    try expect((try? BrowserVisit(denied)) == nil, "unsafe URL")
  }
  for link in ["https://www.bing.com/search?q=other", "https://www.bing.com/search?q=test+case&x=1",
               "https://www.bing.com.example.org/search?q=test+case"] {
    try expect(try !BrowserVisit(link).routine(in: urls), "unauthorized navigation")
  }
  do {
    let context = CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    let target = Target(.current)
    func page(_ white: CGFloat, _ id: CGWindowID = 1) -> Shot {
      let area = CGRect(x: 0, y: 0, width: 96, height: 64)
      context.setFillColor(gray: white, alpha: 1)
      context.fill(area)
      return Shot(target: target, window: id, rect: area, image: context.makeImage()!,
        jpeg: Data(), marks: [])
    }
    let before = page(0), after = page(1)
    try expect(Pilot.matches(after, before, verb: "open_url"), "dynamic page navigation")
    try expect(!Pilot.matches(page(1, 2), before, verb: "open_url"), "browser window switched")
    try expect(!Pilot.matches(after, before, verb: "click"), "stale click")
    try expect(!Pilot.matches(after, before, verb: "type"), "stale write")
  }
  let initial = ActionCheck(risk: .routine, identity: ["返回"])
  try expect(
    !initial.sameTarget(as: ActionCheck(risk: .routine, identity: ["下一页"])), "changed target")
  try expect(
    !initial.sameTarget(as: ActionCheck(risk: .review("risk"), identity: ["返回"])), "changed risk")
  var verdict: Packet = ["task_completed": true, "should_continue": false]
  try expect(!Pilot.hasEvidence(verdict), "empty checklist")
  verdict["milestones"] = [["title": "a", "state": "verified", "evidence": "  "]]
  try expect(!Pilot.hasEvidence(verdict), "missing evidence")
  verdict["milestones"] = [["title": "a", "state": "verified", "evidence": "visible"]]
  try expect(Pilot.hasEvidence(verdict), "valid evidence")
  verdict["should_continue"] = true
  try expect(!Pilot.hasEvidence(verdict), "inconsistent review")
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
  var interrupted = checkpoint
  interrupted.status = "已中断"
  interrupted.notes = ["fact one", "fact two"]
  interrupted.lastPage = "example.org"
  let encoded = try JSONEncoder().encode(interrupted)
  resumed.restore(try JSONDecoder().decode(Record.self,from:encoded))
  try expect(resumed.notes.count == 2 && resumed.lastPage == "example.org", "lost checkpoint evidence")
  resumed.stop()
  interrupted.pendingInput = true
  try expect(!interrupted.canResume, "resume pending input")
  resumed.restore(checkpoint)
  try expect(
    resumed.phase == .paused && resumed.pilot == nil && resumed.goal == checkpoint.goal
      && resumed.trail == checkpoint.trail && resumed.milestones == "pending", "manual checkpoint")
  resumed.target = Target(.current)
  resumed.rememberObservation("first finding", source: "Chrome")
  try expect(resumed.workingNotes == "[Chrome] first finding", "memo followed destination app")
  resumed.notes = ["first finding"]
  resumed.lastPage = "example.org"
  resumed.start("add sources")
  try expect(resumed.workingNotes == "first finding" && resumed.lastPage == "example.org"
    && resumed.goal == "Inspect\n更新：add sources" && resumed.trail == checkpoint.trail
    && resumed.milestones == "pending", "lost observations on correction")
  resumed.stop()
  try expect(resumed.workingNotes.isEmpty && resumed.lastPage.isEmpty, "notes leaked to next task")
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
      s.autoRun = false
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
        if s.phase == .review && !s.autoRun {
          try expect(s.trail.isEmpty && s.shot != nil, "approval before dispatch")
          s.autoRun = true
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
        s.phase == .result && s.target?.pid == otherPID && s.trail.count == 14 && s.reviews >= 2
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
