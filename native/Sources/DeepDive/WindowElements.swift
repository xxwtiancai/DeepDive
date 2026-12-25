import AppKit
import FreefallKit

/// Public exploration can also share visible link names and source locations.
/// Keep the Freefall handles and names local, bound to a single observation.
typealias WindowEntry = ElementEntry<AXNode>
struct WindowElements {
  let entries: [WindowEntry]
  let windows: Int
  let complete: Bool
  var page: String = ""

  static func read(_ frame: Shot) -> Self? {
    guard AXIsProcessTrusted(), frame.target.app != nil else { return nil }
    let pid = frame.target.pid
    let app = AXNode.application(pid: pid)
    AXUIElementSetMessagingTimeout(app.element, 0.06)
    let windows = app.windows
    let candidates = windows.filter { $0.frame == frame.rect }
    guard candidates.count == 1, let root = candidates.first else { return nil }
    // Freefall LiveSupport.AXSearch.collect scoped to the captured window.
    let m = Mapping(
      shotW: frame.image.width, shotH: frame.image.height,
      display: DisplayGeometry(
        id: frame.window, x: frame.rect.minX, y: frame.rect.minY,
        widthPt: frame.rect.width, heightPt: frame.rect.height, scale: 1))
    var stack: [(AXNode, String, String?)] = [(root, root.role, nil)]
    var found = [WindowEntry]()
    var seen = 0
    let start = ContinuousClock.now
    var complete = true
    var page = ""
    let browser = BrowserVisit.browser(frame.target.bundle)
    while let (node, role, inherited) = stack.popLast() {
      guard seen < 1500, start.duration(to: .now) < .milliseconds(300) else {
        complete = false
        break
      }
      seen += 1
      let subrole = node.subrole
      guard !ElementContext.isSecure(role: role, subrole: subrole), node.pid == pid else {
        continue
      }
      if browser, role == "AXWebArea", page.isEmpty,
        let box = node.frame, frame.rect.intersects(box),
        let address = BrowserVisit.address(node), let visit = try? BrowserVisit(address)
      {
        page = visit.articleCandidate ? address : visit.url.host ?? ""
      }
      let layer = ElementContext.layer(role: role, subrole: subrole) ?? inherited
      if AXNode.pressRoles.contains(role) || AXNode.textRoles.contains(role),
        let rect = node.frame, rect.width > 1, rect.height > 1, frame.rect.contains(rect),
        let r = shotRect(rect, m), let snap = ElementReader.snapshot(node), snap.pid == pid
      {
        let info = AXElementInfo(
          role: reportedRole(role: role, subrole: subrole), title: snap.name,
          id: browser && role == "AXLink" ? BrowserVisit.address(node) : nil,
          value: ["AXCheckBox", "AXRadioButton", "AXTab", "AXDisclosureTriangle"].contains(role)
            ? node.value : nil,
          x: r.x, y: r.y, w: r.w, h: r.h, layer: layer)
        found.append(WindowEntry(info: info, actionable: true, snapshot: snap, ref: node))
      }
      if !AXNode.textRoles.contains(role) {
        // SecureFieldMask.scanSecure puts web areas ahead of siblings.
        var tagged: [(AXNode, String, String?)] = []
        for child in node.children.prefix(1500).reversed() {
          if start.duration(to: .now) >= .milliseconds(300) {
            complete = false
            break
          }
          AXUIElementSetMessagingTimeout(child.element, 0.08)
          tagged.append((child, child.role, layer))
        }
        stack += tagged.filter { $0.1 != "AXWebArea" } + tagged.filter { $0.1 == "AXWebArea" }
      }
    }
    let (entries, cut) = ElementOrdering.numbered(found, limit: 64)
    guard !entries.isEmpty else { return nil }
    return Self(entries: entries, windows: windows.count, complete: complete && !cut, page: page)
  }

  public static func reportedRole(role: String, subrole: String) -> String {
    role == "AXTextField" && subrole == "AXSearchField" ? "AXSearchField" : role
  }

  static func shotRect(_ f: CGRect, _ m: Mapping) -> (x: Int, y: Int, w: Int, h: Int)? {
    guard let p0 = m.toShot(f.minX, f.minY),
      let p1 = m.toShot(
        min(f.maxX, m.display.x + m.display.widthPt - 0.5),
        min(f.maxY, m.display.y + m.display.heightPt - 0.5))
    else { return nil }
    return (p0.x, p0.y, max(1, p1.x - p0.x), max(1, p1.y - p0.y))
  }

  func wire(publicSearch: Bool) -> [Packet] {
    entries.compactMap { item in
      let info = item.info
      guard let n = info.n, item.snapshot.enabled else { return nil }
      var row: Packet = [
        "n": n, "role": info.role, "x": info.x, "y": info.y, "w": info.w, "h": info.h,
      ]
      // Local worker only. parse_table drops these fields before prompt construction.
      if ["AXButton", "AXMenuItem", "AXLink", "AXMenuButton"].contains(info.role) {
        row["gateLabel"] = String(item.snapshot.name.prefix(320))
        if info.role == "AXLink", let raw = info.id, let url = URL(string: raw) {
          row["gatePath"] = String(url.path.prefix(400))
        }
      }
      if let layer = info.layer { row["layer"] = layer }
      if publicSearch, info.role == "AXLink", let raw = info.id, let visit = try? BrowserVisit(raw)
      {
        let name =
          item.snapshot.name.components(separatedBy: "\u{1F}").prefix(2).first { !$0.isEmpty } ?? ""
        let title = NoteFilter.clean(String(name.prefix(90))) ?? ""
        row["title"] = [visit.url.host ?? "", title].joined(separator: " ")
      }
      return row
    }
  }

  static func valid(_ entry: WindowEntry, hit: AXUIElement?) -> Bool {
    guard let hit, CFEqual(hit, entry.ref.element), entry.snapshot.enabled,
      let now = ElementReader.snapshot(entry.ref), now.enabled,
      ElementCheck.changed(entry.snapshot, now) == nil
    else { return false }
    return true
  }
}

/// Freefall brain/loop.py _small_change and _already_changing. Only unsolicited
/// motion is eligible. Never suppress the capture required to verify an input.
struct MotionWatch {
  private var areas: [CGRect] = []
  mutating func skip(
    rect: [Int], width: Int, height: Int, base: WindowElements?, now: WindowElements?
  ) -> Bool {
    guard rect.count == 4, let base, let now, base.windows == now.windows else { return false }
    let area = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
    if area.width * area.height < Double(width * height) * 0.02 { return true }
    if !areas.contains(where: { $0.insetBy(dx: -8, dy: -8).contains(area) }) {
      areas = Array((areas + [area]).suffix(16))
      return false
    }
    return base.complete && now.complete && ElementOrdering.sameTable(base.entries, now.entries)
  }
}
