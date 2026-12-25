import AppKit
import FreefallKit
import MiniSkydiveKit

typealias Packet = [String: Any]

/// One child per task. Control messages and screenshots never traverse a local listening port.
@MainActor final class Engine {
  let process = Process()
  private let input = Pipe(), output = Pipe()
  private let writer = DispatchQueue(label: "DeepDive.worker.input")
  private var lines: Task<Void, Never>?
  private var busy = false
  private var closed = false
  var receive: (Packet) async throws -> Void = { _ in }
  var error: (String) -> Void = { _ in }

  static var executable: URL {
    Journal.file.deletingLastPathComponent().appendingPathComponent("engine-v1/bin/python")
  }
  static var script: URL {
    if Bundle.main.bundleIdentifier == "io.github.xxwtiancai.DeepDive",
      let path = Bundle.main.resourceURL
    {
      return path.appendingPathComponent("engine/worker.py")
    }
    return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
      "engine/worker.py")
  }
  static var voiceExecutable: URL {
    Journal.file.deletingLastPathComponent().appendingPathComponent("voice-v1/bin/python")
  }
  static var voiceScript: URL {
    script.deletingLastPathComponent().appendingPathComponent("voice.py")
  }
  func start(voice: Bool = false) throws {
    let executable = voice ? Self.voiceExecutable : Self.executable
    let script = voice ? Self.voiceScript : Self.script
    guard FileManager.default.isExecutableFile(atPath: executable.path),
      FileManager.default.fileExists(atPath: script.path)
    else { throw Issue(voice ? "请先安装本地语音模型。" : "连续执行引擎未安装，请运行 make app。") }
    process.executableURL = executable
    process.arguments = ["-I", "-B", "-u", script.path]
    process.environment = [
      "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": NSHomeDirectory(),
    ]
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let stream = output.fileHandleForReading
    lines = Task { [weak self] in
      do {
        for try await line in stream.bytes.lines {
          guard let self, !closed, !Task.isCancelled else { return }
          guard let msg = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Packet else {
            throw Issue("引擎协议错误。")
          }
          try await receive(msg)
        }
        if self?.closed == false { self?.error("引擎连接中断，已停止。") }
      } catch {
        if self?.closed == false { self?.error(error.localizedDescription) }
      }
    }
  }

  func write(_ packet: Packet, motion: Bool = false) {
    guard !closed, !(motion && busy) else { return }
    guard var data = try? JSONSerialization.data(withJSONObject: packet) else {
      error("无法编码消息。")
      return
    }
    data.append(10)
    if motion { busy = true }
    let pipe = input.fileHandleForWriting
    let payload = data
    writer.async { [weak self] in
      do { try pipe.write(contentsOf: payload) } catch {
        DispatchQueue.main.async { [weak self] in
          if self?.closed == false { self?.error("引擎已停止接收。") }
        }
      }
      if motion { DispatchQueue.main.async { [weak self] in self?.busy = false } }
    }
  }
  func close() {
    if closed { return }
    closed = true
    lines?.cancel()
    if process.isRunning { process.terminate() }
    let pipe = input.fileHandleForWriting
    writer.async { try? pipe.close() }
  }
}

