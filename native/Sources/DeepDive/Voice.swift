import AVFoundation
import AppKit
import AudioTap
import CoreAudio
import MiniSkydiveKit
import Speech

// Keep the tap installed as Speech finishes a request. The next request
// buffers incoming audio until the previous final is delivered.
private final class SystemAudio: @unchecked Sendable {
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  func append(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    request?.append(buffer)
  }
  func replace(with next: SFSpeechAudioBufferRecognitionRequest?) {
    lock.lock()
    let last = request
    request = next
    lock.unlock()
    last?.endAudio()
  }
}

@MainActor final class Dictation {
  private lazy var engine = AVAudioEngine()
  var inputAvailable: Bool { hasInput() }
  private var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyDefaultInputDevice,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  private var listener: AudioObjectPropertyListenerBlock?
  func monitorInput(_ notify: @escaping (Bool) -> Void) {
    stopMonitoring()
    let handler: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      Task { @MainActor in
        guard let self, self.listener != nil else { return }
        let available = self.hasInput()
        notify(available)
        if self.tapped {
          self.stop()
          self.finished(available ? "麦克风已切换，请重新听写。" : Self.noInput)
        }
      }
    }
    if AudioObjectAddPropertyListenerBlock(
      AudioObjectID(kAudioObjectSystemObject), &address, .main, handler) == noErr
    {
      listener = handler
    }
    notify(hasInput())
  }
  func stopMonitoring() {
    guard let listener else { return }
    AudioObjectRemovePropertyListenerBlock(
      AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    self.listener = nil
  }
  private let hasInput: () -> Bool
  static let noInput = "没有可用麦克风。请连接麦克风，在「系统设置 → 声音 → 输入」选择设备，或继续打字。"

  init(hasInput: @escaping () -> Bool = MicCaptureEngine.systemHasDefaultAudioInputDevice) {
    self.hasInput = hasInput
  }

  // AVAudioEngine can report a non-zero output format even when the
  // underlying input device is missing (MiniSkydive #27).
  private func microphone() throws -> (AVAudioInputNode, AVAudioFormat) {
    guard hasInput() else { throw Issue(Self.noInput) }
    engine = AVAudioEngine()
    let node = engine.inputNode
    let hardware = node.inputFormat(forBus: 0)
    let format = node.outputFormat(forBus: 0)
    guard hardware.sampleRate > 0, hardware.channelCount > 0,
      format.sampleRate > 0, format.channelCount > 0
    else { throw Issue(Self.noInput) }
    return (node, format)
  }

  private func install(
    _ node: AVAudioInputNode, _ format: AVAudioFormat, block: @escaping AVAudioNodeTapBlock
  ) throws {
    guard hasInput(), DDInstallInputTap(node, format, block) else {
      throw Issue(Self.noInput)
    }
    tapped = true
  }
  let local = LocalSpeech()
  var speechBegan: () -> Void = {}
  var useLocal: Bool {
    LocalSpeech.available && !UserDefaults.standard.bool(forKey: "systemDictation")
  }
  var ready: Bool { local.ready || (input != nil && engine.isRunning) }
  private var tapped = false
  var decoding: () -> Void = {}
  private var silence: Task<Void, Never>?
  private let systemAudio = SystemAudio()
  private var systemTurn = UUID()
  private func nextRequest() -> SFSpeechAudioBufferRecognitionRequest {
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.requiresOnDeviceRecognition = true
    request.shouldReportPartialResults = true
    systemAudio.replace(with: request)
    input = request
    return request
  }
  private func finishSystemTurn(_ turn: UUID) {
    guard systemTurn == turn else { return }
    decoding()
    _ = nextRequest()
    silence?.cancel()
    timeout?.cancel()
    timeout = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .seconds(5)) } catch { return }
      guard let self, self.systemTurn == turn else { return }
      self.stop()
      self.finished("未收到最终识别结果，已关闭听写。")
    }
  }
  private func recognize(
    _ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest
  ) {
    let turn = UUID()
    systemTurn = turn
    var heard = false
    recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
      DispatchQueue.main.async {
        guard let self, self.systemTurn == turn else { return }
        let text = result?.bestTranscription.formattedString ?? ""
        if !heard && !text.isEmpty {
          heard = true
          self.speechBegan()
          guard self.systemTurn == turn else { return }
        }
        if result?.isFinal == true || error != nil {
          self.silence?.cancel()
          self.timeout?.cancel()
          // Speech reports 1110 for an empty recognition window.
          let noSpeech = !heard && (error as NSError?)?.code == 1110
          if error != nil && !noSpeech {
            self.stop()
            self.finished("系统听写中断，请重新开启麦克风。")
            return
          }
          let next = self.input === request ? self.nextRequest() : self.input
          guard let next else { return }
          self.recognize(recognizer, next)
          self.changed(text)
        } else if !text.isEmpty && self.input === request {
          self.silence?.cancel()
          self.silence = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            self?.finishSystemTurn(turn)
          }
        }
      }
    }
    timeout = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .seconds(45)) } catch { return }
      self?.finishSystemTurn(turn)
    }
  }
  private func closeMic() {
    if tapped {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }
  }
  private func transcribe(_ id: UUID, rate: Double) throws {
    try local.begin(
      rate: rate, streaming: true,
      speech: { [weak self] in
        if self?.token == id { self?.speechBegan() }
      },
      decoding: { [weak self] in
        if self?.token == id {
          self?.decoding()
        }
      },
      result: { [weak self] text, error in
        guard let self, self.token == id else { return }
        if let error {
          self.stop()
          self.finished(error)
        } else {
          self.changed(text ?? "")
        }
      })
  }

  private func beginLocal(_ id: UUID) throws {
    let (node, format) = try microphone()
    guard format.commonFormat == .pcmFormatFloat32, !format.isInterleaved
    else { throw Issue("当前麦克风格式不支持本地听写，请切换输入设备。") }
    try transcribe(id, rate: format.sampleRate)
    try install(node, format) { [weak self] buffer, _ in
      guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
      let count = Int(buffer.frameLength)
      let raw = Data(bytes: samples, count: count * MemoryLayout<Float>.size)
      var power: Float = 0
      for i in 0..<count { power += samples[i] * samples[i] }
      let magnitude = min(1, CGFloat(sqrt(power / Float(count))) * 10)
      DispatchQueue.main.async {
        guard let self, self.token == id else { return }
        self.local.submit(raw)
        self.level(magnitude)
      }
    }
    engine.prepare()
    try engine.start()
  }
  private var recognition: SFSpeechRecognitionTask?
  private var input: SFSpeechAudioBufferRecognitionRequest?
  private var token = UUID()
  private var timeout: Task<Void, Never>?
  var changed: (String) -> Void = { _ in }
  var finished: (String?) -> Void = { _ in }
  var level: (CGFloat) -> Void = { _ in }

  // A test can substitute PCM for the microphone, retaining the real recognizer
  // and the same result, cancellation and submission paths as the floating bar.
  var fixturePCM: Data?
  func begin() {
    stop()
    if let sample = fixturePCM {
      do {
        try transcribe(token, rate: 24000)
        for offset in stride(from: 0, to: sample.count, by: 4096) {
          local.submit(sample.subdata(in: offset..<min(sample.count, offset + 4096)))
        }
        // Leave endpoint detection to the same VAD as live capture.
        local.submit(Data(count: 24000 * MemoryLayout<Float>.size))
      } catch {
        stop()
        finished(error.localizedDescription)
      }
      return
    }
    guard hasInput() else {
      finished(Self.noInput)
      return
    }
    let id = token
    Task { @MainActor [self] in
      let mic = await AVCaptureDevice.requestAccess(for: .audio)
      guard id == token else { return }
      guard mic else {
        finished("请在系统设置中允许麦克风访问。")
        return
      }
      guard hasInput() else {
        finished(Self.noInput)
        return
      }
      if useLocal {
        do { try beginLocal(id) } catch {
          stop()
          finished(error.localizedDescription)
        }
        return
      }
      let state = await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
      }
      guard id == token else { return }
      guard state == .authorized else {
        finished("请允许语音识别。")
        return
      }
      guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
        recognizer.isAvailable,
        recognizer.supportsOnDeviceRecognition
      else {
        finished("此设备暂不支持本地中文听写。可继续键入。")
        return
      }
      let request = nextRequest()
      do {
        let (node, format) = try microphone()
        let audio = systemAudio
        try install(node, format) { [weak self] buffer, _ in
          audio.append(buffer)
          if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            let n = Int(buffer.frameLength)
            var power: Float = 0
            for i in 0..<n { power += samples[i] * samples[i] }
            let rms = min(1, CGFloat(sqrt(power / Float(n))) * 10)
            DispatchQueue.main.async { if self?.token == id { self?.level(rms) } }
          }
        }
      } catch {
        stop()
        finished(error.localizedDescription)
        return
      }
      recognize(recognizer, request)
      do {
        engine.prepare()
        try engine.start()
      } catch {
        stop()
        finished("无法启动麦克风。")
        return
      }
    }
  }

  func stop() {
    token = UUID()
    systemTurn = UUID()
    silence?.cancel()
    timeout?.cancel()
    closeMic()
    local.stop()
    systemAudio.replace(with: nil)
    input = nil
    recognition?.cancel()
    recognition = nil
  }
}

