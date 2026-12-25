import AppKit
import FreefallKit

/// A direct user instruction. Model-generated typing always goes through LiveAction.
@MainActor struct LocalEntry {
  final class Access {
    init(_ pid: pid_t) { ManualAccessibility.enableManualAccessibility(pid: pid) }
    deinit { ManualAccessibility.restoreManualAccessibility() }
  }
  let review: Bool
  let write: @MainActor () async throws -> Void

  static func needsReview(role: String, subrole: String, context: String, text: String) -> Bool {
    guard [kAXTextFieldRole, kAXTextAreaRole].contains(role),
      subrole.isEmpty || subrole == "AXStandardTextField",
      text.count <= 120, text.rangeOfCharacter(from: .controlCharacters) == nil,
      text.range(
        of: #"(?i)password|token|secret|api.key|sk-|密码|密钥|验证码|[0-9]{7,}|@"#,
        options: .regularExpression) == nil,
      context.range(
        of: #"(?i)terminal|console|shell|password|credit|payment|验证码|密码|终端|支付|银行卡"#,
        options: .regularExpression) == nil
    else { return true }
    return false
  }

  // Chromium exposes an empty contenteditable paragraph as a line break.
  // A newline in a native document, spaces, or an embedded item is user data.
  static func emptyParagraph(_ node: AXNode) -> Bool {
    guard node.role == kAXTextAreaRole, node.value == "\n",
      !(node.string("AXPlaceholderValue") ?? "").isEmpty else { return false }
    let children = node.children
    return children.count == 1 && children[0].subrole == "AXEmptyGroup"
      && children[0].children.isEmpty && (children[0].value ?? "").isEmpty
  }

  static func blank(_ node: AXNode) -> Bool {
    node.value == "" || emptyParagraph(node)
  }

  private static func inside(_ node: AXNode, window: AXNode) -> Bool {
    guard let owner = node.attr(kAXWindowAttribute), CFEqual(owner, window.element),
      let bounds = node.frame, !bounds.isEmpty, let rect = window.frame else { return false }
    return rect.contains(CGPoint(x: bounds.midX, y: bounds.midY))
  }

  private static func uniqueEditor(in window: AXNode) async throws -> AXNode? {
    var queue = [window]
    var index = 0
    var found: AXNode?
    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
    while index < queue.count {
      if index % 48 == 0 {
        await Task.yield()
        try Task.checkCancellation()
        if queue.count > 2500 || ContinuousClock.now > deadline { return nil }
      }
      let node = queue[index]
      index += 1
      if node.isSecure { return nil }
      if AXNode.textRoles.contains(node.role), node.enabled, inside(node, window: window) {
        guard found == nil else { return nil }
        found = node
      } else {
        queue += node.children
      }
    }
    guard let found, found.role == kAXTextAreaRole, found.pid == window.pid,
      !(found.string("AXPlaceholderValue") ?? "").isEmpty, blank(found) else { return nil }
    return found
  }

  static func prepare(_ target: Target, _ text: String) async throws -> LocalEntry {
    guard AXIsProcessTrusted() else { throw Issue(AppPermission.accessibilityMessage) }
    let access = Access(target.pid)
    let app = AXNode.application(pid: target.pid)
    AXUIElementSetMessagingTimeout(app.element, 0.35)
    func active() -> Bool {
      target.app?.isActive == true && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
    }
    func window() -> AXNode? {
      guard let raw = app.attr(kAXFocusedWindowAttribute),
        CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
      return AXNode(raw as! AXUIElement)
    }
    let missing = Issue("请在\(target.name) 中点击要填写的空白输入框。")
    var sawActive = false
    var attemptedFocus = false
    let deadline = ContinuousClock.now.advanced(by: .seconds(6))
    repeat {
      try await Task.sleep(for: .milliseconds(100))
      guard active() else {
        if sawActive { throw Issue("已切换应用，取消填写。") }
        continue
      }
      sawActive = true
      guard let current = window() else { continue }
      guard !PasswordManagers.matches(bundleID: target.bundle, appName: target.name, title: current.title)
      else { throw Issue("不填写密码框或密码管理器。") }
      let focused = app.focused
      if let focused, focused.isSecure { throw Issue("不填写密码框。") }
      if let focused, AXNode.textRoles.contains(focused.role) {
        return try bind(target, text) { [access] in
          defer { withExtendedLifetime(access) {} }
          guard active(), let now = window(), CFEqual(current.element, now.element),
            let node = app.focused, CFEqual(node.element, focused.element),
            inside(node, window: now) else { throw missing }
          return node
        }
      }
      if !attemptedFocus, let field = try await uniqueEditor(in: current) {
        guard active(), let now = window(), CFEqual(now.element, current.element),
          inside(field, window: now), blank(field) else { throw missing }
        if let node = app.focused, node.isSecure || AXNode.textRoles.contains(node.role) { continue }
        attemptedFocus = true
        AXUIElementSetAttributeValue(field.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      }
      try await Task.sleep(for: .milliseconds(150))
    } while ContinuousClock.now < deadline
    throw missing
  }

  static func bind(_ target: Target, _ text: String, resolve: @escaping () throws -> AXNode) throws
    -> LocalEntry
  {
    func focused() throws -> AXNode {
      let node = try resolve()
      guard node.pid == target.pid else { throw Issue("目标应用已改变，未填写。") }
      guard !node.isSecure else { throw Issue("不填写密码框。") }
      guard node.enabled, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(node.role)
      else { throw Issue("请先点击\(target.name) 中的输入框，再试一次。") }
      guard blank(node) else { throw Issue("输入框非空或无法读取，未覆盖原内容。") }
      return node
    }

    let field = try focused()
    let context = [
      target.bundle, field.title, field.label, field.identifier,
      field.string("AXPlaceholderValue") ?? "",
    ].joined(separator: " ")
    let review =
      !ElementContext.inheritedDialogText(field).isEmpty
      || needsReview(role: field.role, subrole: field.subrole, context: context, text: text)
    let role = field.role
    let subrole = field.subrole
    return LocalEntry(review: review) {
      let current = try focused()
      guard CFEqual(current.element, field.element), current.role == role,
        current.subrole == subrole
      else { throw Issue("输入焦点已改变，未填写。") }
      guard emptyParagraph(current) else {
        try Desktop.writeBlankField(current.element, text)
        return
      }
      // Electron may advertise writable AXValue and AXSelectedText while
      // ignoring both. Dispatch once, then read back each prefix before more.
      guard let chunks = UnicodeInput.chunks(text) else {
        throw Issue("此编辑器只能直接填写单行文字。")
      }
      var expected = ""
      func stillFocused() -> Bool {
        guard let live = try? resolve(), live.pid == target.pid, live.enabled, !live.isSecure,
          CFEqual(live.element, field.element), live.role == role, live.subrole == subrole
        else { return false }
        return true
      }
      func matches() -> Bool {
        guard let actual = field.value else { return false }
        return actual == expected || actual == expected + "\n"
      }
      for chunk in chunks {
        guard !Task.isCancelled, stillFocused(), expected.isEmpty ? emptyParagraph(field) : matches(),
          UnicodeInput.post(chunk, to: target.pid, tag: Desktop.eventTag) else {
          throw UnverifiedEntry()
        }
        expected += chunk
        for _ in 0..<18 {
          try await Task.sleep(for: .milliseconds(35))
          guard stillFocused() else { throw UnverifiedEntry() }
          if matches() { break }
        }
        guard matches() else { throw UnverifiedEntry() }
      }
    }
  }
}
