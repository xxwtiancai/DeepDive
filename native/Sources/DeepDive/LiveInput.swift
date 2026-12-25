import AppKit
import MiniSkydiveKit

/// Model output is data. No raw wire commands, commands to the OS, URLs or arbitrary shortcuts.
struct LiveAction {
  let verb: String
  let args: Packet
  let x: Int
  let y: Int
  private(set) var destination: Target?
  let text: String
  let keys: [String]
  let description: String
  let physical: Bool
  let overlay: Bool

  static let navigation = [
    "tab", "shift+tab", "up", "down", "left", "right", "pageup", "pagedown", "home", "end",
  ]
  static let shortcuts = [
    "cmd+f", "cmd+l", "cmd+a", "cmd+c", "cmd+z", "cmd+s", "cmd+shift+z", "escape", "return",
    "enter", "space", "backspace",
  ]

  init(_ verb: String, _ args: Packet, apps: [Target]) throws {
    self.verb = verb
    self.args = args
    let value = (args["text"] as? String) ?? ""
    guard value.count <= 1500 else { throw Issue("文字超出操作上限。") }
    text = value
    let keys = (args["keys"] as? [String]) ?? []
    self.keys = keys
    destination = nil
    let needsPoint = ["move", "click", "right_click", "double_click", "scroll", "label", "drag"]
      .contains(verb)
    let x = args[verb == "drag" ? "x1" : "x"] as? Int ?? (needsPoint ? -1 : 500)
    let y = args[verb == "drag" ? "y1" : "y"] as? Int ?? (needsPoint ? -1 : 500)
    guard (0..<1000).contains(x), (0..<1000).contains(y) else { throw Issue("目标越界，已停止。") }
    self.x = x
    self.y = y
    overlay = ["pen", "marker", "label", "caption", "clear"].contains(verb)
    physical = !overlay && verb != "open_app"
    switch verb {
    case "move": description = "移动指针"
    case "click":
      guard (args["button"] as? String ?? "left") == "left" else { throw Issue("鼠标按键不受支持。") }
      description = "点击"
    case "right_click": description = "右键菜单"
    case "double_click": description = "双击"
    case "drag":
      guard let endX = args["x2"] as? Int, let endY = args["y2"] as? Int,
        (0..<1000).contains(endX), (0..<1000).contains(endY)
      else { throw Issue("拖动终点越界。") }
      description = "拖动到 (\(endX), \(endY))"
    case "scroll":
      guard let dx = args["dx"] as? Int, let dy = args["dy"] as? Int,
        (-1500...1500).contains(dx), (-1500...1500).contains(dy)
      else { throw Issue("滚动距离无效。") }
      description = "滚动 \(dx), \(dy)"
    case "press", "hotkey":
      let key = keys.joined(separator: "+")
      guard (Self.navigation + Self.shortcuts).contains(key) else { throw Issue("已阻止未授权快捷键。") }
      description = "按键 " + key
    case "calculate":
      description =
        "计算  "
        + (try Keypad(value)).expression.replacingOccurrences(of: "*", with: " × ")
        .replacingOccurrences(of: "+", with: " + ")
    case "type":
      guard !value.isEmpty else { throw Issue("缺少输入内容。") }
      description = "填入空白文本框"
    case "open_app":
      let hits = apps.filter {
        $0.name.localizedCaseInsensitiveCompare(value) == .orderedSame || $0.bundle == value
      }
      guard hits.count == 1 else { throw Issue("未授权应用「\(value.prefix(64))」。暂停后选择目标应用再继续。") }
      destination = hits[0]
      description = "切换至 " + hits[0].name
    case "pen", "marker", "caption", "clear", "label": description = "屏幕标注"
    default: throw Issue("不支持的动作：\(verb.prefix(32))")
    }
  }

  func location(in frame: Shot) throws -> CGPoint {
    let rect = try frame.region(x, y)
    return CGPoint(x: rect.midX, y: rect.midY)
  }

