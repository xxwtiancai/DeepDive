import AVFoundation
import AppKit
import ScreenCaptureKit

// Opt-in, lab-only recording. No display capture or fallback to a different window.
@MainActor final class CourierRecording {
  private var finish: (() async throws -> Void)?
  private var origin = 0.0
  private var previous = ""
  private let movie: URL
  private var events: [Packet] = []

  init?(window: NSWindow) async throws {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: "--record-courier") else { return nil }
    guard #available(macOS 15, *), args.indices.contains(i + 1),
      args[i + 1].hasSuffix(".mp4")
    else { throw Issue("Recording requires macOS 15+ and an .mp4 path") }
    movie = URL(fileURLWithPath: args[i + 1])
    guard !FileManager.default.fileExists(atPath: movie.path),
      !FileManager.default.fileExists(atPath: movie.appendingPathExtension("json").path)
    else { throw Issue("Choose a new recording path") }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    guard
      let own = content.windows.first(where: {
        $0.windowID == CGWindowID(window.windowNumber)
          && $0.owningApplication?.processID == getpid()
      })
    else { throw Issue("Missing Courier window") }
    let filter = SCContentFilter(desktopIndependentWindow: own)
    let scale = max(1, CGFloat(filter.pointPixelScale))
    let config = SCStreamConfiguration()
    config.ignoreShadowsSingleWindow = true
    config.width = Int(own.frame.width * scale)
    config.height = Int(own.frame.height * scale)
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = true
    config.showMouseClicks = true
    config.capturesAudio = false
    config.captureMicrophone = false
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    let stream = SCStream(
      filter: filter,
      configuration: config, delegate: nil)
    let options = SCRecordingOutputConfiguration()
    options.outputURL = movie
    let monitor = RecordingMonitor()
    let writer = SCRecordingOutput(configuration: options, delegate: monitor)
    try stream.addRecordingOutput(writer)
    try await stream.startCapture()
    try await monitor.wait(forEnd: false)
    origin = ProcessInfo.processInfo.systemUptime
    finish = {
      try await stream.stopCapture()
      try await monitor.wait(forEnd: true)
    }
  }

  func observe(_ lab: CourierWindow, _ session: Session, score: Int? = nil) {
    let key = "\(lab.clicks.count)/\(session.reviews)/\(score ?? -1)"
    guard key != previous else { return }
    previous = key
    var event: Packet = [
      "seconds": ProcessInfo.processInfo.systemUptime - origin,
      "actions": lab.clicks.count, "last": lab.clicks.last ?? "", "reviews": session.reviews,
    ]
    if let score { event["score"] = score }
    events.append(event)
  }

  func stop() async throws {
    try await finish?()
    finish = nil
    try JSONSerialization.data(withJSONObject: events, options: [.sortedKeys, .prettyPrinted])
      .write(to: movie.appendingPathExtension("json"), options: .withoutOverwriting)
  }
}

@available(macOS 15, *)
private final class RecordingMonitor: NSObject, SCRecordingOutputDelegate {
  @MainActor private var started = false
  @MainActor private var ended = false
  @MainActor private var failure: Error?
  func recordingOutputDidStartRecording(_ output: SCRecordingOutput) {
    Task { @MainActor in started = true }
  }
  func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) {
    Task { @MainActor in ended = true }
  }
  func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) {
    Task { @MainActor in failure = error }
  }
  @MainActor func wait(forEnd: Bool) async throws {
    for _ in 0..<200 {
      if let failure { throw failure }
      if forEnd ? ended : started { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw Issue("Courier recording timed out")
  }
}
