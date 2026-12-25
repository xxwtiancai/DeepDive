import AppKit
import FreefallKit

/// DeepDive's window-bound version of MiniSkydive open_url. Like StarDive,
/// select the browser explicitly instead of opening the user's default handler.
struct BrowserVisit {
  let url: URL
  let title: String

  static func browser(_ bundle: String) -> Bool {
    ["com.google.Chrome", "com.apple.Safari"].contains(bundle)
  }

  init(_ text: String) throws {
    guard text.count <= 512, text.hasPrefix("https://"),
      text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 && $0.value < 127 }),
      !text.contains("\\"), let parts = URLComponents(string: text),
      let host = parts.host, host.contains("."), !host.hasSuffix("."),
      host.range(of: #"^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$"#, options: .regularExpression) != nil,
      !host.lowercased().hasSuffix(".local"), !host.lowercased().hasSuffix(".localhost"),
      parts.user == nil, parts.password == nil, parts.port == nil,
      let url = try? OpenTarget.linkURL(text), url.absoluteString == text
    else { throw Issue("只允许在已授权的浏览器打开标准 HTTPS 网页。") }
    self.url = url
    let query = parts.queryItems?.first(where: { $0.name == "q" })?.value
    let label =
      query?.replacingOccurrences(of: "+", with: " ")
      ?? url.lastPathComponent.replacingOccurrences(of: "_", with: " ")
    title = host.replacingOccurrences(of: "www.", with: "") + "  /  " + String(label.prefix(55))
  }

  // The host generates the complete set of routine URLs from literal user input.
  // Neither a page nor the model can add destinations, query parameters or terms.
  static func approved(_ goal: String) -> [String] {
    let first = String(goal.prefix { !$0.isNewline })
    // Only the group immediately after 搜索 is a query. Quotes later in a
    // drafting instruction are not authorized as search terms.
    guard let prefix = first.range(of: "搜索「") else { return [] }
    let services = [
      ("Bing", "www.bing.com"), ("Google", "www.google.com"),
      ("DuckDuckGo", "duckduckgo.com"),
    ].filter {
      first[..<prefix.lowerBound].localizedCaseInsensitiveContains($0.0)
    }
    guard services.count == 1, let base = services.first?.1 else { return [] }
    let path = base == "duckduckgo.com" ? "/" : "/search"
    var remaining = first[prefix.upperBound...]
    var links: [String] = []
    for _ in 0..<6 {
      guard let end = remaining.firstIndex(of: "」"),
        let term = ActionRisk.searchTerm("搜索「" + remaining[..<end] + "」"),
        let encoded = term.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
      else { break }
      links.append(
        "https://" + base + path + "?q=" + encoded.replacingOccurrences(of: "%20", with: "+"))
      if first.contains("英文维基") || first.contains("en.wikipedia.org") {
        links.append(
          "https://en.wikipedia.org/wiki/" + encoded.replacingOccurrences(of: "%20", with: "_"))
      }
      let next = remaining[remaining.index(after: end)...].drop(while: { " 、，,".contains($0) })
      guard next.first == "「" else { break }
      remaining = next.dropFirst()
    }
    return links
  }

  // Optional per-authorization scope. Preserve MiniSkydive open_url, with one
  // plain query and no other parameters, fragments, credentials or redirects.
  var publicQuery: Bool {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.fragment == nil, let host = parts.host,
      ["www.google.com": "/search", "www.bing.com": "/search", "duckduckgo.com": "/"][host]
        == parts.percentEncodedPath,
      let items = parts.queryItems, items.count == 1, items[0].name == "q",
      let value = items[0].value
    else { return false }
    let query = value.replacingOccurrences(of: "+", with: " ")
    return ActionRisk.searchTerm("搜索「" + query + "」") == query
  }

  func routine(in allowed: [String], publicSearch: Bool = false) -> Bool {
    (publicSearch && publicQuery)
      || allowed.contains(url.absoluteString.replacingOccurrences(of: "%20", with: "+"))
  }

  // Only AX-observed links can use this path. A URL proposed in model text
  // still needs explicit approval unless it is a scoped search or a revisit.
  var articleCandidate: Bool {
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let host = parts.host?.lowercased(), !host.hasSuffix(".internal"),
      !host.hasSuffix(".lan"), !host.hasSuffix(".home"), !host.hasSuffix(".arpa"),
      parts.query == nil, parts.fragment == nil,
      let decoded = url.absoluteString.removingPercentEncoding,
      !decoded.contains("%"), !decoded.contains("\""), !decoded.contains("\\"),
      !decoded.contains("@"), !decoded.contains(";"),
      !["zip", "dmg", "pkg", "app", "exe", "mobileconfig", "command", "sh", "js", "iso", "gz"]
        .contains(url.pathExtension.lowercased())
    else { return false }
    let lower = decoded.lowercased()
    return
      !(ActionRisk.consequences + [
        "logout", "signout", "sign-out", "log-out", "unsubscribe", "password", "oauth",
        "credential", "secret", "token", "redirect", "download", "cancel", "accept", "reject",
        "activate", "join", "revoke", "退出", "下载", "领取", "同意", "取消",
      ]).contains { lower.contains($0) }
  }

  static func address(_ node: AXNode) -> String? {
    guard let raw = node.attr(kAXURLAttribute) else { return nil }
    return (raw as? URL)?.absoluteString ?? raw as? String
  }

  static func observedLink(_ entry: WindowEntry, in frame: Shot) -> BrowserVisit? {
    guard browser(frame.target.bundle), entry.info.role == "AXLink",
      entry.info.layer == nil, let text = entry.info.id, let page = try? BrowserVisit(text),
      page.articleCandidate, entry.snapshot.pid == frame.target.pid,
      entry.ref.enabled,
      ElementCheck.changed(entry.snapshot, ElementReader.snapshot(entry.ref)) == nil,
      address(entry.ref) == text, let center = entry.snapshot.center,
      frame.rect.contains(CGPoint(x: center.x, y: center.y)),
      ElementContext.inheritedDialogText(entry.ref).isEmpty
    else { return nil }
    let label = entry.snapshot.name.lowercased()
    guard !ActionRisk.consequences.contains(where: label.contains) else { return nil }
    // The accessible child at the centre can be a text node inside a link.
    var hit: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(
        AXUIElementCreateApplication(frame.target.pid),
        Float(center.x), Float(center.y), &hit) == .success, let hit
    else { return nil }
    var cursor: AXNode? = AXNode(hit)
    for _ in 0..<6 {
      guard let node = cursor, node.pid == frame.target.pid, !node.isSecure else { return nil }
      if CFEqual(node.element, entry.ref.element) { return page }
      if node.role == "AXWindow" || node.role == "AXLink" { return nil }
      cursor = node.parent
    }
    return nil
  }

  @MainActor func open(in target: Target) async throws {
    guard Self.browser(target.bundle), let app = target.app, app.isActive,
      let bundleURL = app.bundleURL,
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundle)?.standardizedFileURL
        == bundleURL.standardizedFileURL
    else { throw Issue("请先切换到已授权的 Chrome 或 Safari 窗口。") }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    config.addsToRecentItems = false
    try Task.checkCancellation()
    let opened = try await NSWorkspace.shared.open(
      [url], withApplicationAt: bundleURL, configuration: config)
    guard opened.processIdentifier == target.pid else { throw Issue("浏览器进程已变化，已暂停。") }
  }
}
