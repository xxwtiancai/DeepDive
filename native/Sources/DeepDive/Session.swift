import AppKit
import FreefallKit
import SwiftUI

enum Mode: String, CaseIterable {
  case local = "本机"
  case guide = "指引"
  case act = "操作"
  case pilot = "连续"
  case festival = "排片"
}

enum Phase: Equatable {
  case idle, home, busy, consent, review, guide, paused, result, problem, verify
}

@MainActor final class Session: ObservableObject {
  @Published var draft = ""
  @Published var phase: Phase = .idle { didSet { if phase != oldValue { layout() } } }
  @Published var mode: Mode = .local
  @Published var target: Target?
  @Published var status = "" { didSet { if oldValue != status { layout() } } }
  var pilot: Pilot?
  var festival: FestivalRun?
  @Published var researchProgress = ""
  @Published var programme: URL?
  var isLong: Bool { mode == .pilot || mode == .festival }
  let canvas = CanvasTools()
  @Published var additional: [Target] = []
  @Published var autoRun = true
  @Published var publicSearch = false
  var canOfferSearch: Bool {
    mode == .pilot && autoRun && ([target].compactMap { $0 } + additional).contains { BrowserVisit.browser($0.bundle) }
  }
  @Published var handsFree = false
  @Published var reviewModel = UserDefaults.standard.string(forKey: "reviewModel") ?? ""
  @Published var stepLimit = UserDefaults.standard.object(forKey: "stepLimit") as? Int ?? 80
  @Published var liveFrames = 0
  @Published var turn = 0
  @Published var reviews = 0
  @Published var milestones = "" { didSet { layout() } }
  var receivingCorrection = false
  // An explicitly opened mic belongs to the user, not to a single Pilot job.
  private(set) var continuousVoice = false
  func interruptForSpeech() {
    guard pilot != nil, handsFree || continuousVoice else { return }
    receivingCorrection = true
    pause()
    status = "已暂停操作，正在听你的补充…"
  }
  func listenForCorrection() {
    guard pilot != nil, handsFree, !listening else { return }
    beginListening(continuous: false)
  }
  @Published var goal = ""
  var sessionToken: String?
  var notes: [String] = []
  var workingNotes: String { notes.joined(separator: "\n") }
  func rememberObservation(_ text: String, source: String? = nil) {
    guard let clean = NoteFilter.clean(text) else { return }
    let entry = "[" + (source ?? target?.name ?? "窗口") + "] " + clean
    notes = Array((notes.filter { $0 != entry } + [entry]).suffix(5))
    store(uncertain ? "需核对" : "进行中")
  }
  @Published var lastPage = ""
  @Published var listening = false
  @Published var decoding = false
  @Published var microphoneAvailable = true
  func monitorInput() {
    dictation.monitorInput { [weak self] available in
      guard let self else { return }
      self.microphoneAvailable = available
      if available && self.phase == .problem && self.status == Dictation.noInput {
        self.back()
      }
    }
  }
  @Published private(set) var canOfferPilot = false
  var drawCircle: (CanvasTools) throws -> Void = { try $0.drawCircle() }
  private var entry: LocalEntry?
  private var voiceTargets: [Target?] = []
  private var directInput = false
  private var spokenInput = false
  private var sharedTask = false
  private var singlePilotTask = false
  private func returnToLocal() {
    guard singlePilotTask else { return }
    singlePilotTask = false
    mode = .local
  }
  var prepareEntry: (Target, String) async throws -> LocalEntry = LocalEntry.prepare
  var launch: (LocalDestination) async throws -> Target? = { try await $0.open() }
  var capture: (Target, CGWindowID?, Bool) async throws -> Shot = {
    try await Desktop.capture($0, expected: $1, recognize: $2)
  }
  @Published var volume: CGFloat = 0
  @Published var records: [Record] = Journal.load()
  @Published var trail: [String] = []
  @Published var selection: CGRect?
  @Published var shot: Shot?
  @Published var decision: Decision?
  @Published var endpoint = UserDefaults.standard.string(forKey: "endpoint") ?? ""
  @Published var model = UserDefaults.standard.string(forKey: "model") ?? ""
  @Published var remember = UserDefaults.standard.object(forKey: "remember") as? Bool ?? true
  @Published var warning = ""
  @Published var focusID = UUID()
  var layout: () -> Void = {}
  var showPermissions: () -> Void = {}
  var showLibrary: (Bool) -> Void = { _ in }
  var point: (CGRect?) -> Void = { _ in }
  var reveal: () -> Void = {}
  var hideBar: () -> Void = {}
  var obstructs: (CGPoint) -> Bool = { _ in false }
  let dictation: Dictation
  init(dictation: Dictation? = nil) {
    self.dictation = dictation ?? Dictation()
  }
  private var work: Task<Void, Never>?
  private var ticket = UUID()
  private(set) var active: UUID?
  @Published var archiveFrames = UserDefaults.standard.bool(forKey: "archiveFrames")
  var archivesTask: Bool {
    mode == .pilot && remember && archiveFrames && sessionToken == nil && active != nil
  }
  private var loopKey = ""
  var bound: CGWindowID?
  private var connection: Service?
  @Published var uncertain = false
  @Published var watching = false
  private var submitted = false

