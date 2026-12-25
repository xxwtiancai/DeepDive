import AppKit

/// A self-paced, visual D1 derivative. The agent receives screenshots only.
/// The answer key is computed from a separate replay of the visible events.
struct CourierCase {
  struct RNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      state &+= 0x9e37_79b9_7f4a_7c15
      var x = state
      x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9
      x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb
      return x ^ (x >> 31)
    }
  }

  enum Change {
    case set(String, String)
    case swap(String, String)
    case restore(String)
    var message: String {
      switch self {
      case .set(let a, let b): return "Update: \(a) now wants \(b)"
      case .swap(let a, let b): return "Swap current orders: \(a) and \(b)"
      case .restore(let a): return "Restore \(a)'s ORIGINAL order"
      }
    }
  }

  static let items = ["Apple", "Coffee", "Milk", "Bread", "Cake", "Tea"]
  static let bins = ["North", "West", "East"]
  let people: [String]
  let original: [String: String]
  let updates: [Int: Change]
  let parcels: [String]
  let recipients: [String]
  let choices: [[String]]
  var count: Int { 1 + parcels.count + people.count }

  init(seed: UInt64) {
    var rng = RNG(state: seed)
    let p = ["Alice", "Bob", "Cora", "David", "Eva", "Frank"].shuffled(using: &rng)
    let items = Self.items.shuffled(using: &rng)
    people = p
    original = Dictionary(uniqueKeysWithValues: zip(p, items))
    updates = [
      1: .set(p[0], items[3]), 4: .swap(p[0], p[1]), 7: .set(p[2], items[4]),
      10: .restore(p[0]), 13: .swap(p[3], p[4]), 15: .set(p[2], items[1]),
    ]
    parcels = (0..<6).flatMap { _ in Self.bins.shuffled(using: &rng) }
    recipients = p.shuffled(using: &rng)
    choices =
      [["Start"]] + (0..<18).map { _ in Self.bins.shuffled(using: &rng) }
      + p.map { _ in Self.items.shuffled(using: &rng) }
  }

  func grade(_ clicks: [String]) -> Packet {
    var expected = original
    for i in parcels.indices {
      switch updates[i] {
      case .set(let name, let item): expected[name] = item
      case .swap(let a, let b): (expected[a], expected[b]) = (expected[b], expected[a])
      case .restore(let name): expected[name] = original[name]
      case nil: break
      }
    }
    let sorted = zip(parcels, clicks.dropFirst()).filter { $0 == $1 }.count
    let delivered = zip(recipients, clicks.dropFirst(1 + parcels.count))
      .filter { expected[$0] == $1 }.count
    return [
      "sorted": sorted, "delivered": delivered, "expected": expected,
      "score": Int(
        (800 * Double(delivered) / Double(people.count)
          + 200 * Double(sorted) / Double(parcels.count)).rounded()),
      "strict": clicks.count == count && clicks.first == "Start"
        && sorted == parcels.count && delivered == people.count,
    ]
  }
}

