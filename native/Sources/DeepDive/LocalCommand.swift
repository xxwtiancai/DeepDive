import AppKit

/// Normalize the command, never the text the user wants typed.
enum LocalCommand {
  static func clean(_ text: String) -> String {
    var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["麻烦", "请", "你", "帮我", "给我"] where line.hasPrefix(prefix) {
      line = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    if line.hasPrefix("输入") { return line }
    let endings = CharacterSet(charactersIn: "。，！？!?.,").union(.whitespacesAndNewlines)
    while let last = line.unicodeScalars.last, endings.contains(last) { line.removeLast() }
    return line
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

enum LocalDestination {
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
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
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