  @MainActor func automatic(in frame: Shot) -> Bool {
    switch verb {
    case "open_app", "move", "scroll": return true
    case "press", "hotkey": return Self.navigation.contains(keys.joined(separator: "+"))
    case "click":
      guard let point = try? location(in: frame), AXIsProcessTrusted() else { return false }
      var hit: AXUIElement?
      guard
        AXUIElementCopyElementAtPosition(
          AXUIElementCreateApplication(frame.target.pid),
          Float(point.x), Float(point.y), &hit) == .success, let hit
      else { return false }
      var role: CFTypeRef?
      guard AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role) == .success,
        let value = role as? String
      else { return false }
      return [
        "AXRow", "AXTab", "AXOutline", "AXScrollBar", "AXDisclosureTriangle", "AXTextField",
        "AXSearchField",
      ].contains(value)
    default: return overlay
    }
  }

  @MainActor func dispatch(on frame: Shot) async throws {
    let p = try location(in: frame)
    try Task.checkCancellation()
    try Desktop.validate(frame, p)
    let command: WireGUIAction
    switch verb {
    case "move": command = .move(x: Double(x), y: Double(y))
    case "double_click", "click", "right_click":
      command = .click(
        x: Double(x), y: Double(y), button: verb == "right_click" ? "right" : "left",
        clicks: verb == "double_click" ? 2 : 1)
    case "scroll":
      command = .scroll(
        x: Double(x), y: Double(y), dx: Int32(args["dx"] as! Int), dy: -Int32(args["dy"] as! Int))
    case "press", "hotkey": command = .press(keys: keys)
    case "type":
      try Desktop.fill(frame, text)
      return
    case "drag":
      let end = try frame.region(args["x2"] as! Int, args["y2"] as! Int)
      var current = p
      func post(_ kind: CGEventType) throws {
        guard
          let ev = CGEvent(
            mouseEventSource: nil, mouseType: kind, mouseCursorPosition: current, mouseButton: .left
          )
        else { throw Issue("拖动失败。") }
        ev.setIntegerValueField(.eventSourceUserData, value: Desktop.eventTag)
        ev.post(tap: .cghidEventTap)
      }
      try post(.leftMouseDown)
      defer { try? post(.leftMouseUp) }
      for i in 1...18 {
        try await Task.sleep(for: .milliseconds(12))
        let fraction = CGFloat(i) / 18
        let next = CGPoint(
          x: p.x + (end.midX - p.x) * fraction, y: p.y + (end.midY - p.y) * fraction)
        try Desktop.validate(frame, next)
        current = next
        try post(.leftMouseDragged)
      }
      return
    default: throw Issue("动作未授权。")
    }
    if let reason = QuartzActionExecutor().performQuartz(
      action: command, frameSize: CGSize(width: 1000, height: 1000), bounds: frame.rect)
    {
      throw Issue("未派发：\(reason)")
    }
  }
}

@MainActor final class CanvasTools {
  let overlay = OverlayController()
  weak var panel: NSWindow?
  var origin = CGPoint.zero
  var extent = CGSize.zero
  func install() {
    guard let screen = NSScreen.screens.first else { return }
    overlay.floatingBarWindow = panel
    overlay.install(on: screen)
    origin = CGPoint(x: screen.frame.minX, y: 0)
    extent = screen.frame.size
  }
  func draw() {
    install()
    overlay.toggleDrawMode()
    panel?.level =
      overlay.model.drawModeActive
      ? .init(rawValue: NSWindow.Level.screenSaver.rawValue + 1) : .floating
  }
  func clear() {
    if overlay.model.drawModeActive { overlay.setDrawMode(false) }
    overlay.clearInk()
    overlay.hideVirtualCursor()
    panel?.level = .floating
  }
  func annotate(_ action: LiveAction, in frame: Shot) throws {
    install()
    let p = try action.location(in: frame)
    let points = (action.args["points"] as? [[Double]] ?? []).prefix(500).compactMap {
      pair -> [Double]? in
      guard pair.count == 2, pair.allSatisfy({ (0...1000).contains($0) }) else { return nil }
      return [
        frame.rect.minX + frame.rect.width * pair[0] / 1000 - origin.x,
        frame.rect.minY + frame.rect.height * pair[1] / 1000 - origin.y,
      ]
    }
    overlay.applyInk(
      InkDrawInstruction(
        shape: action.verb, color: action.args["color"] as? String, ttlMs: 6000,
        text: action.text, points: points, frameWidth: extent.width, frameHeight: extent.height,
        width: min(50, max(1, action.args["width"] as? Double ?? 5)), x: p.x - origin.x,
        y: p.y - origin.y))
  }
}
