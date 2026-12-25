import AppKit
import Carbon.HIToolbox
import FreefallKit
import SwiftUI

final class Floater: NSPanel {
  private static let positionKey = "DeepDive.barOrigin"
  var preferredOrigin: NSPoint?
  var dismissBar: () -> Void = {}
  var positionStore: UserDefaults? = .standard

  func rememberPosition() {
    preferredOrigin = frame.origin
    positionStore?.set(NSStringFromPoint(frame.origin), forKey: Self.positionKey)
  }

  func restorePosition() {
    guard let text = positionStore?.string(forKey: Self.positionKey) else { return }
    let origin = NSPointFromString(text)
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(origin) }) else { return }
    preferredOrigin = origin
    place(at: origin, on: screen)
  }

  func place(at origin: NSPoint, on screen: NSScreen?, size: NSSize? = nil) {
    var rect = NSRect(origin: origin, size: size ?? frame.size)
    if let area = (screen ?? NSScreen.main)?.visibleFrame.insetBy(dx: 5, dy: 5) {
      rect.origin.x = max(area.minX, min(rect.minX, area.maxX - rect.width))
      rect.origin.y = max(area.minY, min(rect.minY, area.maxY - rect.height))
    }
    guard rect != frame else { return }
    setFrame(rect, display: true)
    invalidateShadow()
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      event.charactersIgnoringModifiers == "h"
    {
      dismissBar()
      return true
    }
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      let key = event.charactersIgnoringModifiers,
      let action = ["a": "selectAll:", "x": "cut:", "c": "copy:", "v": "paste:", "z": "undo:"][key],
      NSApp.sendAction(Selector(action), to: nil, from: self)
    {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

@MainActor final class DesktopApp: NSObject, NSApplicationDelegate {
  let s: Session
  init(session: Session? = nil) {
    s = session ?? Session()
    super.init()
  }
  let library = LibraryState()
  let panel = Floater(
    contentRect: NSRect(x: 0, y: 0, width: 468, height: 58),
    styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
  var host: NSHostingView<Island>!
  var status: NSStatusItem!
  var preferences: NSWindow?
  var marker: NSPanel?
  var keys: [EventHotKeyRef] = []
  var monitors: [Any] = []
  private var input = InputArbiter()
  private var tolerance = PointerTolerance.standard

  private func observeInput(_ event: NSEvent) {
    let tag = event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
    guard tag != Desktop.eventTag else { return }
    let kind: ObservedInput.Kind
    switch event.type {
    case .keyDown: kind = .keyDown
    case .flagsChanged: kind = .flagsChanged
    case .scrollWheel: kind = .scroll
    case .mouseMoved: kind = .mouseMove
    case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: kind = .mouseDrag
    default: kind = .mouseDown
    }
    if kind == .mouseMove || kind == .flagsChanged {
      guard s.pilot != nil, s.phase == .busy else { return }
    }
    if kind == .mouseMove {
      let current =
        PointerTolerance(rawValue: UserDefaults.standard.string(forKey: "pointerTolerance") ?? "")
        ?? .standard
      if tolerance != current {
        tolerance = current
        input.apply(current)
      }
    }
    let point = event.cgEvent?.location
    let key = kind == .keyDown ? event.keyCode : nil
    let decision = input.observe(
      ObservedInput(
        kind: kind, keyCode: key, userData: tag,
        time: event.timestamp, x: point.map { Double($0.x) }, y: point.map { Double($0.y) },
        flags: UInt64(event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)),
      agentBusy: s.live)
    if decision == .killAll || key == UInt16(kVK_Escape) {
      s.stop()
    } else if decision == .interrupt {
      s.takeover()
    }
  }
  var observer: NSObjectProtocol?
  var savedFrame: NSRect?
  var testing: Bool { CommandLine.arguments.contains("--preview") }
  func applicationDidFinishLaunching(_ notification: Notification) {
    if !testing {
      ManualAccessibility.manualStateFile = Journal.file.deletingLastPathComponent()
        .appendingPathComponent("Accessibility.json")
      ManualAccessibility.restoreAfterCrash()
    }
    configurePanel(
      defaults: testing || CommandLine.arguments.contains("--panel-origin") ? nil : .standard)
    // Optional starting position in AppKit screen points. fit() keeps the panel visible.
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--panel-origin"), args.indices.contains(i + 2),
      let x = Int(args[i + 1]), let y = Int(args[i + 2]),
      let screen = NSScreen.main, screen.frame.contains(NSPoint(x: x, y: y))
    {
      panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
    if testing {
      panel.orderFrontRegardless()
      Task { @MainActor in await self.preview() }
      return
    }
    if CommandLine.arguments.contains("--temporary-deepseek") {
      let prompt = NSAlert()
      prompt.messageText = "DeepDive · 临时会话"
      prompt.informativeText = "仅本次连续模式使用，关闭应用即清除。授权后发送所选窗口至 api.deepseek.com，单轮最多 36 次请求。"
      let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 25))
      field.placeholderString = "DeepSeek API Key"
      prompt.accessoryView = field
      prompt.addButton(withTitle: "开始会话")
      prompt.addButton(withTitle: "取消")
      NSApp.activate(ignoringOtherApps: true)
      guard prompt.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else {
        NSApp.terminate(nil)
        return
      }
      s.mode = .pilot
      s.stepLimit = 28
      s.sessionToken = field.stringValue
      field.stringValue = ""
      s.endpoint = "https://api.deepseek.com/chat/completions"
      s.model = "deepseek-flash"
      s.reviewModel = ""
      s.remember = false
    }
    s.follow(NSWorkspace.shared.frontmostApplication)
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil, queue: .main
    ) { [weak self] note in
      if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
        MainActor.assumeIsolated { self?.s.follow(app) }
      }
    }
    s.monitorInput()
    menu()
    shortcuts()
    show(false)
    if CommandLine.arguments.contains("--permissions") { showLibrary(section: 3) }
  }
  func configurePanel(defaults: UserDefaults?) {
    panel.title = "DeepDive"
    panel.level = .floating
    panel.backgroundColor = .clear
    panel.isOpaque = false
    s.canvas.panel = panel
    panel.isMovableByWindowBackground = false
    panel.positionStore = defaults
    panel.dismissBar = { [weak self] in self?.hideBar() }
    s.hideBar = panel.dismissBar
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.hasShadow = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.appearance = NSAppearance(named: .darkAqua)
    host = NSHostingView(rootView: Island(s: s))
    host.sizingOptions = [.intrinsicContentSize]
    panel.contentView = host
    s.layout = { [weak self] in DispatchQueue.main.async { self?.fit() } }
    s.showPermissions = { [weak self] in self?.showLibrary(section: 3) }
    s.showLibrary = { [weak self] config in self?.showLibrary(section: config ? 2 : 0) }
    s.reveal = { [weak self] in self?.show(true) }
    s.point = { [weak self] box in self?.highlight(box) }
    s.obstructs = { [weak self] pt in
      guard let self, self.panel.isVisible else { return false }
      guard let screen = NSScreen.screens.first else { return true }
      return self.panel.frame.contains(CGPoint(x: pt.x, y: screen.frame.height - pt.y))
    }
    center()
    panel.restorePosition()
  }
  func center() {
    guard let screen = NSScreen.main?.visibleFrame else { return }
    panel.setFrameOrigin(NSPoint(x: screen.midX - panel.frame.width / 2, y: screen.minY + 42))
  }
  func fit() {
    host.invalidateIntrinsicContentSize()
    host.layoutSubtreeIfNeeded()
    let size = NSSize(width: 468, height: max(58, ceil(host.fittingSize.height)))
    // Expanding near the top edge must not permanently move the collapsed bar.
    let anchor = panel.preferredOrigin ?? panel.frame.origin
    let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? panel.screen
    panel.place(at: anchor, on: screen, size: size)
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    if host != nil { fit() }
  }
  func show(_ focus: Bool) {
    if !panel.isVisible {
      s.follow(NSWorkspace.shared.frontmostApplication)
      s.canvas.overlay.suspendPresentation(false)
    }
    fit()
    if focus {
      panel.makeKeyAndOrderFront(nil)
      s.focusID = UUID()
    } else {
      panel.orderFrontRegardless()
    }
  }
  @objc func toggle() {
    if panel.isVisible { hideBar() } else { show(true) }
  }
  @objc func stop() {
    s.stop()
    show(false)
  }
  @objc func listen() {
    show(true)
    s.voice()
  }
  @objc func draw() {
    if !panel.isVisible { show(false) }
    s.pause()
    s.canvas.draw()
  }
  @objc func clearInk() { s.canvas.clear() }
  @objc func settings() { showLibrary(section: 1) }
  @objc func history() { showLibrary(section: 0) }
  @objc func reset() {
    center()
    panel.rememberPosition()
    show(true)
  }
  func hideBar() {
    guard panel.isVisible else { return }
    if s.live { s.pause() }
    s.mute()
    highlight(nil)
    s.canvas.overlay.suspendPresentation(true)
    panel.level = .floating
    panel.orderOut(nil)
  }
  func menu() {
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(
      systemSymbolName: "water.waves", accessibilityDescription: "DeepDive")
    status.button?.toolTip = "DeepDive"
    let m = NSMenu()
    func item(_ name: String, _ action: Selector, _ key: String = "") {
      m.addItem(withTitle: name, action: action, keyEquivalent: key).target = self
    }
    item("显示或隐藏 DeepDive    ⌥ Space", #selector(toggle))
    item("中文听写    ⌥ ⇧ Space", #selector(listen))
    item("停止任务    ⌃ ⌥ .", #selector(stop))
    m.addItem(.separator())
    item("屏幕画笔    ⌥ D", #selector(draw))
    item("清除标注", #selector(clearInk))
    item("任务历史…", #selector(history))
    item("设置…", #selector(settings), ",")
    item("还原悬浮栏位置", #selector(reset))
    m.addItem(.separator())
    m.addItem(withTitle: "退出 DeepDive", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
    status.menu = m
    let root = NSMenu()
    let edit = NSMenu(title: "编辑")
    for (label, action, key) in [
      ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
      ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: label, action: Selector(action), keyEquivalent: key)
    }
    let e = NSMenuItem()
    e.submenu = edit
    root.addItem(e)
    NSApp.mainMenu = root
  }
  func shortcuts() {
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var code = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &code) == noErr,
          code.signature == 0x4444_5031
        else { return OSStatus(eventNotHandledErr) }
        let id = code.id
        DispatchQueue.main.async {
          guard let delegate = NSApp.delegate as? DesktopApp else { return }
          if id == 1 { delegate.toggle() }
          if id == 2 { delegate.listen() }
          if id == 3 { delegate.stop() }
          if id == 4 { delegate.draw() }
        }
        return noErr
      }, 1, &spec, nil, nil)
    for (i, key, mask) in [
      (1, kVK_Space, optionKey), (2, kVK_Space, optionKey | shiftKey),
      (4, kVK_ANSI_D, optionKey),
      (3, kVK_ANSI_Period, controlKey | optionKey),
    ] {
      var ref: EventHotKeyRef?
      if RegisterEventHotKey(
        UInt32(key), UInt32(mask), EventHotKeyID(signature: 0x4444_5031, id: UInt32(i)),
        GetApplicationEventTarget(), 0, &ref) == noErr, let ref
      {
        keys.append(ref)
      } else {
        s.warning = "部分快捷键被占用，请使用菜单栏。"
      }
    }
    if let global = NSEvent.addGlobalMonitorForEvents(
      matching: [
        .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
      ],
      handler: { [weak self] event in self?.observeInput(event) })
    {
      monitors.append(global)
    }
    if let local = NSEvent.addLocalMonitorForEvents(
      matching: .keyDown,
      handler: { [weak self] event in
        if event.window == self?.panel, self?.s.pilot != nil,
          event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Desktop.eventTag
        {
          self?.s.takeover()
        }
        if event.keyCode == kVK_Escape && event.window == self?.panel {
          if self?.s.phase == .idle { self?.hideBar() } else { self?.s.stop() }
          return nil
        }
        return event
      })
    {
      monitors.append(local)
    }
  }

  func showLibrary(section: Int) {
    if s.live { s.pause() }
    s.mute()
    library.section = section
    if preferences == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 748, height: 562),
        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
      w.title = "DeepDive"
      w.titlebarAppearsTransparent = true
      w.isReleasedWhenClosed = false
      w.contentView = NSHostingView(rootView: Library(s: s, state: library))
      w.center()
      preferences = w
    }
    NSApp.activate(ignoringOtherApps: true)
    preferences?.makeKeyAndOrderFront(nil)
  }

  func highlight(_ box: CGRect?) {
    marker?.orderOut(nil)
    marker = nil
    guard let box, let height = NSScreen.screens.first?.frame.height else { return }
    var frame = box.insetBy(dx: -8, dy: -7)
    frame.origin.y = height - frame.maxY
    let overlay = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    overlay.ignoresMouseEvents = true
    overlay.isOpaque = false
    overlay.backgroundColor = .clear
    overlay.level = .statusBar
    overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    overlay.hidesOnDeactivate = false
    overlay.contentView = NSHostingView(
      rootView: RoundedRectangle(cornerRadius: 10)
        .fill(.indigo.opacity(0.12)).overlay(
          RoundedRectangle(cornerRadius: 10).strokeBorder(.cyan, lineWidth: 2.5)))
    overlay.orderFrontRegardless()
    marker = overlay
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak overlay] in overlay?.orderOut(nil) }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    show(true)
    return true
  }
  func applicationWillTerminate(_ note: Notification) {
    if !testing {
      if s.mode == .pilot && s.live {
        s.pause()
        s.mute()
      } else {
        s.stop()
      }
    }
    s.dictation.stopMonitoring()
    s.dictation.local.unload()
    for item in monitors { NSEvent.removeMonitor(item) }
    for key in keys { UnregisterEventHotKey(key) }
    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
  }
}

@main struct Entry {
  @MainActor static func main() {
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    let lab =
      CommandLine.arguments.contains("--check")
      && CommandLine.arguments.contains { ["--live-courier", "--courier-fixture"].contains($0) }
    app.setActivationPolicy(lab ? .regular : .accessory)
    if CommandLine.arguments.contains("--icon") {
      renderIcon()
      return
    }
    if CommandLine.arguments.contains("--check") {
      Task { await diagnostics() }
      app.run()
      return
    }
    let delegate = DesktopApp()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}
