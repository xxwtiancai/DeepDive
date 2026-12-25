import AppKit

/// A separate opt-in workflow. The child controls only a disposable Chrome profile.
/// Neither page content nor model responses can supply a file path or app identifier.
@MainActor final class FestivalRun {
  unowned let session: Session
  let engine = Engine()
  private var revision = 0
  private var pending: Packet?
  private var writing = false
  private let calc = "org.libreoffice.script"
  init(_ s: Session) { session = s }

  func launch() async {
    let s = session
    do {
      guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: calc) != nil else {
        throw Issue("排片需要安装 LibreOffice。")
      }
      let provider = try Service(s.endpoint, s.model)
      let token: String?
      if let temp = s.sessionToken {
        guard provider.origin == "https://api.deepseek.com/chat/completions",
          provider.model == "deepseek-flash" else { throw Issue("临时会话只支持 DeepSeek Flash。") }
        token = temp
      } else {
        token = try await Task.detached { try provider.key() }.value
      }
      guard s.festival === self, !Task.isCancelled else { return }
      engine.receive = { [weak self] data in await self?.receive(data) }
      engine.error = { [weak self] reason in self?.fail(reason) }
      try engine.start()
      engine.write(["goal": s.goal, "workflow": "festival", "token": token ?? "",
        "url": provider.origin, "model": provider.model, "metered": s.sessionToken != nil])
      if s.phase == .paused { engine.write(["kind": "pause"]) }
    } catch { fail(error.localizedDescription) }
  }

  func fail(_ reason: String) {
    guard session.festival === self else { return }
    engine.close()
    session.festival = nil
    session.fail(reason)
  }

  func resume(_ text: String) {
    let s = session
    guard s.festival === self, !writing else { return }
    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if !line.isEmpty {
      guard line.count <= 400 else { s.status = "请将修改要求缩短至 400 字以内。"; return }
      s.goal += "\n更新：" + line
      revision += 1
      s.status = "按新条件调整片单…"
      if pending != nil { pending = nil }
    }
    s.draft = ""
    s.phase = .busy
    engine.write(["kind": "continue", "change": line])
    if let packet = pending {
      pending = nil
      Task { await self.receive(packet) }
    }
  }

  func receive(_ msg: Packet) async {
    let s = session
    guard s.festival === self else { return }
    let kind = msg["kind"] as? String
    if kind == "meter" {
      if s.sessionToken != nil {
        print("meter", msg["calls"] ?? 0, msg["microCNY"] ?? 0)
        fflush(stdout)
      }
      return
    }
    if kind == "final" {
      fail(msg["problem"] as? String ?? "调研已停止。")
      return
    }
    guard msg["revision"] as? Int == revision else { return }
    if kind == "research", let label = msg["title"] as? String,
      let detail = msg["detail"] as? String
    {
      let count = msg["done"] as? Int ?? 0
      let need = msg["need"] as? Int ?? 0
      let pages = msg["pages"] as? Int ?? 0
      let queries = msg["queries"] as? Int ?? 0
      if s.sessionToken != nil {
        print("research", revision, label, detail, count, need, pages, queries)
        fflush(stdout)
      }
      if msg["event"] as? Bool == true { s.trail.append(label) }
      if s.phase == .busy {
        s.status = label + (detail.isEmpty ? "" : "  ·  " + detail)
        s.researchProgress = need == 0 ? "准备调研" : "已核对 \(count) / \(need) 部    ·    搜索 \(queries) 次    ·    访问 \(pages) 页"
      }
      return
    }
    guard kind == "workbook", !writing else { return }
    if s.phase == .paused { pending = msg; return }
    guard let encoded = msg["data"] as? String, let data = Data(base64Encoded: encoded),
      data.count < 2_000_000, data.starts(with: [80, 75, 3, 4]),
      let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: calc)
    else { fail("工作簿或 LibreOffice 不可用。"); return }
    writing = true
    s.status = "正在打开排片表与片长依据…"
    do {
      let fm = FileManager.default
      let folder = fm.homeDirectoryForCurrentUser.appendingPathComponent("DeepDive")
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      let name = "影展排片-" + UUID().uuidString.prefix(8) + ".xlsx"
      let url = folder.appendingPathComponent(name)
      try data.write(to: url, options: .withoutOverwriting)
      s.programme = url
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      config.addsToRecentItems = false
      let opened = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
      guard s.festival === self else { return }
      guard opened.bundleIdentifier == calc else { throw Issue("请手动核对工作簿。") }
      if s.sessionToken != nil {
        print("workbook", name, msg["summary"] ?? "")
        fflush(stdout)
      }
      s.festival = nil
      engine.close()
      s.finish("已生成 \(msg["count"] ?? "") 场排片表，包含每日余量、逐片来源和调研记录。\n~/DeepDive/\(name)")
    } catch { fail("请检查 ~/DeepDive 目录或 LibreOffice 是否可用。") }
  }
}
