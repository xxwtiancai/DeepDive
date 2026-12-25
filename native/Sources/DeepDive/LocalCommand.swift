import AppKit

/// Normalize the command, never the text the user wants typed.
enum LocalCommand {
  private static func addressed(_ text: String) -> String {
    var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    for filler in ["哦，", "嗯，", "好的，"] where line.hasPrefix(filler) {
      line = line.dropFirst(filler.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    for prefix in ["麻烦", "请", "你", "帮我", "给我"] where line.hasPrefix(prefix) {
      line = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
      if line.first == "，" || line.first == "," {
        line = line.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    return line
  }

  static func clean(_ text: String) -> String {
    var line = addressed(text)
    // Only match a complete instruction addressed to the current field.
    // Never treat a named destination (e.g. a different app) as the focus.
    if let range = line.range(
      of: #"^(?:在|往|向)?(?:当前|这个|已聚焦的|下面的)?(?:输入框|文本框|对话框|聊天框)(?:中|里|内)?(?:麻烦|请|你|帮我|给我|[，, ])*(?:输入|填入|键入|写入|打出)"#,
      options: .regularExpression)
    {
      return "输入" + line[range.upperBound...]
    }
    if line.hasPrefix("输入") { return line }
    let endings = CharacterSet(charactersIn: "。，！？!?.,").union(.whitespacesAndNewlines)
    while let last = line.unicodeScalars.last, endings.contains(last) { line.removeLast() }
    return line
  }

  /// Match only an application switch followed by a single field edit.
  /// Keep application names separate until both resolve to the same destination.
  struct Entry {
    let open: String?
    let destination: String?
    let command: String
  }

  static func entry(_ raw: String) -> Entry? {
    let line = addressed(raw)
    let command = clean(raw)
    if command.hasPrefix("输入") {
      return Entry(open: nil, destination: nil, command: command)
    }
    let app = #"([^，,。；;！？!?\n]{1,100}?)"#
    let open = #"(?:(?:打开|切换到)(?:一下)?\s*"# + app
      + #"\s*(?:[，,。；;]\s*(?:然后|接着|再|并且|并)?|然后|接着|并且|再|并|后|\s+)[，, ]*)?"#
    let field = #"(?:输入框|文本框|聊天框|对话框|消息框|编辑框)"#
    let inApp = #"(?:(?:在|往|向)\s*"# + app
      + #"\s*(?:的|里|中|内)?\s*"# + field + #"(?:里|中|内)?|(?:在|往|向)\s*"# + app
      + #"\s*(?:里|中|内)|(?:在|往|向)?(?:当前|这个)?"# + field + #"(?:里|中|内)?)?"#
    let pattern = "^" + open + inApp
      + #"[，, ]*(?:请|帮我|给我|麻烦|你)*(?:输入|填入|键入|写入|打出)"#
    guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(
      in: line, range: NSRange(line.startIndex..., in: line)),
      let prefix = Range(match.range, in: line) else { return nil }
    func name(_ index: Int) -> String? {
      guard let range = Range(match.range(at: index), in: line) else { return nil }
      let value = line[range].trimmingCharacters(in:
        CharacterSet(charactersIn: "「」“”\"'").union(.whitespacesAndNewlines))
      return value.isEmpty ? nil : value
    }
    let opened = name(1)
    let named = name(2) ?? name(3)
    guard opened != nil || named != nil else { return nil }
    return Entry(open: opened, destination: named, command: "输入" + line[prefix.upperBound...])
  }

  static func literal(_ command: String, spoken: Bool) throws -> String {
    var value = command.dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
    // Only strip speech scaffolding outside quotes. Typed literals stay verbatim.
    if spoken, let prefix = value.range(of: #"^(?:着|一下)?[，,]\s*"#, options: .regularExpression) {
      value.removeSubrange(prefix)
    }
    if value.hasPrefix("：") || value.hasPrefix(":") {
      value = value.dropFirst().trimmingCharacters(in: .whitespaces)
    }
    let quotes: [Character: Character] = [
      "“": "”", "「": "」", "『": "』", "\"": "\"", "‘": "’", "'": "'",
    ]
    if let first = value.first, let end = quotes[first] {
      guard let i = value.dropFirst().firstIndex(of: end),
        value[value.index(after: i)...].allSatisfy({ $0.isWhitespace || "。！？.!?".contains($0) })
      else { throw Issue("请用一对引号标明要填入的文字。填入不会发送。") }
      value = String(value[value.index(after: value.startIndex)..<i])
    } else {
      if spoken && value.last == "。" { value.removeLast() }
      if value.range(of: #"然后|并且|并发送|并提交|再点击|再发送|[，,]发送"#, options: .regularExpression) != nil {
        throw Issue("请先用引号标明要填入的内容。发送或提交需要单独操作。")
      }
    }
    guard (1...1000).contains(value.count),
      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw Issue("请指定要填入的文字，最多 1000 字。") }
    return value
  }

  static func greeting(_ raw: String) -> Bool {
    raw.range(of: #"^(?:(?:你好|您好|在吗|你在吗|听得到吗|能听到吗|喂|嗨|hello|hi)[，,。.!！?？\s]*)+$"#,
              options: [.regularExpression, .caseInsensitive]) != nil
  }

  // Adapted from MiniSkydive actions/parser.py match_instant_clear.
  static func clearsInk(_ line: String) -> Bool {
    line.range(
      of: #"^(?:(?:清除|清空|清屏|擦掉|清掉|删掉)(?:一下)?(?:这朵花|这幅画|屏幕上的画|画笔|涂鸦|字幕|标注|画)|(?:please\s+)?clear\s+(?:the\s+)?(?:ink|drawing|overlay|captions|flower))(?:一下)?$"#,
      options: [.regularExpression, .caseInsensitive]) != nil
  }

  static func circle(_ line: String) -> Bool {
    line.range(
      of: #"^(?:(?:在|往)?(?:屏幕|桌面)(?:上)?(?:正?中(?:央|间)|中心)?[，, ]*(?:帮我|给我)?)?画(?:一?个)?(?:圆圈|圈|圆形|圆)$"#,
      options: .regularExpression) != nil
  }

  static func direct(_ line: String) -> Bool {
    if line.hasPrefix("输入") || singleApp(line) != nil || circle(line) || clearsInk(line) {
      return true
    }
    return ["向上滚动", "向下滚动", "读取窗口", "提取文字", "识别文字", "读取屏幕"].contains(line)
  }

  static func singleApp(_ line: String) -> String? {
    guard let name = destination(line), !name.contains("然后"), !name.contains("并"),
      !name.contains("，")
    else { return nil }
    return name
  }

  static func destination(_ command: String) -> String? {
    for prefix in ["打开", "切换到"] where command.hasPrefix(prefix) {
      var name = command.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
      if name.hasPrefix("一下") { name = String(name.dropFirst(2)) }
      return name.trimmingCharacters(
        in: CharacterSet(charactersIn: "「」“”\"'").union(.whitespacesAndNewlines))
    }
    return nil
  }
}

enum LocalDestination: Equatable {
  case running(Target)
  case application(URL)
  case desktop(URL)

  @MainActor private static let aliases: [String: String] = {
    let file = Engine.script.deletingLastPathComponent().appendingPathComponent(
      "miniskydive/actions/apps.json")
    guard let data = try? Data(contentsOf: file),
      let table = try? JSONDecoder().decode([String: String].self, from: data)
    else { return [:] }
    return table
  }()

  // Speech often inserts spaces between parts of a product name. Only accept
  // a unique whole-name match. Never interpret a transcript as a path or URL.
  static func key(_ name: String) -> String {
    name.lowercased().filter { !$0.isWhitespace }
  }

  @MainActor static func resolve(_ name: String, candidates: [Target]) throws -> Self {
    let fm = FileManager.default
    if ["桌面", "桌面文件夹", "desktop"].contains(name.lowercased()),
      let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask).first
    {
      return .desktop(desktop)
    }
    guard !name.isEmpty, name.count <= 100, !name.contains("/") else {
      throw Issue("请说出要打开的应用名称，或选择「连续」执行多步任务。")
    }
    let canonical = aliases[name.lowercased()] ?? (name == "文本编辑" ? "TextEdit" : name)
    let keys = Set([key(name), key(canonical)])
    let running = candidates.filter { keys.contains(key($0.name)) }
    let ambiguous = Issue("有多个同名应用，请先在悬浮栏选择目标。")
    guard running.count <= 1 else { throw ambiguous }
    if let app = running.first { return .running(app) }
    if canonical == "Finder",
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
    {
      return .application(url)
    }
    let roots = [
      "/Applications", "/Applications/Utilities", "/System/Applications",
      "/System/Applications/Utilities",
      fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
    ]
    var matches = Set<URL>()
    for root in roots {
      let entries = (try? fm.contentsOfDirectory(atPath: root)) ?? []
      for entry in entries
      where entry.hasSuffix(".app") && keys.contains(key(String(entry.dropLast(4)))) {
        let url = URL(fileURLWithPath: root).appendingPathComponent(entry, isDirectory: true)
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
          Bundle(url: url)?.bundleIdentifier != nil
        else { continue }
        matches.insert(url)
      }
    }
    guard matches.count <= 1 else { throw ambiguous }
    guard let url = matches.first else {
      throw Issue("未找到「\(name)」。请修改应用名，多步任务可选择「连续」。")
    }
    return .application(url)
  }

  @MainActor func open() async throws -> Target? {
    switch self {
    case .running(let app):
      guard let running = app.app, running.isActive || running.activate(options: []) else {
        throw Issue("应用未切换到前台。")
      }
      return app
    case .application(let url):
      return Target(try await NSWorkspace.shared.openApplication(at: url, configuration: .init()))
    case .desktop(let folder):
      guard NSWorkspace.shared.open(folder) else { throw Issue("无法在访达中打开桌面。") }
      return NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
        .first.map(Target.init)
    }
  }
}
