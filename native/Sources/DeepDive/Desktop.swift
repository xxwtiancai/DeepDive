import AppKit
import FreefallKit
import ScreenCaptureKit
import Vision

struct Issue: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct UnverifiedEntry: LocalizedError {
  var errorDescription: String? { "未能核实填入结果，请检查，勿重复提交。" }
}

struct Target: Equatable {
  let pid: pid_t
  let launched: Date?
  let name: String
  let bundle: String
  @MainActor init(_ app: NSRunningApplication) {
    launched = app.launchDate
    pid = app.processIdentifier
    name = app.localizedName ?? "应用"
    bundle = app.bundleIdentifier ?? ""
  }
  var app: NSRunningApplication? {
    guard let running = NSRunningApplication(processIdentifier: pid), !running.isTerminated,
      (running.bundleIdentifier ?? "") == bundle, running.launchDate == launched
    else { return nil }
    return running
  }
}

struct Mark {
  let text: String
  let rect: CGRect  // global, top left origin, points
}

struct Shot {
  let target: Target
  let window: CGWindowID
  let rect: CGRect
  let image: CGImage
  let jpeg: Data
  let marks: [Mark]
  var text: String { marks.map(\.text).joined(separator: "\n") }
  var fingerprint: String {
    marks.prefix(150).map { "\($0.text)@\(Int($0.rect.midX/5)),\(Int($0.rect.midY/5))" }.joined(
      separator: "|")
  }

  func locate(_ query: String) throws -> CGRect {
    let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { throw Issue("请指定需要定位的文字。") }
    var hits = marks.filter { $0.text.localizedCaseInsensitiveCompare(key) == .orderedSame }
    if hits.isEmpty { hits = marks.filter { $0.text.localizedCaseInsensitiveContains(key) } }
    guard let only = hits.first else { throw Issue("没找到「\(key)」，请检查目标窗口。") }
    guard hits.count == 1 else { throw Issue("「\(key)」有 \(hits.count) 处匹配，请说得更具体。") }
    return only.rect
  }

  func region(_ x: Int, _ y: Int) throws -> CGRect {
    guard (0..<1000).contains(x), (0..<1000).contains(y) else { throw Issue("位置超出窗口。") }
    return CGRect(
      x: rect.minX + rect.width * CGFloat(x) / 1000 - 14,
      y: rect.minY + rect.height * CGFloat(y) / 1000 - 11, width: 28, height: 22)
  }
}

enum Desktop {
  static func capture(_ target: Target, expected: CGWindowID? = nil, recognize: Bool = true)
    async throws -> Shot
  {
    guard target.app != nil else { throw Issue("应用已退出或重新启动。") }
    guard CGPreflightScreenCaptureAccess() else { throw Issue(AppPermission.screenMessage) }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    try Task.checkCancellation()
    let candidates = content.windows.filter {
      $0.owningApplication?.processID == target.pid && $0.isOnScreen && $0.windowLayer == 0
        && $0.frame.width > 100 && $0.frame.height > 60
    }
    let frontToBack =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    var front = frontToBack.compactMap { info in
      candidates.first { $0.windowID == info[kCGWindowNumber as String] as? UInt32 }
    }.first
    // Browser translation bubbles are layer-zero panels. Resolve the AX main
    // window only when the front panel is not itself a standard window.
    if BrowserVisit.browser(target.bundle), AXIsProcessTrusted(), let panel = front,
      candidates.count > 1, panel.frame.height < 200 {
      let app = AXNode.application(pid: target.pid)
      AXUIElementSetMessagingTimeout(app.element, 0.08)
      if !app.windows.contains(where: { $0.frame == panel.frame && $0.subrole == "AXStandardWindow" }),
        let value = app.attr(kAXMainWindowAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() {
        let main = AXNode(value as! AXUIElement)
        let matches = candidates.filter { $0.frame == main.frame }
        if matches.count == 1, main.pid == target.pid, main.subrole == "AXStandardWindow" {
          front = matches.first
        }
      }
    }
    guard let chosen = front,
      expected == nil || expected == chosen.windowID
    else { throw Issue("窗口已切换、关闭或最小化。") }
    guard !PasswordManagers.matches(bundleID: target.bundle, appName: target.name, title: chosen.title),
      !ActionCheck.secureFocus(target)
    else { throw Issue("密码管理器或安全输入框处于活动状态，已停止采集。") }
    let config = SCStreamConfiguration()
    let filter = SCContentFilter(desktopIndependentWindow: chosen)
    let scale = min(
      max(1, CGFloat(filter.pointPixelScale)), 1440 / max(chosen.frame.width, chosen.frame.height))
    config.scalesToFit = true
    config.width = Int(chosen.frame.width * scale)
    config.height = Int(chosen.frame.height * scale)
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: config)
    try Task.checkCancellation()
    return try analyze(
      image, target: target, id: chosen.windowID, rect: chosen.frame, recognize: recognize)
  }

