import AVFoundation
import AppKit
import Speech

@MainActor final class Dictation {
  private let engine = AVAudioEngine()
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
    if input != nil {
      engine.stop()
      engine.inputNode.removeTap(onBus: 0)
      input?.endAudio()
      input = nil
    }
    recognition?.cancel()
    recognition = nil
  }
}