/// Action identity is the native observation token, independent of the model's own step count.
@MainActor final class LiveFeed {
  var stream: ScreenCaptureEngine?
  var cache: [String: Shot] = [:]
  var order: [String] = []
  var changed: (Packet) -> Void = { _ in }
  var failed: (String) -> Void = { _ in }
  var frames = 0
  var bytes = 0
  private var generation = UUID()
  var publicSearch = false
  private var history = FrameHistory()
  private var sequences: [String: UInt32] = [:]
  private var plannedSeq: UInt32?
  private let clock = SessionClock()
  func stale(x: Int, y: Int, on shot: Shot) -> Bool {
    guard let plannedSeq else { return true }
    guard history.entries.contains(where: { $0.seq == plannedSeq }) else { return true }
    return history.isStale(
      seq: plannedSeq, now: clock.now(),
      point: (x * shot.image.width / 1000, y * shot.image.height / 1000))
  }
  private var revision = UUID()
  private var reading = false
  private var baseline: WindowElements?
  private var motion = MotionWatch()
  private var views: [String: WindowElements] = [:]
  private(set) var planned: WindowElements?
  func bind(_ key: String?) {
    plannedSeq = key.flatMap { sequences[$0] }
    planned = key.flatMap { views[$0] }
    baseline = planned
  }
  func observe(_ frame: Shot) async throws -> Packet {
    revision = UUID()
    let id = revision
    let table = await Task.detached { WindowElements.read(frame) }.value
    guard revision == id else { throw CancellationError() }
    guard !ActionCheck.secureFocus(frame.target) else { throw Issue("已停止采集安全输入框。") }
    baseline = table
    return packet(frame, table: table)
  }
  private func packet(_ frame: Shot, table: WindowElements?, rect: [Int]? = nil) -> Packet {
    let key = UUID().uuidString
    let seq = UInt32(frames + 1)
    history.record(seq: seq, ts: clock.now(), changedRect: rect)
    sequences[key] = seq
    cache[key] = frame
    order.append(key)
    views[key] = table
    while order.count > 12 {
      let expired = order.removeFirst()
      cache[expired] = nil
      views[expired] = nil
      sequences[expired] = nil
    }
    frames += 1
    bytes += frame.jpeg.count
    let shareLinks = publicSearch && BrowserVisit.browser(frame.target.bundle)
    return [
      "view": key, "sequence": seq, "elements": table?.wire(publicSearch: shareLinks) ?? [],
      "page": shareLinks ? (table?.page ?? "") : "", "truncated": table?.complete == false,
      "jpeg": frame.jpeg.base64EncodedString(),
      "width": frame.image.width,
      "height": frame.image.height, "app": frame.target.name,
      "focused_blank_editor": ActionCheck.focusedBlankEditor(frame),
    ]
  }
  func watch(_ anchor: Shot) async throws {
    stop()
    if anchor.target.app != nil && AXIsProcessTrusted() {
      ManualAccessibility.enableManualAccessibility(pid: anchor.target.pid)
    }
    let token = generation
    let source = ScreenCaptureEngine()
    stream = source
    source.onFrame = { [weak self] data, meta in
      guard meta.changedRect.count == 4, meta.changedRect[2] > 0,
        let provider = CGDataProvider(data: data as CFData),
        let image = CGImage(
          jpegDataProviderSource: provider, decode: nil, shouldInterpolate: false,
          intent: .defaultIntent)
      else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, generation == token, image.width == anchor.image.width,
          image.height == anchor.image.height
        else { return }
        let frame = Shot(
          target: anchor.target, window: anchor.window, rect: anchor.rect, image: image, jpeg: data,
          marks: [])
        guard !reading else { return }
        reading = true
        let id = revision
        Task {
          defer { self.reading = false }
          let table = await Task.detached { WindowElements.read(frame) }.value
          guard self.generation == token, self.revision == id, !ActionCheck.secureFocus(frame.target) else { return }
          let quiet = self.motion.skip(
            rect: meta.changedRect, width: meta.width, height: meta.height,
            base: self.baseline, now: table)
          var packet = self.packet(frame, table: table, rect: meta.changedRect)
          packet["kind"] = "motion"
          packet["quiet"] = quiet
          packet["ratio"] = meta.changeRatio
          self.changed(packet)
        }
      }
    }
    source.onError = { [weak self] _ in
      DispatchQueue.main.async { [weak self] in
        if self?.generation == token { self?.failed("窗口流已断开，请检查目标应用。") }
      }
    }
    try await source.start(windowID: anchor.window, pid: anchor.target.pid)
    if token != generation {
      await source.stop()
      throw CancellationError()
    }
  }
  func stop() {
    generation = UUID()
    if let stream {
      ManualAccessibility.restoreManualAccessibility()
      Task { await stream.stop() }
    }
    stream = nil
    revision = UUID()
    history = FrameHistory()
    plannedSeq = nil
    sequences.removeAll()
    views.removeAll()
    planned = nil
    baseline = nil
    motion = MotionWatch()
    cache.removeAll()
    order.removeAll()
  }
}
