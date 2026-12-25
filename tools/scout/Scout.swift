import AppKit
import WebKit

/// A small signed-out browser for searching public GitHub repositories.
/// The results and repository pages are served by GitHub, without scripts injected by Scout.
@main @MainActor final class Scout: NSObject, NSApplicationDelegate, WKNavigationDelegate {
  let field = NSSearchField()
  let status = NSTextField(labelWithString: "github.com   /   按 Star 数排序")
  let web: WKWebView
  let window = NSWindow(
    contentRect: NSRect(x: 126, y: 145, width: 950, height: 770),
    styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)

  override init() {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    web = WKWebView(frame: .zero, configuration: config)
    super.init()
  }

  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = Scout()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    window.title = "Scout  ·  GitHub 仓库搜索"
    window.appearance = NSAppearance(named: .darkAqua)
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 760, height: 500)
    let frame = window.contentView!
    if let screen = NSScreen.main?.visibleFrame {
      window.setFrame(
        NSRect(
          x: screen.minX + 60, y: screen.minY + max(0, (screen.height - 800) / 2),
          width: min(950, screen.width - 80), height: min(800, screen.height)), display: false)
    }
    web.navigationDelegate = self
    web.allowsBackForwardNavigationGestures = true
    web.underPageBackgroundColor = .windowBackgroundColor
    field.placeholderString = "输入关键词，搜索 GitHub 公开仓库"
    field.font = .systemFont(ofSize: 17)
    field.controlSize = .large
    field.sendsWholeSearchString = true
    field.target = self
    field.action = #selector(search)
    let button = NSButton(title: "搜索", target: self, action: #selector(search))
    button.bezelStyle = .rounded
    button.controlSize = .large
    button.contentTintColor = .controlAccentColor
    let back = NSButton(
      image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "返回")!,
      target: self, action: #selector(goBack))
    back.isBordered = false
    let stack = NSStackView(views: [back, field, button])
    stack.spacing = 15
    status.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
    status.textColor = .secondaryLabelColor
    status.lineBreakMode = .byTruncatingTail
    for view in [stack, status, web] {
      view.translatesAutoresizingMaskIntoConstraints = false
      frame.addSubview(view)
    }
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: frame.topAnchor, constant: 10),
      stack.leadingAnchor.constraint(equalTo: frame.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: frame.trailingAnchor, constant: -20),
      button.widthAnchor.constraint(equalToConstant: 88),
      field.heightAnchor.constraint(equalToConstant: 34),
      status.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 8),
      status.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
      status.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
      web.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 10),
      web.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
      web.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
      web.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
    ])
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    window.makeFirstResponder(field)
    if !CommandLine.arguments.contains("--offline") {
      web.load(URLRequest(url: URL(string: "https://github.com/search")!))
    }
  }
  @objc func goBack() { web.goBack() }
  @objc func search() {
    let term = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty, term.count <= 120 else { return }
    var url = URLComponents(string: "https://github.com/search")!
    url.queryItems = [
      URLQueryItem(name: "q", value: term), URLQueryItem(name: "type", value: "repositories"),
      URLQueryItem(name: "s", value: "stars"), URLQueryItem(name: "o", value: "desc"),
    ]
    if let query = url.percentEncodedQuery {
      url.percentEncodedQuery = query.replacingOccurrences(of: "+", with: "%2B")
    }
    guard let endpoint = url.url else { return }
    web.load(URLRequest(url: endpoint))
  }
  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard !CommandLine.arguments.contains("--offline") else { return decisionHandler(.cancel) }
    let url = action.request.url
    decisionHandler(
      url?.scheme == "https" && url?.host == "github.com" && action.request.httpMethod == "GET"
        ? .allow : .cancel)
  }
  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    status.stringValue = "正在载入 github.com …"
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if webView.url?.path == "/search", webView.url?.query == nil {
      window.makeFirstResponder(field)
    }
    status.stringValue = (webView.url?.absoluteString.removingPercentEncoding ?? "https://github.com")
      + (webView.url?.query?.contains("s=stars") == true ? "     ·     按 Star 数排序" : "")
  }
  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    if (error as NSError).code != NSURLErrorCancelled {
      status.stringValue = error.localizedDescription
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
