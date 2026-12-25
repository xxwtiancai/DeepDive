import AppKit
import Foundation

// The workbench owns both windows. Only AppKit controls created here can receive input.
typealias Message = [String: Any]
typealias Row = [String: String]

struct Failure: Error {
  let reason: String
  init(_ reason: String) { self.reason = reason }
}

final class Panel: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.windowBackgroundColor.setFill()
    dirtyRect.fill()
  }
}

func label(_ value: String, _ size: CGFloat, bold: Bool = false) -> NSTextField {
  let field = NSTextField(labelWithString: value)
  field.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
  field.lineBreakMode = .byTruncatingTail
  return field
}

final class Workbench: NSObject {
  let inbox: NSWindow
  let reminders: NSWindow
  let source: [Row]
  let file: URL
  let session = UUID().uuidString
  let pageSize = 6
  let heading = label("", 13)
  let notice = label("", 13)
  let entry = NSTextField()
  let next = NSButton()
  let add = NSButton()
  let list = NSTextView()
  var fields: [[String: NSTextField]] = []
  var page = 0
  var revision = 0
  var paused = false
  var problem: String?
  var keyMonitor: Any?

  static func window(_ title: String, at x: CGFloat) -> NSWindow {
    let rect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let window = NSWindow(
      contentRect: NSRect(x: rect.midX + x, y: rect.midY - 220, width: 462, height: 440),
      styleMask: [.titled, .miniaturizable], backing: .buffered, defer: false)
    window.contentView = Panel(frame: NSRect(x: 0, y: 0, width: 462, height: 440))
    window.title = "DeepDive   /   " + title
    window.isReleasedWhenClosed = false
    return window
  }