  // In-memory only. A pause stops the worker but does not revoke the grant
  // for an explicit resume of precisely the same single-window operation.
  private struct ShareGrant: Equatable {
    let task: UUID
    let goal: String
    let mode: Mode
    let service: Service
    let reviewer: String
    let app: Target
    let window: CGWindowID
    let automatic: Bool
    let archive: Bool
    let limit: Int
  }
  private var grant: ShareGrant?
  var runPilot: (Pilot, Shot) async throws -> Void = { try await $0.start($1) }
  private func scope(_ frame: Shot) -> ShareGrant? {
    guard let active, let connection, target == frame.target, selection == nil,
      sessionToken == nil, additional.isEmpty, !uncertain, mode != .local else { return nil }
    if mode == .pilot {
      // Never re-arm a consumed search or URL permission on a new worker.
      guard !publicSearch, ActionRisk.searchTerm(goal) == nil,
        !BrowserVisit.browser(frame.target.bundle) || BrowserVisit.approved(goal).isEmpty,
        turn < stepLimit else { return nil }
    }
    return ShareGrant(task: active, goal: goal, mode: mode, service: connection,
      reviewer: reviewModel, app: frame.target, window: frame.window, automatic: autoRun,
      archive: archivesTask, limit: stepLimit)
  }
  var resumeTitle: String {
    if uncertain { return "结束并手动核对" }
    if grant != nil { return "继续任务" }
    return mode == .local ? "重试" : "重新观察"
  }

  var live: Bool { [.busy, .consent, .review, .guide, .paused, .verify].contains(phase) }
  var actions: Int { trail.count }
  var heading: String {
    switch phase {
    case .busy: return "正在处理"
    case .review: return "等待确认"
    case .verify: return "核对结果"
    case .consent: return mode == .festival ? "授权公开调研" : "共享此窗口"
    case .guide: return "操作指引"
    case .problem: return "需要你检查"
    case .paused: return "已暂停"
    case .result: return "结果"
    default: return "DeepDive"
    }
  }
  var candidates: [Target] {
    NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular
        && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
    }
    .map(Target.init).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
  func follow(_ app: NSRunningApplication?) {
    guard !live, let app, app.activationPolicy == .regular,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier
    else { return }
    additional.removeAll { $0.pid == app.processIdentifier }
    target = Target(app)
  }
  func voice() {
    if listening {
      mute()
      return
    }
    if live && phase != .consent { pause() }
    if !live { phase = .idle }
    beginListening(continuous: true)
  }

