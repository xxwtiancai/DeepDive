import SwiftUI

/// The compositor moves two soft lights along the actual perimeter. SwiftUI
/// updates to the task text must not restart the animation or drive its frames.
struct ActivityBorder: NSViewRepresentable {
  func makeNSView(context: Context) -> BorderView { BorderView() }
  func updateNSView(_ view: BorderView, context: Context) {}
  static func dismantleNSView(_ view: BorderView, coordinator: ()) { view.stop() }

  final class BorderView: NSView {
    private let rail = CALayer()
    private let outline = CAShapeLayer()
    private let lights = [CAGradientLayer(), CAGradientLayer()]
    private var renderedSize = CGSize.zero
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      layer?.addSublayer(rail)
      outline.fillColor = nil
      outline.strokeColor = NSColor.white.cgColor
      outline.lineWidth = 1.8
      rail.mask = outline
      for (light, color) in zip(
        lights,
        [
          NSColor(srgbRed: 0.48, green: 0.89, blue: 1, alpha: 1),
          NSColor(srgbRed: 0.76, green: 0.67, blue: 1, alpha: 1),
        ])
      {
        light.type = .radial
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        light.colors = [0.99, 0.91, 0.48, 0.11, 0].map { color.withAlphaComponent($0).cgColor }
        rail.addSublayer(light)
      }
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window == nil { stop() } else { needsLayout = true }
    }

    override func viewDidChangeBackingProperties() {
      super.viewDidChangeBackingProperties()
      outline.contentsScale = window?.backingScaleFactor ?? 1
    }

    override func layout() {
      super.layout()
      guard let window, !bounds.isEmpty, renderedSize != bounds.size else { return }
      renderedSize = bounds.size
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      rail.frame = bounds
      outline.frame = rail.bounds
      outline.contentsScale = window.backingScaleFactor
      let path = RoundedRectangle(cornerRadius: 26, style: .continuous)
        .inset(by: outline.lineWidth / 2).path(in: rail.bounds).cgPath
      outline.path = path
      let radius = min(200, bounds.height * 0.8)
      let start = CACurrentMediaTime()
      for (index, light) in lights.enumerated() {
        light.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        let lap = CAKeyframeAnimation(keyPath: "position")
        lap.path = path
        lap.calculationMode = .paced
        lap.duration = 4.8
        lap.beginTime = light.convertTime(start, from: nil)
        lap.timeOffset = Double(index) * lap.duration / 2
        lap.repeatCount = .infinity
        light.add(lap, forKey: "lap")
      }
    }

    func stop() {
      lights.forEach { $0.removeAnimation(forKey: "lap") }
      renderedSize = .zero
    }
  }
}
