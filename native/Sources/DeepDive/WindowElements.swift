import AppKit
import FreefallKit

/// Only control numbers, roles and screen geometry leave the Swift host.
/// Keep the Freefall handles and names local, bound to a single observation.
typealias WindowEntry = ElementEntry<AXNode>
struct WindowElements {
  let entries: [WindowEntry]
  let windows: Int
  let complete: Bool

  static func read(_ frame: Shot) -> Self? {
    guard AXIsProcessTrusted(), frame.target.app != nil else { return nil }
    let pid = frame.target.pid
    let app = AXNode.application(pid: pid)
    AXUIElementSetMessagingTimeout(app.element, 0.06)
    let windows = app.windows
    let candidates = windows.filter { $0.frame == frame.rect }
    guard candidates.count == 1, let root = candidates.first else { return nil }
    var queue: [(AXNode, String?)] = [(root, nil)]
    var found = [WindowEntry]()
    let start = ContinuousClock.now
    var index = 0
    var complete = true
    while index < queue.count {
      guard index < 480, start.duration(to: .now) < .milliseconds(110) else {
        complete = false
        break
      }
      let (node, inherited) = queue[index]
      index += 1
      guard node.pid == pid, !node.isSecure else { continue }
      let role = node.role
      let layer = ElementContext.layer(role: role, subrole: node.subrole) ?? inherited
      if AXNode.pressRoles.contains(role) || AXNode.textRoles.contains(role),
        let rect = node.frame, !rect.isEmpty, frame.rect.contains(rect),
        let snap = ElementReader.snapshot(node), snap.pid == pid
      {
        let sx = Double(frame.image.width) / frame.rect.width
        let sy = Double(frame.image.height) / frame.rect.height
        let info = AXElementInfo(
          role: role, title: snap.name,
          value: ["AXCheckBox", "AXRadioButton", "AXTab", "AXDisclosureTriangle"].contains(role)
            ? node.value : nil,
          x: Int((rect.minX - frame.rect.minX) * sx), y: Int((rect.minY - frame.rect.minY) * sy),
          w: Int(rect.width * sx), h: Int(rect.height * sy), layer: layer)
        found.append(WindowEntry(info: info, actionable: true, snapshot: snap, ref: node))
      }
      let children = node.children
      if queue.count + children.count > 480 { complete = false }
      queue.append(contentsOf: children.prefix(480 - queue.count).map { ($0, layer) })
    }
    let (entries, cut) = ElementOrdering.numbered(found, limit: 64)
    guard !entries.isEmpty else { return nil }
    return Self(entries: entries, windows: windows.count, complete: complete && !cut)
  }

  var controls: [String] {
    entries.compactMap { item in
      let info = item.info
      guard let n = info.n, item.snapshot.enabled else { return nil }
      return "\(n) \(info.role) \(info.x),\(info.y),\(info.w),\(info.h)"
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
