import AppKit

/// An approved expression is entered with individual mouse events. No eval or clipboard.
struct Keypad {
  static let buttons: [Character: String] = [
    "0": "Zero", "1": "One", "2": "Two", "3": "Three", "4": "Four", "5": "Five", "6": "Six",
    "7": "Seven",
    "8": "Eight", "9": "Nine", "+": "Add", "-": "Subtract", "*": "Multiply", "/": "Divide",
    ".": "Decimal", "=": "Equals",
  ]
  let expression: String
  init(_ text: String) throws {
    var input = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(
      of: "×", with: "*"
    )
    .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-")
    if input.last == "=" { input.removeLast() }
    guard input.count <= 36,
      input.wholeMatch(of: try Regex(#"[0-9]+(?:\.[0-9]+)?(?:[+*/-][0-9]+(?:\.[0-9]+)?)+"#)) != nil
    else { throw Issue("只支持由数字和加减乘除组成的短算式。") }
    expression = input
  }

  struct Layout {
    var keys: [String: CGPoint] = [:]
    var display: String?
  }

  @MainActor static func layout(_ shot: Shot) throws -> Layout {
    guard shot.target.bundle == "com.apple.calculator",
      shot.target.app?.bundleURL?.path == "/System/Applications/Calculator.app"
    else { throw Issue("算式只允许在系统计算器中执行。") }
    let app = AXUIElementCreateApplication(shot.target.pid)
    func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      return AXUIElementCopyAttributeValue(el, key as CFString, &value) == .success ? value : nil
    }
    guard let raw = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { throw Issue("找不到计算器窗口。") }
    var result = Layout()
    var queue = [raw as! AXUIElement]
    var visited = 0
    while let el = queue.popLast(), visited < 140 {
      visited += 1
      queue += attr(el, kAXChildrenAttribute) as? [AXUIElement] ?? []
      guard let id = attr(el, kAXIdentifierAttribute) as? String else { continue }
      let prefix = "StandardInputView;value:"
      if id.hasPrefix(prefix) { result.display = String(id.dropFirst(prefix.count)) }
      guard buttons.values.contains(id), attr(el, kAXRoleAttribute) as? String == kAXButtonRole,
        let p = attr(el, kAXPositionAttribute), let z = attr(el, kAXSizeAttribute),
        CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(z) == AXValueGetTypeID()
      else { continue }
      var pt = CGPoint.zero
      var size = CGSize.zero
      guard AXValueGetValue(p as! AXValue, .cgPoint, &pt),
        AXValueGetValue(z as! AXValue, .cgSize, &size)
      else { continue }
      let center = CGPoint(x: pt.x + size.width / 2, y: pt.y + size.height / 2)
      guard shot.rect.contains(center), result.keys[id] == nil else { throw Issue("计算器按键不唯一。") }
      result.keys[id] = center
    }
    guard result.display != nil else { throw Issue("请切换至基础计算器。") }
    return result
  }
}