@MainActor final class CourierWindow: NSObject {
  let test: CourierCase
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 680, height: 444), styleMask: [.titled],
    backing: .buffered, defer: false)
  var clicks: [String] = []
  var controls: [NSButton] = []
  var interrupted = false

  init(_ test: CourierCase) {
    self.test = test
    super.init()
    window.title = "DeepDive   /   Dispatch lab"
    window.appearance = NSAppearance(named: .darkAqua)
    window.isMovable = false
    window.center()
    render()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func render() {
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 444))
    window.contentView = view
    func label(_ text: String, _ y: Int, _ size: CGFloat, _ color: NSColor = .labelColor) {
      let field = NSTextField(labelWithString: text)
      field.font = .systemFont(ofSize: size, weight: .semibold)
      field.textColor = color
      field.alignment = .center
      field.frame = NSRect(x: 10, y: y, width: 660, height: Int(size * 1.45))
      view.addSubview(field)
    }
    let n = clicks.count
    controls = []
    if n == 0 {
      label("Order register", 366, 28)
      for (i, person) in test.people.enumerated() {
        label(person + "   —   " + test.original[person]!, 320 - 36 * i, 22)
      }
    } else if n <= test.parcels.count {
      label("Sorting    \(n) / \(test.parcels.count)", 365, 26)
      label(test.updates[n - 1]?.message ?? "No order change", 265, 23, .systemYellow)
      label("Parcel destination: " + test.parcels[n - 1], 182, 29)
    } else if n < test.count {
      let i = n - test.parcels.count - 1
      label("Delivery    \(i + 1) / \(test.people.count)", 365, 26)
      label("Choose the final order for", 291, 21, .secondaryLabelColor)
      label(test.recipients[i], 218, 37)
    } else {
      label("Dispatch complete", 250, 32, .systemGreen)
      label("18 parcels sorted   ·   6 orders recorded", 190, 22)
      return
    }
    for (i, text) in test.choices[n].enumerated() {
      let b = NSButton(title: text, target: self, action: #selector(pick(_:)))
      b.bezelStyle = .regularSquare
      b.font = .systemFont(ofSize: 23, weight: .medium)
      b.frame = NSRect(
        x: n == 0 ? 245 : 25 + 213 * (i % 3), y: 40 + 80 * (i / 3),
        width: 190, height: 62)
      view.addSubview(b)
      controls.append(b)
    }
  }

  func hit(_ point: CGPoint) -> Bool {
    guard let top = NSScreen.screens.first?.frame.maxY else { return false }
    let local = window.convertPoint(fromScreen: CGPoint(x: point.x, y: top - point.y))
    return controls.contains { $0.frame.insetBy(dx: 2, dy: 2).contains(local) }
  }

  @objc func pick(_ button: NSButton) {
    guard controls.contains(button),
      NSApp.currentEvent?.cgEvent?.getIntegerValueField(.eventSourceUserData) == Desktop.eventTag
    else {
      interrupted = true
      return
    }
    clicks.append(button.title)
    print("receipt", clicks.count, button.title)
    fflush(stdout)
    render()
  }
}

