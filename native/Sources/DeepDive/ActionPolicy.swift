import AppKit
import FreefallKit

/// Local decisions use the authorized process and the live accessibility tree.
/// A model-supplied label or assertion of safety cannot grant permission.
enum ActionRisk: Equatable {
  case routine
  case review(String)
  case blocked(String)

  static let consequences = [
    "send", "submit", "delete", "remove", "trash", "erase", "pay", "purchase", "buy",
    "checkout", "order", "transfer", "post", "publish", "share", "upload", "invite",
    "allow", "authorize", "install", "password", "security", "sign in", "save", "replace",
    "overwrite", "discard", "unsubscribe", "subscribe", "grant", "reset", "confirm", "execute",
    "发送", "提交", "删除", "移除", "清空", "废纸篓", "抹掉", "支付", "付款", "购买", "转账", "下单", "订阅",
    "发布", "分享", "共享", "上传", "邀请", "授权", "允许", "安装", "密码", "安全", "登录", "保存", "替换", "覆盖",
    "放弃", "重置", "确认", "执行", "运行", "退出",
  ]
  static let navigationButtons: Set<String> = [
    "back", "forward", "previous page", "next page", "search", "find", "find next",
    "zoom in", "zoom out", "show sidebar", "hide sidebar", "expand", "collapse",
    "返回", "后退", "前进", "上一页", "下一页", "搜索", "查找", "查找下一个", "放大", "缩小", "显示边栏", "隐藏边栏",
    "展开", "折叠",
  ]

  static func click(role: String, labels: [String], secure: Bool = false) -> Self {
    if secure { return .blocked("不操作密码输入框。") }
    let names = labels.map {
      $0.folding(
        options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")
      )
      .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    if let match = names.first(where: { name in consequences.contains { name.contains($0) } }) {
      return .review("「\(match.prefix(44))」可能改变数据、权限或对外提交。")
    }
    switch role {
    case "AXRow", "AXTab", "AXOutline", "AXScrollBar", "AXDisclosureTriangle",
      "AXTextField", "AXTextArea", "AXSearchField":
      return .routine
    case "AXButton", "AXLink", "AXMenuItem":
      if let primary = names.first, navigationButtons.contains(primary) { return .routine }
    default: break
    }
    return .review("不能确定此控件的操作后果，请核对目标。")
  }

  // Only a literal in the user's initial instruction can be approved in advance.
  // Never infer a query from a web page, a model proposal or an earlier run.
  static func searchTerm(_ goal: String) -> String? {
    guard goal.hasPrefix("搜索「"), !goal.contains("\n"),
      let end = goal.firstIndex(of: "」")
    else { return nil }
    let term = String(goal[..<end].dropFirst(3))
    guard (1...40).contains(term.count),
      term.trimmingCharacters(in: .whitespaces) == term,
      term.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }),
      input(
        role: kAXTextFieldRole, subrole: kAXSearchFieldSubrole, empty: true, textEdit: false,
        text: term, approvedTerm: term) == .routine
    else { return nil }
    return term
  }

  static func input(
    role: String, subrole: String, empty: Bool, textEdit: Bool, text: String,
    localSearch: Bool = false, approvedTerm: String? = nil
  )
    -> Self
  {
    if subrole == kAXSecureTextFieldSubrole { return .blocked("不允许填写密码框。") }
    guard empty else { return .blocked("输入框非空或无法读取，已阻止覆盖。") }
    guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) else {
      return .blocked("焦点不在普通输入框。")
    }
    if textEdit && role == kAXTextAreaRole { return .routine }
    if localSearch || approvedTerm == text, subrole == kAXSearchFieldSubrole,
      role == kAXTextFieldRole,
      text.rangeOfCharacter(from: .controlCharacters) == nil,
      text.count <= 120, !text.contains("@"),
      text.range(
        of: #"(?i)(password|secret|token|api.key|sk-|密码|密钥|验证码|[0-9]{7,})"#,
        options: .regularExpression) == nil
    {
      return .routine
    }
    return .review("此输入可能被应用保存或发送，请核对内容。")
  }

  // Freefall safety/gate.py editor_text_area, limited to document apps.
  static func documentReturn(bundle: String, role: String, context: [String]) -> Bool {
    guard ["com.apple.notes", "com.apple.textedit", "com.apple.iwork.pages",
      "com.microsoft.word", "md.obsidian", "net.shinyfrog.bear"].contains(bundle.lowercased()),
      role == "AXTextArea" else { return false }
    let near = context.joined(separator: " ").replacingOccurrences(of: "_", with: " ")
    return near.range(of: #"(?i)\b(chat|message|reply|comment|ask|prompt|agent|composer|copilot|assistant|send|question|post|write|input|terminal|console|shell|bash|zsh|fish|powershell|pwsh|cmd|ssh|tty)\b|评论|聊天|回复|发送|终端|对话|助手|提问"#,
      options: .regularExpression) == nil
  }

  static func keys(_ keys: [String], bundle: String = "") -> Self {
    let key = keys.joined(separator: "+")
    if LiveAction.navigation.contains(key) || key == "cmd+f" { return .routine }
    // Finder binds Command-L to Make Alias. Only treat it as address bar navigation in browsers.
    if key == "cmd+l",
      ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac"]
        .contains(bundle)
    {
      return .routine
    }
    return .review("该按键可能提交、改写数据或影响剪贴板。")
  }
}

struct ActionCheck {
  let risk: ActionRisk
  var control: AXUIElement?
  var identity: [String] = []

  static func attr(_ object: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(object, name as CFString, &value) == .success
      ? value : nil
  }

  @MainActor static func isTextEdit(_ frame: Shot) -> Bool {
    frame.target.bundle == "com.apple.TextEdit"
      && frame.target.app?.bundleURL?.path == "/System/Applications/TextEdit.app"
  }