  private func beginListening(continuous: Bool) {
    continuousVoice = continuous
    microphoneAvailable = dictation.inputAvailable
    listening = true
    decoding = false
    dictation.speechBegan = { [weak self] in
      guard let self else { return }
      self.voiceTargets.append(self.target)
      self.interruptForSpeech()
    }
    dictation.decoding = { [weak self] in self?.decoding = true }
    dictation.level = { [weak self] in self?.volume = $0 }
    dictation.changed = { [weak self] words in self?.acceptUtterance(words) }
    dictation.finished = { [weak self] error in
      guard let self, self.listening else { return }
      self.mute()
      if self.live { self.pause() } else { self.phase = .problem }
      self.status = error ?? "听写中断，请重新开启麦克风。"
    }
    dictation.begin()
  }

  private func acceptUtterance(_ words: String) {
    guard listening else { return }
    decoding = false
    let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
    let command = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    let spokenTarget = voiceTargets.isEmpty ? target : voiceTargets.removeFirst()
    let correction = receivingCorrection
    receivingCorrection = false
    switch command {
    case "":
      if correction { status = "未识别到指令，已保持暂停。" }
    case "停止听写", "结束听写", "关闭麦克风", "停止收音":
      mute()
    case "停止", "结束任务", "取消任务":
      stop()
    case "暂停", "等一下", "停一下", "先停一下", "先暂停", "暂停一下":
      if live {
        pause()
        status = "语音已暂停任务。"
      }
    default:
      // Never send a draft, silently approve a pending action, or replay
      // a write whose result is still unknown.
      if uncertain || (!draft.isEmpty && !(phase == .problem && draft == goal)) {
        draft += text
      } else if continuousVoice || correction || (handsFree && live) {
        if LocalCommand.entry(text) != nil, spokenTarget != target {
          if live { pause() } else { phase = .problem }
          status = "听写期间切换了应用，未填写。请在目标输入框中重试。"
          return
        }
        start(text, spoken: true)
      }
    }
  }

  func mute() {
    voiceTargets.removeAll()
    continuousVoice = false
    receivingCorrection = false
    dictation.stop()
    dictation.decoding = {}
    decoding = false
    listening = false
    volume = 0
  }

  private func cancel() {
    entry = nil
    festival?.engine.close()
    festival = nil
    pilot?.close()
    pilot = nil
    watching = false
    ticket = UUID()
    work?.cancel()
    work = nil
    point(nil)
  }

