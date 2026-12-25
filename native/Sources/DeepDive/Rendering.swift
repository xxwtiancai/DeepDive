import SwiftUI

@MainActor func renderIcon() {
  let root = URL(fileURLWithPath: CommandLine.arguments.last!)
  try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  for n in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
      let renderer = ImageRenderer(content: AppSymbol())
      renderer.scale = CGFloat(n * density) / 1024
      let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
      let url = root.appendingPathComponent("icon_\(n)x\(n)\(density == 1 ? "":"@2x").png")
      try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
  }
}

extension DesktopApp {
  func preview() async {
    let root = URL(fileURLWithPath: CommandLine.arguments.last!)
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    s.records = []
    s.remember = false
    s.endpoint = ""
    s.model = ""
    s.reviewModel = ""
    s.target = Target(
      NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        ?? .current)
    for item in ["bar", "tools", "pilot", "waiting", "settings", "provider", "history"] {
      if item == "tools" { s.phase = .home }
      if item == "pilot" { s.mode = .pilot }
      if item == "settings" {
        s.phase = .idle
        showLibrary(section: 1)
      }
      if item == "waiting" {
        s.mode = .local
        s.phase = .busy
        s.status = "正在读取当前窗口…"
        s.goal = "提取文字"
      }
      if item == "provider" { showLibrary(section: 2) }
      if item == "history" { showLibrary(section: 0) }
      try? await Task.sleep(for: .milliseconds(420))
      fit()
      let window: NSWindow = preferences ?? panel
      window.displayIfNeeded()
      let view = window.contentView!
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
      view.effectiveAppearance.performAsCurrentDrawingAppearance {
        view.cacheDisplay(in: view.bounds, to: rep)
      }
      let url = root.appendingPathComponent(item + ".png")
      try! rep.representation(using: .png, properties: [:])!.write(to: url)
      print(item, window.frame, view.bounds)
    }
    NSApp.terminate(nil)
  }
}