  // Observation only. The input gate checks the live control again before dispatch.
  static func secureFocus(_ target: Target) -> Bool {
    guard let raw = attr(AXUIElementCreateApplication(target.pid), kAXFocusedUIElementAttribute),
      CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { return false }
    let element = raw as! AXUIElement
    return ElementContext.isSecure(
      role: attr(element, kAXRoleAttribute) as? String ?? "",
      subrole: attr(element, kAXSubroleAttribute) as? String ?? "")
  }

  @MainActor static func focusedBlankEditor(_ frame: Shot) -> Bool {
    guard isTextEdit(frame),
      let raw = attr(AXUIElementCreateApplication(frame.target.pid), kAXFocusedUIElementAttribute),
      CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { return false }
    let element = raw as! AXUIElement
    return attr(element, kAXRoleAttribute) as? String == kAXTextAreaRole
      && attr(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole
      && attr(element, kAXValueAttribute) as? String == ""
  }

  func sameTarget(as other: Self) -> Bool {
    guard identity == other.identity, risk == other.risk else { return false }
    switch (control, other.control) {
    case (nil, nil): return true
    case (let a?, let b?): return CFEqual(a, b)
    default: return false
    }
  }
}

extension LiveAction {
  @MainActor func assess(in frame: Shot, approvedTerm: String? = nil, allowedURLs: [String] = [], publicSearch: Bool = false) throws -> ActionCheck {
    switch verb {
    case "open_app", "move", "scroll": return ActionCheck(risk: .routine)
    case "open_url":
      guard BrowserVisit.browser(frame.target.bundle) else { throw Issue("请先选择 Chrome 或 Safari。") }
      let visit = try BrowserVisit(text)
      return ActionCheck(risk: visit.routine(in: allowedURLs, publicSearch: publicSearch) ? .routine : .review("请核对完整网址"))
    case "calculate":
      guard try Keypad.layout(frame).display == "0" else { throw Issue("请先将系统计算器归零。") }
      return ActionCheck(risk: .routine)
    case "press", "hotkey":
      if LiveAction.browserKeys.contains(keys.joined(separator: "+")) {
        guard BrowserVisit.browser(frame.target.bundle) else { throw Issue("只能在已授权浏览器中切换页面。") }
        if keys == ["cmd", "r"] { return ActionCheck(risk: .review("刷新可能重新提交表单")) }
        return ActionCheck(risk: publicSearch ? .routine : .review("切换浏览器页面"))
      }
      if ActionRisk.keys(keys, bundle: frame.target.bundle) == .routine {
        return ActionCheck(risk: .routine)
      }
    case "drag": return ActionCheck(risk: .review("拖动可能移动或替换项目。"))
    case "type", "click", "double_click", "right_click": break
    default: return ActionCheck(risk: overlay ? .routine : .blocked("未授权的操作。"))
    }

    let app = AXUIElementCreateApplication(frame.target.pid)
    let element: AXUIElement
    if verb == "type" || verb == "press" || verb == "hotkey" {
      guard let raw = ActionCheck.attr(app, kAXFocusedUIElementAttribute),
        CFGetTypeID(raw) == AXUIElementGetTypeID()
      else { throw Issue("请先聚焦普通文本框。") }
      element = raw as! AXUIElement
    } else {
      let pt = try location(in: frame)
      var hit: AXUIElement?
      guard AXUIElementCopyElementAtPosition(app, Float(pt.x), Float(pt.y), &hit) == .success,
        let hit
      else { return ActionCheck(risk: .review("无法识别此位置的控件。")) }
      element = hit
    }
    let role = ActionCheck.attr(element, kAXRoleAttribute) as? String ?? ""
    let sub = ActionCheck.attr(element, kAXSubroleAttribute) as? String ?? ""
    if ElementContext.isSecure(role: role, subrole: sub) { return ActionCheck(risk: .blocked("不操作密码输入框。")) }
    let id = ActionCheck.attr(element, kAXIdentifierAttribute) as? String ?? ""
    let risk: ActionRisk
    var identity = [role, sub, id]
    if verb == "press" || verb == "hotkey" {
      let node = AXNode(element)
      let dialog = ElementContext.inheritedDialogText(node)
      identity += [node.title, node.label, node.string("AXPlaceholderValue") ?? "", dialog]
      if (keys == ["return"] || keys == ["enter"]), dialog.isEmpty,
        ActionRisk.documentReturn(bundle: frame.target.bundle, role: role, context: identity) {
        risk = .routine
      } else {
        risk = .keys(keys, bundle: frame.target.bundle)
      }
    } else if verb == "type" {
      risk = .input(
        role: role, subrole: sub,
        empty: (ActionCheck.attr(element, kAXValueAttribute) as? String) == "",
        textEdit: ActionCheck.isTextEdit(frame), text: text,
        localSearch: frame.target.bundle == "com.apple.finder"
          && frame.target.app?.bundleURL?.path == "/System/Library/CoreServices/Finder.app",
        approvedTerm: approvedTerm)
    } else {
      let labels = [
        kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXIdentifierAttribute,
      ]
      .compactMap { ActionCheck.attr(element, $0) as? String }.filter { !$0.isEmpty }
      let dialog = ElementContext.inheritedDialogText(AXNode(element))
      identity += labels + [dialog]
      let clickRisk = dialog.isEmpty ? ActionRisk.click(role: role, labels: labels)
        : .review("请检查对话框内的操作。")
      risk =
        verb != "click" && clickRisk == .routine
        ? .review("此操作可能打开或执行目标项目。") : clickRisk
    }
    return ActionCheck(risk: risk, control: element, identity: identity)
  }
}
