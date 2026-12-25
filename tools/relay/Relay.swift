import AppKit
import SwiftUI

/// Standalone keyboard task. Only the focused window's arrow keys change the board.
struct Route {
  static let parcel = 7
  static let destination = 14
  static let rocks: Set<Int> = [0, 2, 8, 11, 16, 18]
  var trail = [10]
  var position: Int { trail.last! }
  var loaded: Bool { trail.contains(Self.parcel) }
  var delivered: Bool { loaded && position == Self.destination }
  var bumps = 0

  mutating func move(_ key: UInt16) {
    guard !delivered else { return }
    let next: Int
    switch key {
    case 123: next = position % 5 == 0 ? -1 : position - 1
    case 124: next = position % 5 == 4 ? -1 : position + 1
    case 125: next = position + 5
    case 126: next = position - 5
    default: return
    }
    guard (0..<20).contains(next), !Self.rocks.contains(next) else {
      bumps += 1
      return
    }
    trail.append(next)
  }
}

private let mint = Color(red: 0.42, green: 0.97, blue: 0.8)
private let amber = Color(red: 1, green: 0.77, blue: 0.35)
private let violet = Color(red: 0.74, green: 0.68, blue: 1)
private let navy = Color(red: 0.065, green: 0.09, blue: 0.16)

final class Board: ObservableObject {
  @Published var route = Route()
}

struct Grid: View {
  @ObservedObject var board: Board
  var route: Route { board.route }
  func point(_ n: Int) -> CGPoint {
    CGPoint(x: (n % 5) * 124 + 59, y: (n / 5) * 111 + 52)
  }

  @ViewBuilder func cell(_ n: Int) -> some View {
    let rock = Route.rocks.contains(n)
    let end = n == Route.destination
    let pick = n == Route.parcel && !route.loaded
    let tint = end ? violet : pick ? amber : Color.white
    RoundedRectangle(cornerRadius: 17)
      .fill(tint.opacity(rock ? 0.018 : end || pick ? 0.17 : 0.078))
      .overlay {
        if rock {
          Image(systemName: "mountain.2.fill").font(.system(size: 36)).foregroundStyle(
            .white.opacity(0.4))
        } else if end || pick {
          VStack(spacing: 6) {
            Image(systemName: end ? "flag.fill" : "shippingbox.fill").font(.system(size: 30))
            Text(end ? "终点" : "取件").font(.system(size: 16, weight: .bold))
          }.foregroundStyle(tint)
        } else {
          Circle().fill(.white.opacity(0.23)).frame(width: 6, height: 6)
        }
      }
      .frame(width: 117, height: 104).position(point(n))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill").foregroundStyle(
          mint)
        Text("Relay").font(.system(size: 29, weight: .bold, design: .rounded))
        Spacer()
        Text(route.delivered ? "已送达" : route.loaded ? "运往终点" : "等待取件")
          .foregroundStyle(route.delivered ? mint : route.loaded ? violet : amber)
      }.font(.system(size: 22, weight: .semibold))
      ZStack(alignment: .topLeading) {
        ForEach(0..<20, id: \.self) { n in cell(n) }
        Path { path in
          path.addLines(route.trail.map(point))
        }.stroke(
          mint.opacity(0.6), style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [4, 10]))
        VStack(spacing: 5) {
          Image(systemName: route.delivered ? "checkmark.circle.fill" : "truck.box.fill")
            .font(.system(size: 31, weight: .semibold))
          Text(route.delivered ? "送达" : "小车").font(.system(size: 15, weight: .bold))
        }.foregroundStyle(navy).frame(width: 88, height: 84)
          .background(mint, in: RoundedRectangle(cornerRadius: 24))
          .shadow(color: mint.opacity(0.22), radius: 13)
          .position(point(route.position))
      }.frame(width: 614, height: 437)
      HStack {
        Text("方向键移动  ·  避开山峰").foregroundStyle(.secondary)
        Spacer()
        Text("\(route.trail.count - 1) 步   /   \(route.bumps) 次碰撞").monospacedDigit()
      }.font(.system(size: 18, weight: .medium))
    }.padding(28)
      .background(
        LinearGradient(
          colors: [Color(red: 0.13, green: 0.19, blue: 0.28), navy], startPoint: .topLeading,
          endPoint: .bottomTrailing)
      )
      .foregroundStyle(.white).environment(\.colorScheme, .dark)
  }
}

final class GameWindow: NSWindow {
  let board = Board()
  override func keyDown(with event: NSEvent) {
    guard (123...126).contains(event.keyCode), !event.isARepeat else { return }
    withAnimation(.easeInOut(duration: 0.15)) { board.route.move(event.keyCode) }
    let r = board.route
    print(
      "cell=\(r.position) moves=\(r.trail.count-1) bumps=\(r.bumps) loaded=\(r.loaded) delivered=\(r.delivered)"
    )
    fflush(stdout)
  }
}

@main struct Relay {
  @MainActor static func main() {
    if CommandLine.arguments.contains("--check") {
      var route = Route()
      route.move(123)
      route.move(124)
      precondition(route.position == 10 && route.bumps == 2)
      route = Route()
      for key: UInt16 in [126, 124, 124, 125, 124, 124] { route.move(key) }
      precondition(route.delivered && route.trail.count == 7 && route.bumps == 0)
      route.move(123)
      precondition(route.position == 14)
      precondition(!Route(trail: [14]).delivered)
      print("Relay checks passed")
      return
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let view = NSHostingView(rootView: Grid(board: Board()))
    let window = GameWindow(
      contentRect: NSRect(origin: .zero, size: view.fittingSize),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.title = "Relay"
    window.appearance = NSAppearance(named: .darkAqua)
    view.rootView = Grid(board: window.board)
    window.contentView = view
    if let area = NSScreen.main?.visibleFrame {
      window.setFrameOrigin(
        CGPoint(
          x: max(area.minX, area.midX - window.frame.width - 45),
          y: area.midY - window.frame.height / 2))
    }
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    app.run()
  }
}