  static func analyze(
    _ image: CGImage, target: Target, id: CGWindowID, rect: CGRect, recognize: Bool
  ) throws -> Shot {
    let marks = recognize ? try readLabels(image, rect: rect) : []
    guard
      let jpeg = NSBitmapImageRep(cgImage: image).representation(
        using: .jpeg, properties: [.compressionFactor: 0.74])
    else { throw Issue("图片编码失败。") }
    return Shot(target: target, window: id, rect: rect, image: image, jpeg: jpeg, marks: marks)
  }

  private static func readLabels(_ image: CGImage, rect: CGRect, english: Bool = false) throws
    -> [Mark]
  {
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = english ? ["en-US"] : ["zh-Hans", "en-US"]
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = english
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).compactMap {
      guard let best = $0.topCandidates(1).first, best.confidence >= 0.35 else { return nil }
      let box = $0.boundingBox
      return Mark(
        text: best.string,
        rect: CGRect(
          x: rect.minX + rect.width * box.minX,
          y: rect.minY + rect.height * (1 - box.maxY), width: rect.width * box.width,
          height: rect.height * box.height))
    }
  }

  // Like Freefall's resolver, use the selected app's native controls first.
  // The image fallback is for missing labels, never for an ambiguous target.
  static func textBox(_ title: String, in shot: Shot) async throws -> CGRect {
    if shot.target.pid != getpid(), let rect = try nativeButton(title, in: shot) {
      return rect
    }
    let marks = shot.marks.isEmpty ? try readLabels(shot.image, rect: shot.rect) : shot.marks
    func matches(_ mark: Mark) -> Bool {
      mark.text.localizedCaseInsensitiveCompare(title) == .orderedSame
    }
    var hits = marks.filter(matches)
    // Re-read missed Latin labels with English OCR. Never guess between duplicates.
    if hits.isEmpty && title.allSatisfy({ $0.isASCII }) {
      hits = try readLabels(shot.image, rect: shot.rect, english: true).filter(matches)
    }
    guard hits.count == 1 else { throw Issue("无法唯一定位「\(title)」，已停止点击。") }
    return hits[0].rect
  }

  private static func nativeButton(_ title: String, in shot: Shot) throws -> CGRect? {
    let app = AXUIElementCreateApplication(shot.target.pid)
    // Keep slow AX replies off the UI actor and cap each request as in StarDive.
    let deadline = ContinuousClock.now + .milliseconds(650)
    AXUIElementSetMessagingTimeout(app, 0.1)
    func bounds(_ el: AXUIElement) -> CGRect? {
      guard let xy = ActionCheck.attr(el, kAXPositionAttribute),
        let wh = ActionCheck.attr(el, kAXSizeAttribute),
        CFGetTypeID(xy) == AXValueGetTypeID(), CFGetTypeID(wh) == AXValueGetTypeID()
      else { return nil }
      var p = CGPoint.zero
      var size = CGSize.zero
      guard AXValueGetValue(xy as! AXValue, .cgPoint, &p),
        AXValueGetValue(wh as! AXValue, .cgSize, &size)
      else { return nil }
      return CGRect(origin: p, size: size)
    }
    guard let raw = ActionCheck.attr(app, kAXFocusedWindowAttribute),
      CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { return nil }
    let window = raw as! AXUIElement
    AXUIElementSetMessagingTimeout(window, 0.1)
    guard bounds(window) == shot.rect else { return nil }
    var nodes = [window]
    var remaining = 160
    var match: CGRect?
    while let node = nodes.popLast() {
      try Task.checkCancellation()
      guard ContinuousClock.now < deadline else { throw Issue("核对原生按钮超时，已停止点击。") }
      AXUIElementSetMessagingTimeout(node, 0.1)
      guard remaining > 0 else {
        if match != nil { throw Issue("无法核实按钮唯一性。") }
        return nil
      }
      remaining -= 1
      let role = ActionCheck.attr(node, kAXRoleAttribute) as? String
      // Only inspect native chrome. Web content must never impersonate a toolbar button.
      if role == "AXWebArea" || role == kAXSecureTextFieldSubrole
        || ActionCheck.attr(node, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
      {
        continue
      }
      if role == kAXButtonRole,
        ActionCheck.attr(node, kAXTitleAttribute) as? String == title
      {
        guard match == nil else { throw Issue("有多处同名按钮，已停止点击。") }
        guard let rect = bounds(node), !rect.isEmpty, shot.rect.contains(rect),
          ActionCheck.attr(node, kAXEnabledAttribute) as? Bool == true
        else { throw Issue("目标按钮不可用或不在窗口内。") }
        var hit: AXUIElement?
        guard
          AXUIElementCopyElementAtPosition(app, Float(rect.midX), Float(rect.midY), &hit)
            == .success,
          let hit, CFEqual(hit, node)
        else { throw Issue("目标按钮位置无法核对。") }
        match = rect
      }
      nodes += ActionCheck.attr(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    return match
  }

  // Reject a switched window, covered target or changed control just before dispatch.
  @MainActor static func validate(_ shot: Shot, _ point: CGPoint) throws {
    guard AXIsProcessTrusted() else { throw Issue(AppPermission.accessibilityMessage) }
    guard shot.rect.contains(point),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == shot.target.pid,
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { throw Issue("前台应用已改变，请重新观察。") }
    guard
      let target = windows.first(where: { $0[kCGWindowNumber as String] as? UInt32 == shot.window }
      ),
      target[kCGWindowOwnerPID as String] as? pid_t == shot.target.pid,
      let bounds = target[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: bounds), rect == shot.rect,
      (target[kCGWindowAlpha as String] as? Double ?? 1) > 0
    else { throw Issue("窗口位置、大小或可见性已变化，请重新观察。") }
    guard receivesPointer(shot.window, at: point)
    else { throw Issue("目标位置被其他窗口覆盖，请移开遮挡后重新观察。") }
  }

  // The compositor also lists click-through overlays. Check the mouseDown
  // recipient in AppKit screen coordinates, converting from Quartz coordinates.
  @MainActor static func receivesPointer(_ window: CGWindowID, at point: CGPoint) -> Bool {
    guard window != kCGNullWindowID, let top = NSScreen.screens.first?.frame.maxY else {
      return false
    }
    let location = CGPoint(x: point.x, y: top - point.y)
    return NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == Int(window)
  }

  @MainActor static func click(_ shot: Shot, _ p: CGPoint) throws {
    try validate(shot, p)
    guard
      let down = CGEvent(
        mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left
      ),
      let up = CGEvent(
        mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)
    else { throw Issue("无法发送鼠标输入。") }
    for event in [down, up] {
      event.setIntegerValueField(.eventSourceUserData, value: eventTag)
      event.post(tap: .cghidEventTap)
    }
  }

  static let eventTag: Int64 = 0x4445_4550

  @MainActor static func scroll(_ shot: Shot, _ amount: Int) throws {
    let p = CGPoint(x: shot.rect.midX, y: shot.rect.midY)
    try validate(shot, p)
    guard
      let event = CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
        wheel1: Int32(amount), wheel2: 0, wheel3: 0)
    else { throw Issue("无法滚动。") }
    event.location = p
    event.setIntegerValueField(.eventSourceUserData, value: eventTag)
    event.post(tap: .cghidEventTap)
  }

  // Use the focused AX field, never the system clipboard or simulated Return.
  @MainActor static func fill(_ shot: Shot, _ value: String, expected: AXUIElement? = nil) throws {
    let app = AXUIElementCreateApplication(shot.target.pid)
    func attr(_ object: AXUIElement, _ name: String) -> CFTypeRef? {
      var v: CFTypeRef?
      guard AXUIElementCopyAttributeValue(object, name as CFString, &v) == .success else {
        return nil
      }
      return v
    }
    guard let raw = attr(app, kAXFocusedUIElementAttribute),
      CFGetTypeID(raw) == AXUIElementGetTypeID()
    else { throw Issue("请先聚焦普通文本框。") }
    let field = raw as! AXUIElement
    if let expected, !CFEqual(expected, field) { throw Issue("输入焦点已改变。") }
    guard let role = attr(field, kAXRoleAttribute) as? String,
      [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
      (attr(field, kAXSubroleAttribute) as? String) != kAXSecureTextFieldSubrole,
      let before = attr(field, kAXValueAttribute) as? String, before.isEmpty,
      let position = attr(field, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
      let size = attr(field, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID()
    else { throw Issue("只允许填入已聚焦、内容为空的普通文本框。") }
    var pt = CGPoint.zero
    var sz = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &pt),
      AXValueGetValue(size as! AXValue, .cgSize, &sz)
    else { throw Issue("无法确认文本框位置。") }
    try validate(shot, CGPoint(x: pt.x + sz.width / 2, y: pt.y + sz.height / 2))
    try writeBlankField(field, value)
  }

  static func writeBlankField(_ field: AXUIElement, _ value: String) throws {
    let node = AXNode(field)
    guard !node.isSecure, node.enabled, node.value == "" else {
      throw Issue("输入框已变化，未覆盖内容。")
    }
    // Some editors expose only selected-text insertion. Pick one writable
    // attribute before the write, never retry an uncertain mutation.
    let attribute = [kAXValueAttribute, kAXSelectedTextAttribute].first { name in
      var writable = DarwinBoolean(false)
      return AXUIElementIsAttributeSettable(field, name as CFString, &writable) == .success
        && writable.boolValue
    }
    guard let attribute else { throw Issue("这个输入框不支持直接填写。请点击可编辑的空白输入框后重试。") }
    guard node.value == "" else { throw Issue("输入框已变化，未覆盖内容。") }
    guard AXUIElementSetAttributeValue(field, attribute as CFString, value as CFString) == .success,
      node.value == value
    else { throw UnverifiedEntry() }
  }
}

/// Only the selected pixels leave the machine. Coordinates refer to the cropped image.
struct Viewport {
  let jpeg: Data
  let unit: CGRect?
  init(_ frame: Shot, selection: CGRect?) throws {
    guard let box = selection else {
      jpeg = frame.jpeg
      unit = nil
      return
    }
    let w = CGFloat(frame.image.width)
    let h = CGFloat(frame.image.height)
    let minX = ceil(w * box.minX)
    let minY = ceil(h * box.minY)
    let pixels = CGRect(
      x: minX, y: minY, width: floor(w * box.maxX) - minX, height: floor(h * box.maxY) - minY)
    guard CGRect(x: 0, y: 0, width: 1, height: 1).contains(box), pixels.width >= 32,
      pixels.height >= 32,
      let crop = frame.image.cropping(to: pixels),
      let data = NSBitmapImageRep(cgImage: crop).representation(
        using: .jpeg, properties: [.compressionFactor: 0.74])
    else { throw Issue("框选区域太小，请重新选择。") }
    unit = CGRect(x: minX / w, y: minY / h, width: pixels.width / w, height: pixels.height / h)
    jpeg = data
  }
  func convert(_ input: Decision) throws -> Decision {
    guard let unit else { return input }
    if ["down", "up", "fill"].contains(input.action) {
      throw Issue("局部共享只支持指引和框内点击。")
    }
    guard ["guide", "click"].contains(input.action), let x = input.x, let y = input.y else {
      return input
    }
    var mapped = input
    let nx = max(
      (unit.minX * 1000 - 1e-8).rounded(.up), (unit.minX * 1000 + unit.width * CGFloat(x)).rounded()
    )
    let ny = max(
      (unit.minY * 1000 - 1e-8).rounded(.up),
      (unit.minY * 1000 + unit.height * CGFloat(y)).rounded())
    guard unit.contains(CGPoint(x: nx / 1000, y: ny / 1000)), nx < 1000, ny < 1000 else {
      throw Issue("目标位于选区边缘。")
    }
    mapped.x = Int(nx)
    mapped.y = Int(ny)
    return mapped
  }
}
