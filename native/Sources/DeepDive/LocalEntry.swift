import AppKit
import FreefallKit

/// A direct user instruction. Model-generated typing always goes through LiveAction.
@MainActor struct LocalEntry {
  final class Access {
    init(_ pid: pid_t) { ManualAccessibility.enableManualAccessibility(pid: pid) }
    deinit { ManualAccessibility.restoreManualAccessibility() }
  }
  let review: Bool
  let write: () throws -> Void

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

  static func prepare(_ target: Target, _ text: String) async throws -> LocalEntry {
    guard AXIsProcessTrusted() else { throw Issue(AppPermission.accessibilityMessage) }
    guard target.app?.isActive == true else { throw Issue("请切回\(target.name) 并点击空白输入框。") }
    let access = Access(target.pid)
    try await Task.sleep(for: .milliseconds(120))
    let app = AXNode.application(pid: target.pid)
    AXUIElementSetMessagingTimeout(app.element, 0.35)
    return try bind(target, text) { [access] in
      defer { withExtendedLifetime(access) {} }
      guard target.app?.isActive == true,
        NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
      else { throw Issue("请切回\(target.name)，点一下要填写的空白输入框后重试。") }
      guard let node = app.focused, node.pid == target.pid,
        let window = app.attr(kAXFocusedWindowAttribute),
        CFGetTypeID(window) == AXUIElementGetTypeID(),
        let owner = node.attr(kAXWindowAttribute), CFEqual(owner, window),
        let bounds = node.frame, !bounds.isEmpty,
        let rect = AXNode(window as! AXUIElement).frame,
        rect.contains(CGPoint(x: bounds.midX, y: bounds.midY))
      else { throw Issue("请在\(target.name) 中点击空白输入框，再说一次。") }
      guard
        !PasswordManagers.matches(
          bundleID: target.bundle, appName: target.name,
          title: AXNode(window as! AXUIElement).title)
      else { throw Issue("不填写密码框或密码管理器。") }
      return node
    }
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
      guard node.value == "" else { throw Issue("输入框非空或无法读取，未覆盖原内容。") }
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
      try Desktop.writeBlankField(current.element, text)
    }
  }
}
