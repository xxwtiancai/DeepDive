import AVFoundation
import AppKit
import Speech

@MainActor final class Dictation {
  private let engine = AVAudioEngine()
  let local = LocalSpeech()
  var speechBegan: () -> Void = {}
  var useLocal: Bool {
    LocalSpeech.available && !UserDefaults.standard.bool(forKey: "systemDictation")
  }
  var ready: Bool { local.ready || (input != nil && engine.isRunning) }
  private var tapped = false
  func endLocal() {
    closeMic()
    local.end()
  }
  private func closeMic() {
    if tapped {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
      tapped = false
    }
  }
  private func beginLocal(_ id: UUID) throws {
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    guard format.sampleRate > 0 && format.channelCount > 0,
      format.commonFormat == .pcmFormatFloat32, !format.isInterleaved
    else { throw Issue("没有可用的麦克风。") }
    try local.begin(
      rate: format.sampleRate,
      speech: { [weak self] in
        if self?.token == id { self?.speechBegan() }
      },
      decoding: { [weak self] in
        if self?.token == id {
          self?.closeMic()
          self?.level(0)
        }
      },
      result: { [weak self] text, error in
        guard let self, self.token == id else { return }
        self.closeMic()
        if let text, !text.isEmpty { self.changed(text) }
        if self.token == id {
          self.stop()
          self.finished(error)
        }
      })
    node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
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
    tapped = true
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

  func begin() {
    stop()
    let id = token
    Task { @MainActor [self] in
      let mic = await AVCaptureDevice.requestAccess(for: .audio)
      guard id == token else { return }
      guard mic else {
        finished("请在系统设置中允许麦克风访问。")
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
      let request = SFSpeechAudioBufferRecognitionRequest()
      request.requiresOnDeviceRecognition = true
      request.shouldReportPartialResults = true
      let node = engine.inputNode
      let format = node.outputFormat(forBus: 0)
      guard format.sampleRate > 0 && format.channelCount > 0 else {
        finished("没有可用麦克风。")
        return
      }
      input = request
      node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
        request.append(buffer)
        if let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 {
          let n = Int(buffer.frameLength)
          var power: Float = 0
          for i in 0..<n { power += samples[i] * samples[i] }
          let rms = min(1, CGFloat(sqrt(power / Float(n))) * 10)
          DispatchQueue.main.async { if self?.token == id { self?.level(rms) } }
        }
      }
      tapped = true
      recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
        DispatchQueue.main.async {
          guard let self, self.token == id else { return }
          if let result { self.changed(result.bestTranscription.formattedString) }
          if error != nil || result?.isFinal == true {
            self.stop()
            self.finished(error == nil ? nil : "听写已结束，可编辑文字。")
          }
        }
      }
      do {
        engine.prepare()
        try engine.start()
      } catch {
        stop()
        finished("无法启动麦克风。")
        return
      }
      timeout = Task { @MainActor [self] in
        try? await Task.sleep(for: .seconds(45))
        guard token == id else { return }
        stop()
        finished(nil)
      }
    }
  }

  func stop() {
    token = UUID()
    timeout?.cancel()
    closeMic()
    local.stop()
    if input != nil {
      input?.endAudio()
      input = nil
    }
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
    rate: Double, speech: @escaping () -> Void, decoding: @escaping () -> Void,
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
    engine.receive = { [weak self] packet in
      guard let self, self.generation == token, self.active else { return }
      switch packet["kind"] as? String {
      case "ready": self.ready = true
      case "speech": speech()
      case "decoding":
        self.ending = true
        decoding()
      case "transcript":
        let text = packet["text"] as? String ?? ""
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
    engine.write(["rate": rate])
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