// The child receives 1-channel PCM on a private pipe, never a model credential or desktop image.
@MainActor final class LocalSpeech {
  static var available: Bool {
    let fm = FileManager.default
    return fm.isExecutableFile(atPath: Engine.voiceExecutable.path)
      && fm.fileExists(atPath: Engine.voiceScript.path)
      && fm.fileExists(
        atPath: Journal.file.deletingLastPathComponent().appendingPathComponent(
          "models/qwen3-asr-1.7b-4bit/verified"
        ).path)
  }

  private var worker: Engine?
  private var release: Task<Void, Never>?
  private var timer: Task<Void, Never>?
  private var generation = UUID()
  private(set) var active = false
  private(set) var ready = false
  private var ending = false
  func begin(
    rate: Double, streaming: Bool = false, speech: @escaping () -> Void,
    decoding: @escaping () -> Void,
    result: @escaping (String?, String?) -> Void
  ) throws {
    stop()
    release?.cancel()
    let token = generation
    let engine = worker ?? Engine()
    let launch = worker == nil
    worker = engine
    active = true
    ready = false
    ending = false
    func fail() {
      guard generation == token, active else { return }
      stop()
      result(nil, "本地语音识别中断，请检查语音模型或切换到系统听写。")
    }
    engine.error = { [weak self] _ in
      guard let self, self.generation == token else { return }
      if self.active { fail() } else { self.unload() }
    }
    var pending = 0
    func watchdog() {
      timer?.cancel()
      timer = Task {
        do { try await Task.sleep(for: .seconds(30)) } catch { return }
        fail()
      }
    }
    engine.receive = { [weak self] packet in
      guard let self, self.generation == token, self.active else { return }
      switch packet["kind"] as? String {
      case "ready":
        self.ready = true
        if streaming { self.timer?.cancel() }
      case "speech": speech()
      case "decoding":
        if streaming {
          pending += 1
          if pending == 1 { watchdog() }
        } else {
          self.ending = true
        }
        decoding()
      case "transcript":
        let text = packet["text"] as? String ?? ""
        if streaming {
          pending -= 1
          self.timer?.cancel()
          if pending > 0 { watchdog() }
          result(text, nil)
          return
        }
        self.active = false
        self.ready = false
        self.timer?.cancel()
        self.timer = nil
        engine.receive = { _ in }
        engine.error = { [weak self] _ in self?.unload() }
        self.release = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(90)) } catch { return }
          self?.unload()
        }
        result(text, nil)
      default: fail()
      }
    }
    if launch {
      do { try engine.start(voice: true) } catch {
        stop()
        throw error
      }
    }
    engine.write(["rate": rate, "stream": streaming])
    if streaming {
      watchdog()
      return
    }
    timer = Task {
      do { try await Task.sleep(for: .seconds(45)) } catch { return }
      guard generation == token else { return }
      end()
      do { try await Task.sleep(for: .seconds(20)) } catch { return }
      fail()
    }
  }
  func submit(_ data: Data) {
    if active && !ending { worker?.write(["pcm": data.base64EncodedString()]) }
  }
  func end() {
    guard active, !ending else { return }
    ending = true
    worker?.write(["end": true])
  }
  func stop() {
    generation = UUID()
    timer?.cancel()
    timer = nil
    if active { unload() }
  }
  func unload() {
    worker?.receive = { _ in }
    worker?.error = { _ in }
    worker?.close()
    worker = nil
    active = false
    ready = false
  }
}