  func store(_ state: String) {
    guard remember, let active else { return }
    // The journal contains summaries only. Optional task archives are kept separately.
    let item = Record(
      id: active, goal: directInput ? "输入（内容已隐藏）" : goal,
      app: target?.name ?? "", status: state,
      trail: trail, summary: milestones, continuous: mode == .pilot,
      primaryBundle: mode == .pilot ? target?.bundle : nil,
      appBundles: mode == .pilot ? additional.map { $0.bundle }.filter { !$0.isEmpty } : nil,
      notes: mode == .pilot ? notes : nil, lastPage: mode == .pilot ? lastPage : nil,
      pendingInput: uncertain)
    records.removeAll { $0.id == active }
    records.insert(item, at: 0)
    while records.count > 100 { discardArchive(records.removeLast().id) }
    persist()
  }
  func persist() {
    do { try Journal.save(records) } catch { warning = "本机记录保存失败。" }
  }
  private func discardArchive(_ id: UUID) {
    do { try Journal.removeArchive(id) }
    catch { warning = "清理本机任务画面失败，请检查 Archives 目录。" }
  }
  func clearHistory() {
    guard !live else { return }
    do { try Journal.removeArchive(nil) }
    catch { warning = "清理任务画面失败，已保留任务记录。"; return }
    records = []
    persist()
  }
  func remove(_ id: UUID) {
    guard !live || active != id else { return }
    discardArchive(id)
    records.removeAll { $0.id == id }
    persist()
  }
  func stop() {
    resetTask(keepMicrophone: false)
    returnToLocal()
  }
  private func resetTask(keepMicrophone: Bool) {
    cancel()
    if !keepMicrophone { mute() }
    if live { store(uncertain ? "需核对" : "已停止") }
    selection = nil
    connection = nil
    bound = nil
    canvas.clear()
    additional = []
    researchProgress = ""
    programme = nil
    turn = 0
    liveFrames = 0
    reviews = 0
    milestones = ""
    active = nil
    uncertain = false
    shot = nil
    decision = nil
    status = ""
    trail = []
    notes = []
    lastPage = ""
    goal = ""
    directInput = false
    sharedTask = false
    grant = nil
    canOfferPilot = false
    phase = .idle
  }
  func pause() {
    guard live && phase != .paused else { return }
    if mode == .festival {
      guard let festival else { return }
      festival.engine.write(["kind": "pause"])
      phase = .paused
      status = "已暂停。保留核对记录，输入要修改的条件。"
      return
    }
    cancel()
    selection = nil
    connection = nil
    shot = nil
    decision = nil
    status = uncertain ? "上一条操作可能已生效。先检查目标窗口，避免重复操作。" : "已停止观察。继续时将重新读取窗口。"
    phase = .paused
    store(uncertain ? "需核对" : "已暂停")
  }
  func takeover() {
    if !watching && [.busy, .review].contains(phase) { pause() }
  }
  func back() {
    if live {
      stop()
    } else {
      returnToLocal()
      phase = .idle
      point(nil)
      shot = nil
    }
  }
  func switchTarget(_ app: Target) {
    guard !uncertain, phase == .paused || !live else { return }
    additional.removeAll { $0.pid == app.pid }
    target = app
    grant = nil
    shot = nil
    bound = nil
    selection = nil
    connection = nil
    submitted = false
    if phase == .paused {
      trail.append("用户切换至 " + app.name)
      status = "将继续当前任务。继续时只读取新选择的窗口。"
    }
  }
  func choose(_ new: Mode) {
    guard !live else { return }
    singlePilotTask = false
    mode = new
  }
  func offerPilot() {
    guard phase == .problem, canOfferPilot, mode == .local, draft == goal else { return }
    mode = .pilot
    start()
    singlePilotTask = true
  }
  func start(_ input: String? = nil, spoken: Bool = false) {
    guard !uncertain else {
      pause()
      return
    }
    let line = (input ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !line.isEmpty else {
      phase = .home
      return
    }
    if !live { returnToLocal() }
    if LocalCommand.greeting(line) {
      guard !live else { return }
      resetTask(keepMicrophone: continuousVoice)
      draft = ""
      finish(listening ? "我在听，请说指令。" : "你好，可以试试「打开计算器」。")
      return
    }
    if mode == .festival {
      if let festival, live {
        festival.resume(line)
      } else {
        resetTask(keepMicrophone: continuousVoice)
        draft = ""
        goal = line
        phase = .consent
        status = "用独立 Chrome 窗口搜索公开网页。目标、搜索结果和片长摘录会发给模型，查询词会发给搜索引擎。新建 XLSX 到 ~/DeepDive 并在 LibreOffice 打开。请勿输入隐私。"
      }
      return
    }
    let command = LocalCommand.clean(line)
    let inputRequest = LocalCommand.entry(line)
    // A pending sharing prompt has not started a job. A fresh local command
    // may replace it, but must never become part of that model's context.
    let pending = !sharedTask && actions == 0 && pilot == nil && [.consent, .paused].contains(phase)
    let useLocal = (mode == .pilot || mode == .act) && (inputRequest != nil || LocalCommand.direct(command))
      && (!live || pending)
    // Ambient speech is neither approval nor a revision of an unstarted job.
    if spoken && phase == .consent && !useLocal { return }
    let revise = !useLocal && live && !goal.isEmpty && !(pending && phase == .consent)
    let wasShared = sharedTask
    let previousID = active
    let oldGoal = goal
    let keep = trail
    let prior = milestones
    let keptNotes = notes
    let page = lastPage
    let apps = additional
    resetTask(keepMicrophone: continuousVoice || (revise && listening && handsFree))
    if useLocal { choose(.local) }
    sharedTask = revise && wasShared
    directInput = mode == .local && inputRequest != nil
    spokenInput = directInput && spoken
    if mode == .pilot {
      additional = apps
      if revise {
        milestones = prior
        notes = keptNotes
        lastPage = page
      }
    }
    draft = ""
    goal = revise && mode != .local ? oldGoal + "\n更新：" + line : line
    trail = revise ? keep : []
    active = revise && mode == .pilot ? (previousID ?? UUID()) : UUID()
    loopKey = ""
    submitted = false
    store("进行中")
    if mode == .local { local(line, spoken: spoken) } else { inspect() }
  }

  func restore(_ item: Record) {
    guard !live, item.canResume else { return }
    stop()
    mode = .pilot
    sharedTask = true
    active = item.id
    goal = item.goal
    trail = item.trail
    milestones = item.summary
    notes = Array((item.notes ?? []).suffix(5))
    lastPage = item.lastPage ?? ""
    let available = candidates
    func unique(_ bundle: String) -> Target? {
      let matches = available.filter { $0.bundle == bundle && !bundle.isEmpty }
      return matches.count == 1 ? matches.first : nil
    }
    if let bundle = item.primaryBundle, !bundle.isEmpty {
      target = unique(bundle)
    } else {
      let matches = available.filter { $0.name == item.app }
      target = matches.count == 1 ? matches.first : nil
    }
    additional = (item.appBundles ?? []).compactMap(unique).filter { $0.pid != target?.pid }
    submitted = false
    draft = ""
    status = target == nil || additional.count != (item.appBundles?.count ?? 0)
      ? "部分应用已退出或有多个实例，请重新选择。继续时将重新申请共享。"
      : "请核对目标应用和上次进度。继续时将重新观察并申请共享。"
    phase = .paused
  }
  private func openApp(_ name: String) {
    do {
      let destination = try LocalDestination.resolve(name, candidates: candidates)
      schedule("正在打开 \(name)…") { [self] in
        try Task.checkCancellation()
        let opened = try await launch(destination)
        try Task.checkCancellation()
        if let opened { target = opened }
        finish("已打开 \(name)。")
      }
    } catch {
      fail(error.localizedDescription)
    }
  }

  private func local(_ raw: String, spoken: Bool = false) {
    let line = LocalCommand.clean(raw)
    func after(_ prefix: String) -> String? {
      guard line.hasPrefix(prefix) else { return nil }
      return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if LocalCommand.clearsInk(line) {
      canvas.clear()
      finish("已清除屏幕标注。")
      return
    }
    if LocalCommand.circle(line) {
      do {
        try drawCircle(canvas)
        finish("已在主屏幕中央画圈，6 秒后消失。")
      } catch { fail(error.localizedDescription) }
      return
    }
    if let keyword = after("等待"), !keyword.isEmpty {
      guard let app = target else {
        fail("请先选择要观察的窗口。")
        return
      }
      schedule("等待「\(keyword)」出现 · 最多 5 分钟") { [self] in
        let limit = ContinuousClock.now.advanced(by: .seconds(300))
        while ContinuousClock.now < limit {
          let frame = try await Desktop.capture(app, expected: bound)
          try Task.checkCancellation()
          bound = frame.window
          if frame.text.localizedCaseInsensitiveContains(keyword) {
            watching = false
            finish("已在 \(app.name) 看到「\(keyword)」。")
            point(try? frame.locate(keyword))
            return
          }
          try await Task.sleep(for: .seconds(2))
        }
        watching = false
        fail("等待超时，未检测到目标文字。")
      }
      watching = true
      return
    }
    if let request = LocalCommand.entry(raw) {
      enterText(request, spoken: spoken)
      return
    }
    if let name = LocalCommand.singleApp(line) {
      openApp(name)
      return
    }
    if let query = after("找到") ?? after("定位") ?? after("点击") {
      if query.isEmpty {
        draft = line + " "
        phase = .idle
        focusID = UUID()
        return
      }
      inspect { [self] frame in
        let box = try frame.locate(query)
        if line.hasPrefix("点击") {
          present(
            Decision(
              action: "click", message: "点击「\(query)」",
              x: Int((box.midX - frame.rect.minX) / frame.rect.width * 1000),
              y: Int((box.midY - frame.rect.minY) / frame.rect.height * 1000)), frame)
        } else {
          finish("已在 \(frame.target.name) 标出「\(query)」。")
          point(box)
        }
      }
    } else if ["向上滚动", "向下滚动"].contains(line) {
      inspect { [self] frame in
        present(Decision(action: line.contains("上") ? "up" : "down", message: line), frame)
      }
    } else if ["读取窗口", "提取文字", "识别文字", "读取屏幕"].contains(line) {
      inspect { [self] frame in
        finish(frame.text.isEmpty ? "当前窗口未识别到文字。" : frame.text)
      }
    } else {
      canOfferPilot = (try? Service(endpoint, model)) != nil
      fail(canOfferPilot
        ? "本机没识别出这个操作。可以换个说法，或选择连续模式。"
        : "本机没识别出这个操作。试试「打开计算器」或「输入 你好」。")
    }
  }

  private func enterText(_ request: LocalCommand.Entry, spoken: Bool) {
    do {
      let value = try LocalCommand.literal(request.command, spoken: spoken)
      let destination: LocalDestination?
      if let name = request.open ?? request.destination {
        let apps = candidates
        let resolved = try LocalDestination.resolve(name, candidates: apps)
        if let other = request.destination, request.open != nil,
          try LocalDestination.resolve(other, candidates: apps) != resolved {
          throw Issue("打开和填写的应用不一致，未操作。")
        }
        if case .desktop = resolved { throw Issue("请指定要填写的应用。") }
        destination = resolved
      } else {
        destination = nil
      }
      let initial = target
      schedule("正在定位输入框…") { [self] in
        try Task.checkCancellation()
        canvas.panel?.resignKey()
        var selected = initial
        if let destination {
          selected = try await launch(destination)
          try Task.checkCancellation()
        }
        guard let app = selected else { throw Issue("请先选择含有输入框的应用。") }
        target = app
        status = "正在检查 \(app.name) 的输入框…"
        let prepared = try await prepareEntry(app, value)
        try Task.checkCancellation()
        entry = prepared
        if prepared.review || !autoRun {
          decision = Decision(action: "fill", text: value)
          status = "请核对要填入 \(app.name) 的内容。只填写，不按回车。"
          phase = .review
        } else {
          completeEntry()
        }
      }
    } catch { fail(error.localizedDescription) }
  }

  private func completeEntry() {
    guard let prepared = entry else { return }
    entry = nil
    decision = nil
    canvas.panel?.resignKey()
    schedule("正在填写并核对…") { [self] in
      try Task.checkCancellation()
      uncertain = true
      do {
        try await prepared.write()
        try Task.checkCancellation()
        uncertain = false
        trail.append("填入文本")
        finish("已填入 \(target?.name ?? "输入框")，未发送。")
      } catch {
        guard !Task.isCancelled else { return }
        if error is UnverifiedEntry {
          status = error.localizedDescription
          phase = .paused
          store("需核对")
        } else {
          uncertain = false
          fail(error.localizedDescription)
        }
      }
    }
  }

  private func schedule(_ note: String, block: @escaping @MainActor () async throws -> Void) {
    cancel()
    let current = ticket
    status = note
    phase = .busy
    work = Task { @MainActor [weak self] in
      do { try await block() } catch {
        guard let self, current == self.ticket, !Task.isCancelled else { return }
        self.fail(error.localizedDescription)
      }
    }
  }
  private func inspect(resuming: Bool = false, _ handler: ((Shot) throws -> Void)? = nil) {
    guard let t = target, t.app != nil else {
      fail("请先在悬浮栏选择一个打开的应用。")
      return
    }
    schedule("正在读取 \(t.name) 的窗口…") { [self] in
      if mode != .local && connection == nil { connection = try Service(endpoint, model) }
      let frame = try await capture(t, bound, mode == .local)
      try Task.checkCancellation()
      shot = frame
      bound = frame.window
      if let handler {
        try handler(frame)
        return
      }
      if resuming, let grant, grant == scope(frame) {
        beginShared(frame)
        return
      }
      if !submitted {
        grant = nil
        status = "可拖动框选。将把图像、指令和最近操作发送至 \(connection?.url.host ?? "")。"
        if mode == .pilot {
          let apps = ([t] + additional.filter { $0.pid != t.pid }).map(\.name).joined(
            separator: "、")
          publicSearch = false
          let search = autoRun ? ActionRisk.searchTerm(goal) : nil
          let links = autoRun && BrowserVisit.browser(t.bundle) ? BrowserVisit.approved(goal) : []
          let domains = Set(links.compactMap { URL(string: $0)?.host }).sorted().joined(separator: "、")
          status =
            (archivesTask ? "本任务画面存到本机，恢复时可向当前接口回传历史画面。" : "")
            + (links.isEmpty ? "" : "允许在\(t.name)用任务中「」内的词访问 \(domains)。")
            + (search.map { "允许向\(t.name)提交搜索词「\($0)」。" } ?? "")
            + "允许 \(connection?.url.host ?? "模型") 查看 \(apps) 的窗口画面、任务和近期操作吗？"
            + (autoRun ? "最多自动执行 \(stepLimit) 步，风险操作先确认。" : "最多 \(stepLimit) 步，逐步确认。")
        }
        phase = .consent
      } else {
        predict(frame)
      }
    }
  }
  func approveShare() {
    guard phase == .consent, let frame = shot else { return }
    turn = 0
    grant = scope(frame)
    beginShared(frame)
  }
  private func beginShared(_ frame: Shot) {
    sharedTask = true
    if mode == .pilot, let service = connection {
      let job = Pilot(session: self, service: service, first: frame)
      pilot = job
      status = "正在连接连续执行引擎…"
      phase = .busy
      shot = nil
      liveFrames = 0
      reviews = 0
      let run = runPilot
      work = Task {
        do {
          try Task.checkCancellation()
          try await run(job, frame)
        } catch {
          guard job.active else { return }
          if error.localizedDescription == Service.locked {
            job.close()
            pilot = nil
            fail(Service.locked)
          } else {
            job.halt(error.localizedDescription)
          }
        }
      }
      return
    }
    submitted = true
    predict(frame)
  }
  private func predict(_ frame: Shot) {
    guard let service = connection else {
      fail("请连接视觉模型。")
      return
    }
    guard actions < 100 else {
      pause()
      status = "已达到单次 100 步上限，请核对当前进度。"
      return
    }
    schedule("正在分析 \(frame.target.name) · 第 \(actions+1) 步") { [self] in
      let scope = try Viewport(frame, selection: selection)
      let step = try await service.propose(
        goal: goal, trail: trail, image: scope.jpeg, guidance: mode == .guide)
      try Task.checkCancellation()
      present(try scope.convert(step), frame)
    }
  }
  private func present(_ next: Decision, _ frame: Shot) {
    decision = next
    status = next.message
    switch next.action {
    case "done":
      phase = .verify
      store("待核对")
    case "ask":
      pause()
      status = next.message
    case "guide":
      phase = .guide
      if let x = next.x, let y = next.y { point(try? frame.region(x, y)) }
    default:
      let key =
        "\(frame.window)|\(frame.fingerprint)|\(next.action)|\(next.x ?? -1)|\(next.y ?? -1)"
      guard loopKey != key else {
        fail("界面没有可验证的变化，已拦截重复操作。请检查目标。")
        return
      }
      phase = .review
      if let x = next.x, let y = next.y { point(try? frame.region(x, y)) }
    }
  }
  func next() {
    if mode == .festival {
      if phase == .consent {
        let run = FestivalRun(self)
        festival = run
        phase = .busy
        status = "启动独立 Chrome 窗口"
        work = Task { await run.launch() }
      } else if phase == .paused {
        festival?.resume(draft)
      }
      return
    }
    switch phase {
    case .paused:
      if uncertain {
        stop()
        return
      }
      submitted = false
      if mode == .local { local(goal, spoken: spokenInput) } else { inspect(resuming: true) }
    case .guide:
      trail.append("用户已按指引完成第 \(actions + 1) 步")
      store("进行中")
      inspect()
    case .verify: finish(status)
    case .consent: approveShare()
    case .review:
      if entry != nil { completeEntry() }
      else if let pilot { pilot.approve() }
      else { execute() }
    default: break
    }
  }
  private func execute() {
    guard let original = shot, let step = decision, let app = original.target.app else {
      fail("窗口已关闭。")
      return
    }
    let action = step.action
    let human =
      action == "fill"
      ? "填入文本"
      : action == "click" ? "点击 \(step.x ?? 0), \(step.y ?? 0)" : action == "down" ? "向下滚动" : "向上滚动"
    schedule("正在核对目标位置…") { [self] in
      if !app.isActive { app.activate(options: []) }
      try await Task.sleep(for: .milliseconds(180))
      let fresh = try await Desktop.capture(
        original.target, expected: original.window, recognize: mode == .local)
      try Task.checkCancellation()
      guard fresh.fingerprint == original.fingerprint, original.rect == fresh.rect,
        Self.similar(original.image, fresh.image)
      else { throw Issue("画面已变化，已取消这次输入。请重新观察。") }
      loopKey = "\(fresh.window)|\(fresh.fingerprint)|\(action)|\(step.x ?? -1)|\(step.y ?? -1)"
      store("需核对")
      switch action {
      case "click":
        guard let x = step.x, let y = step.y else { throw Issue("缺少点击位置。") }
        let rect = try fresh.region(x, y)
        let p = CGPoint(x: rect.midX, y: rect.midY)
        guard !obstructs(p) else { throw Issue("悬浮栏挡住了目标，请拖开后重试。") }
        try Desktop.click(fresh, p)
      case "down", "up": try Desktop.scroll(fresh, action == "down" ? -420 : 420)
      case "fill":
        guard let value = step.text else { throw Issue("没有可填入的内容。") }
        uncertain = true
        try Desktop.fill(fresh, value)
      default: throw Issue("此操作不可用。")
      }
      uncertain = true
      trail.append(human)
      store("需核对")
      try await Task.sleep(for: .milliseconds(450))
      let after = try await Desktop.capture(
        original.target, expected: original.window, recognize: mode == .local)
      try Task.checkCancellation()
      shot = after
      let changed =
        !Self.similar(after.image, fresh.image) || after.fingerprint != fresh.fingerprint
      if action != "fill" && !changed { throw Issue("已派发，未观察到变化。请核对当前状态，勿重复提交。") }
      uncertain = false
      store("待核对")
      if mode == .local {
        status = action == "fill" ? "已读回填入的文字。" : "已观察到窗口变化，请确认操作结果。"
        phase = .verify
      } else {
        predict(after)
      }
    }
  }
  static func similar(_ a: CGImage, _ b: CGImage) -> Bool {
    func thumb(_ image: CGImage) -> [UInt8] {
      var pixels = [UInt8](repeating: 0, count: 96 * 64)
      pixels.withUnsafeMutableBytes { raw in
        let ctx = CGContext(
          data: raw.baseAddress, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 96,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        ctx?.draw(image, in: CGRect(x: 0, y: 0, width: 96, height: 64))
      }
      return pixels
    }
    return zip(thumb(a), thumb(b)).filter { abs(Int($0) - Int($1)) > 12 }.count < 10
  }
  func fail(_ text: String) {
    grant = nil
    if listening && !continuousVoice { mute() }
    if draft.isEmpty && !submitted && !uncertain && actions == 0 && !goal.contains("\n更新：") {
      draft = goal
    }
    watching = false
    shot = nil
    selection = nil
    connection = nil
    point(nil)
    status = text
    phase = .problem
    store(uncertain ? "需核对" : "已中断")
  }
  func finish(_ text: String) {
    grant = nil
    if listening && !continuousVoice { mute() }
    status = text
    phase = .result
    store("已完成")
    shot = nil
    selection = nil
    connection = nil
  }
}