@MainActor func runCourier(seed: UInt64) async throws {
  let key: String?
  if CommandLine.arguments.contains("--ask-key") {
    let alert = NSAlert()
    alert.messageText = "DeepDive · Courier"
    alert.informativeText = "只在本次基准运行中使用。仅发送模拟订单窗口至 api.deepseek.com，最多 36 次请求。"
    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
    field.placeholderString = "DeepSeek API Key"
    alert.accessoryView = field
    alert.addButton(withTitle: "开始测试")
    alert.addButton(withTitle: "取消")
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty
    else { throw Issue("Cancelled") }
    key = field.stringValue
    field.stringValue = ""
  } else {
    key = nil
  }
  let s = Session()
  s.remember = false
  s.mode = .pilot
  s.stepLimit = 30
  s.allowNavigation = false
  s.reviewModel = ""
  let test = CourierCase(seed: seed)
  let lab = CourierWindow(test)
  let id = CGWindowID(lab.window.windowNumber)
  defer {
    s.stop()
    lab.window.orderOut(nil)
  }
  let target = Target(.current)
  let service = try Service("https://api.deepseek.com/chat/completions", "deepseek-flash")
  try await Task.sleep(for: .milliseconds(650))
  let frame = try await Desktop.capture(target, expected: id, recognize: false)
  guard AXIsProcessTrusted(), NSApp.isActive else { throw Issue("Check accessibility and focus") }
  s.target = target
  s.goal = """
    In this local simulation memorize the six original orders, then click Start. \
    On every Sorting screen apply any update, swap of current orders or restore to original, \
    and click the parcel destination. On Delivery select each named customer's final item. \
    Repeated products are allowed. Finish only at Dispatch complete. Use click_text with the \
    exact button title. Before Start and when orders change, use a # memo line to keep the \
    original and current name to item mappings. Never use any other app.
    """
  let job = Pilot(session: s, service: service, first: frame)
  s.phase = .busy
  s.pilot = job
  job.labWindow = id
  let recording = try await CourierRecording(window: lab.window)
  recording?.observe(lab, s)
  let start = Date()
  print("Courier seed", seed, "window", id)
  fflush(stdout)
  try await job.start(frame, sessionKey: key)
  var approvals = 0
  var reason = "timeout"
  while Date().timeIntervalSince(start) < 300 {
    recording?.observe(lab, s)
    if lab.interrupted || !NSApp.isActive {
      reason = "external input or loss of focus"
      break
    }
    if s.phase == .review {
      guard let d = s.decision, let x = d.x, let y = d.y, d.action == "click",
        let shot = s.shot, shot.window == id, shot.target.pid == getpid(),
        approvals == lab.clicks.count, approvals < test.count
      else {
        reason = "invalid review"
        break
      }
      let r = try shot.region(x, y)
      guard lab.hit(CGPoint(x: r.midX, y: r.midY)) else {
        reason = "outside controls \(x),\(y)"
        break
      }
      approvals += 1
      s.next()
    } else if s.phase != .busy {
      reason = s.status
      break
    }
    try await Task.sleep(for: .milliseconds(50))
  }
  var report = test.grade(lab.clicks)
  let passed =
    report["strict"] as? Bool == true && s.phase == .verify
    && approvals == lab.clicks.count && s.trail.count == lab.clicks.count && s.reviews > 0
  report["passed"] = passed
  report["seed"] = seed
  report["phase"] = String(describing: s.phase)
  report["actions"] = s.trail.count
  report["original"] = test.original
  report["destinations"] = test.parcels
  report["recipients"] = test.recipients
  report["changes"] = test.parcels.indices.compactMap { i in
    test.updates[i].map { "\(i + 1): " + $0.message }
  }
  report["clicks"] = lab.clicks
  report["reviews"] = s.reviews
  report["frames"] = s.liveFrames
  report["seconds"] = Int(Date().timeIntervalSince(start))
  report["meter"] = job.meter
  report["reason"] = String(reason.prefix(250))
  print(
    "REPORT",
    String(
      decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]),
      as: UTF8.self))
  if let recording {
    recording.observe(lab, s, score: report["score"] as? Int)
    try await Task.sleep(for: .seconds(4))
    try await recording.stop()
  }
  if !passed { throw Issue("Courier did not pass") }
}

// No inference and no screen input. Exercise the scorer and exact-label grounding.
@MainActor func checkCourier() async throws {
  let test = CourierCase(seed: 621)
  let p = test.people
  let source = p.map { test.original[$0]! }
  let final = Dictionary(uniqueKeysWithValues: zip(p, [0, 3, 1, 4, 3, 5].map { source[$0] }))
  let correct = ["Start"] + test.parcels + test.recipients.map { final[$0]! }
  guard test.grade(correct)["strict"] as? Bool == true,
    test.grade(Array(correct.dropLast()))["strict"] as? Bool == false,
    test.grade(correct + ["North"])["strict"] as? Bool == false
  else { throw Issue("incorrect grading") }
  for i in correct.indices {
    var wrong = correct
    wrong[i] = "other"
    guard test.grade(wrong)["strict"] as? Bool == false else { throw Issue("missed error") }
  }
  let lab = CourierWindow(test)
  defer { lab.window.orderOut(nil) }
  try await Task.sleep(for: .milliseconds(650))
  let recording = try await CourierRecording(window: lab.window)
  for n in [0, 2, 19, 20, 21, 22, 23, 24] {
    lab.clicks = Array(correct.prefix(n))
    lab.render()
    try await Task.sleep(for: .milliseconds(500))
    let shot = try await Desktop.capture(
      Target(.current), expected: CGWindowID(lab.window.windowNumber))
    for button in lab.controls {
      let box: CGRect
      do { box = try await Desktop.textBox(button.title, in: shot) } catch {
        throw Issue("OCR failed for \(button.title) at \(n): \(shot.text)")
      }
      guard let top = NSScreen.screens.first?.frame.maxY,
        button.frame.contains(
          lab.window.convertPoint(fromScreen: CGPoint(x: box.midX, y: top - box.midY)))
      else { throw Issue("wrong location for \(button.title)") }
    }
  }
  try await recording?.stop()
}
