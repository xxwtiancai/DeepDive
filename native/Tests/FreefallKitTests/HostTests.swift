import FreefallKit

func changeNearTargetInvalidatesOnlyOldPlans() {
  var history = FrameHistory()
  history.record(seq: 1, ts: 1, changedRect: nil)
  history.record(seq: 2, ts: 2, changedRect: [200, 100, 10, 10])
  precondition(!history.isStale(seq: 1, now: 2, point: (200, 100)))
  precondition(!history.isStale(seq: 1, now: 3, point: (100, 100)))
  precondition(history.isStale(seq: 1, now: 3, point: (180, 100)))
  precondition(!history.isStale(seq: 2, now: 5))
}

func denseGridCatchesSmallChanges() {
  var gate = FrameGate()
  var grid = [UInt8](repeating: 50, count: FrameGate.cols * FrameGate.rows)
  precondition(gate.feed(grid, width: 1280, height: 800) == [0, 0, 1280, 800])
  grid[2] = 56
  precondition(gate.feed(grid, width: 1280, height: 800) == nil)
  grid[2] = 57
  precondition(gate.feed(grid, width: 1280, height: 800) == [10, 0, 5, 5])
}

func realInputWins() {
  var arbiter = InputArbiter(tolerance: .assistive)
  precondition(
    arbiter.observe(.init(kind: .mouseDown, userData: 0x4445_4550, time: 1), agentBusy: true)
      == .ignore)
  for index in 1...3 {
    precondition(
      arbiter.observe(
        .init(kind: .mouseMove, time: Double(index) / 10, x: Double(index), y: 1), agentBusy: true)
        == .ignore)
  }
  precondition(
    arbiter.observe(.init(kind: .mouseMove, time: 0.4, x: 80, y: 1), agentBusy: true) == .interrupt)
  precondition(arbiter.observe(.init(kind: .mouseDown, time: 1), agentBusy: true) == .interrupt)
}