  init(directory: URL) throws {
    let raw = try Data(contentsOf: directory.appendingPathComponent("source.json"))
    source = try JSONDecoder().decode([Row].self, from: raw)
    file = directory.appendingPathComponent("items.json")
    inbox = Self.window("Inbox", at: -468)
    reminders = Self.window("Reminders", at: 6)
    super.init()
    setup()
    renderPage()
    try refreshList()
    if ProcessInfo.processInfo.environment["DEEPDIVE_FIXTURE_FRONT"] == "inbox" {
      let front = ProcessInfo.processInfo.processName == "DeepDiveTarget" ? reminders : inbox
      front.orderFrontRegardless()
    } else {
      for window in [inbox, reminders] { window.orderFrontRegardless() }
    }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) {
      [weak self] event in
      // Any human intervention ends this session's permission to dispatch.
      self?.stop()
      return event
    }
  }

  func place(_ view: NSView, _ window: NSWindow, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
    view.frame = NSRect(x: x, y: y, width: w, height: h)
    window.contentView!.addSubview(view)
  }

  func button(_ b: NSButton, _ text: String, _ action: Selector) {
    b.title = text
    b.bezelStyle = .rounded
    b.target = self
    b.action = action
  }

  func setup() {
    for (window, title) in [(inbox, "Inbox"), (reminders, "Reminders")] {
      place(label(title, 24, bold: true), window, 21, 384, 250, 36)
      let stopButton = NSButton()
      button(stopButton, "Stop  ⎋", #selector(stop))
      stopButton.contentTintColor = .systemRed
      place(stopButton, window, 344, 390, 100, 30)
    }
    place(heading, inbox, 22, 354, 420, 22)
    for (title, x) in [("ID", 22), ("TITLE", 91), ("STATUS", 276), ("PRIORITY", 363)] {
      let caption = label(title, 10, bold: true)
      caption.textColor = .secondaryLabelColor
      place(caption, inbox, x, 317, 78, 17)
    }
    for i in 0..<pageSize {
      var row: [String: NSTextField] = [:]
      for (name, x, width) in [
        ("id", 22, 68), ("title", 91, 181),
        ("status", 276, 83), ("priority", 363, 78),
      ] {
        let value = label("", 13, bold: name == "id")
        value.setAccessibilityLabel(name)
        place(value, inbox, x, 280 - i * 40, width, 23)
        row[name] = value
      }
      fields.append(row)
    }
    button(next, "Next page", #selector(advance))
    place(next, inbox, 315, 18, 126, 32)
    place(label("Click either window to pause", 12), inbox, 21, 20, 285, 24)
    entry.placeholderString = "ID and title"
    entry.isEditable = false
    place(entry, reminders, 22, 335, 308, 28)
    button(add, "Add", #selector(save))
    place(add, reminders, 340, 332, 100, 34)
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.borderType = .bezelBorder
    list.isEditable = false
    list.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    list.textContainerInset = NSSize(width: 10, height: 9)
    list.isVerticallyResizable = true
    list.autoresizingMask = [.width]
    list.textContainer?.widthTracksTextView = true
    place(scroll, reminders, 22, 54, 418, 258)
    list.frame = NSRect(origin: .zero, size: scroll.contentSize)
    scroll.documentView = list
    place(notice, reminders, 22, 17, 418, 23)
  }

  func renderPage() {
    heading.stringValue = "Page \(page + 1)    ·    \(source.count) records"
    let start = page * pageSize
    for (i, group) in fields.enumerated() {
      for (key, field) in group {
        field.stringValue = start + i < source.count ? source[start + i][key] ?? "" : ""
        if key == "status" {
          field.textColor = field.stringValue == "TODO" ? .systemBlue : .secondaryLabelColor
        }
      }
    }
    next.isEnabled = !paused && start + pageSize < source.count
  }

  var rows: [Row] {
    fields.map { $0.mapValues { $0.stringValue } }.filter { $0["id"] != "" }
  }

  func readItems() throws -> [String] {
    try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
  }

  func refreshList() throws {
    let items = try readItems()
    list.string = items.joined(separator: "\n")
    list.scrollToEndOfDocument(nil)
    notice.stringValue = paused ? "Paused • resume from the CLI" : "\(items.count) saved locally"
  }

  @objc func advance() {
    guard !paused && next.isEnabled else { return }
    page += 1
    renderPage()
  }

  @objc func save() {
    guard !paused else { return }
    do {
      var items = try readItems()
      let text = entry.stringValue
      guard rows.contains(where: { $0["id"]! + " " + $0["title"]! == text }),
        !items.contains(text)
      else { throw Failure("invalid or duplicate item") }
      items.append(text)
      try JSONEncoder().encode(items).write(to: file, options: .atomic)
      entry.stringValue = ""
      try refreshList()
    } catch {
      problem = "write could not be verified"
      stop()
    }
  }

  @objc func stop() {
    paused = true
    revision += 1
    next.isEnabled = false
    add.isEnabled = false
    notice.stringValue = "Paused • resume from the CLI"
    heading.stringValue = notice.stringValue
  }

  func jpeg(_ window: NSWindow) throws -> String {
    let view = window.contentView!
    window.displayIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
      throw Failure("render unavailable")
    }
    view.effectiveAppearance.performAsCurrentDrawingAppearance {
      view.cacheDisplay(in: view.bounds, to: rep)
    }
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.76])
    else { throw Failure("JPEG failed") }
    return data.base64EncodedString()
  }

  func handle(_ request: Message) throws -> Message {
    guard let op = request["op"] as? String else { throw Failure("missing op") }
    if op == "stop" {
      stop()
      return ["ok": true]
    }
    guard !paused else { throw Failure("paused") }
    let token = session + "/" + String(revision)
    if op == "observe" {
      try refreshList()
      var result: Message = [
        "view": token, "rows": rows, "page": page, "total": source.count,
        "next": next.isEnabled, "entry": entry.stringValue,
        "items": list.string.components(separatedBy: "\n").filter { !$0.isEmpty },
      ]
      if request["images"] as? Bool == true {
        result["images"] = try [jpeg(inbox), jpeg(reminders)]
      }
      return result
    }
    guard request["view"] as? String == token else { throw Failure("stale view") }
    revision += 1
    switch op {
    case "next" where next.isEnabled: next.performClick(nil)
    case "fill":
      guard let text = request["text"] as? String,
        rows.contains(where: { $0["id"]! + " " + $0["title"]! == text })
      else { throw Failure("unbound text") }
      entry.stringValue = text
    case "save" where !entry.stringValue.isEmpty: add.performClick(nil)
    default: throw Failure("unsupported action")
    }
    if let problem { throw Failure(problem) }
    return ["ok": true]
  }
}

func reply(_ value: Message) {
  if var data = try? JSONSerialization.data(withJSONObject: value) {
    data.append(10)
    FileHandle.standardOutput.write(data)
  }
}

let app = NSApplication.shared
app.setActivationPolicy(
  ProcessInfo.processInfo.processName == "DeepDiveTarget" ? .regular : .accessory)
guard CommandLine.arguments.count == 2 else { exit(2) }
let workbench: Workbench
do {
  workbench = try Workbench(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
} catch {
  reply(["error": "failed to load workbench"])
  exit(2)
}
DispatchQueue.global().async {
  while let line = readLine() {
    DispatchQueue.main.sync {
      do {
        guard let request = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Message
        else { throw Failure("invalid request") }
        reply(try workbench.handle(request))
      } catch let failure as Failure { reply(["error": failure.reason]) } catch {
        reply(["error": "invalid data"])
      }
    }
  }
  DispatchQueue.main.async { app.terminate(nil) }
}
app.run()
