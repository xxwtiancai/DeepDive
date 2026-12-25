// Freefall 75d63e7 native table checks, stripped of wire protocol and command tests.
import Foundation
import FreefallKit

struct ElementTableTests {
  func snap(
    _ role: String = "AXButton", name: String = "Send", f: [Double] = [10, 20, 60, 24],
    enabled: Bool = true, pid: Int32 = 42
  )
    -> ElementSnapshot
  {
    ElementSnapshot(role: role, name: name, frame: f, enabled: enabled, pid: pid)
  }

  func staleCheckComparesRoleNameAndFrame() {
    let then = snap()
    precondition(ElementCheck.changed(then, snap()) == nil)
    precondition(ElementCheck.changed(then, snap(f: [10.6, 20, 60, 24.4])) == nil)  // rounding
    precondition(ElementCheck.changed(then, snap(enabled: false)) == nil)  // reported separately
    precondition(ElementCheck.changed(then, nil) == "element gone")
    precondition(ElementCheck.changed(then, snap("AXStaticText")) == "role changed")
    precondition(ElementCheck.changed(then, snap(name: "Delete")) == "label changed")
    precondition(ElementCheck.changed(then, snap(f: [10, 60, 60, 24])) == "frame changed")
    precondition(ElementCheck.changed(then, snap(pid: 7)) == "element in another process")
  }

  func entry(_ role: String, _ x: Int, _ y: Int, actionable: Bool, enabled: Bool = true, ref: Int)
    -> ElementEntry<Int>
  {
    ElementEntry(
      info: AXElementInfo(role: role, title: "t\(ref)", x: x, y: y, w: 10, h: 10),
      actionable: actionable,
      snapshot: snap(role, name: "t\(ref)", enabled: enabled), ref: ref)
  }

  func tableListsActionableFirstInReadingOrderAndCaps() {
    let items = [
      entry("AXStaticText", 0, 0, actionable: false, ref: 1),
      entry("AXButton", 50, 100, actionable: true, ref: 2),
      entry("AXButton", 10, 100, actionable: true, ref: 3),
      entry("AXButton", 0, 0, actionable: true, enabled: false, ref: 4),
      entry("AXTextField", 0, 40, actionable: true, ref: 5),
    ]
    let (all, cut) = ElementOrdering.numbered(items)
    precondition(all.map(\.ref) == [5, 3, 2, 4, 1] && !cut)
    precondition(all.map { $0.info.n } == [1, 2, 3, 4, 5])
    precondition(all[3].info.enabled == false && all[0].info.enabled == nil)
    let (few, cut2) = ElementOrdering.numbered(items, limit: 2)
    precondition(few.map(\.ref) == [5, 3] && cut2)
    precondition(ElementOrdering.sameTable(all, ElementOrdering.numbered(items).0))
    precondition(!ElementOrdering.sameTable(all, few))
  }

  func storeKeepsTheLastTables() {
    var s = ElementTableStore<Int>(capacity: 2)
    let (t, _) = ElementOrdering.numbered([entry("AXButton", 0, 0, actionable: true, ref: 9)])
    let a = s.add(t)
    let b = s.add(t)
    let c = s.add(t)
    precondition(Set([a, b, c]).count == 3 && s.latest == c)
    precondition(s.lookup(table: a, n: 1) == nil)  // evicted
    precondition(s.lookup(table: c, n: 1)?.ref == 9 && s.lookup(table: c, n: 2) == nil)
  }

}
