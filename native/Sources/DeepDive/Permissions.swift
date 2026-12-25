import AVFoundation
import AppKit
import Speech

enum AppPermission: String, CaseIterable {
  case screen = "ScreenCapture"
  case accessibility = "Accessibility"
  case microphone = "Microphone"
  case speech = "SpeechRecognition"

  enum Action { case granted, request, settings }
  static let screenMessage = "这份 DeepDive 目前无法读取屏幕。请在「系统权限」核对屏幕录制。"
  static let accessibilityMessage = "这份 DeepDive 目前无法使用辅助功能。仍可使用指引。"
  static let microphoneMessage = "系统未允许 DeepDive 使用麦克风。"
  static let speechMessage = "系统未允许 DeepDive 使用语音识别。"

  static func isPermissionError(_ message: String) -> Bool {
    [screenMessage, accessibilityMessage, microphoneMessage, speechMessage].contains(message)
  }

  static func desktopAction(granted: Bool, requested: Bool) -> Action {
    if granted { return .granted }
    return requested ? .settings : .request
  }

  static func audioAction(_ status: AVAuthorizationStatus) -> Action {
    switch status {
    case .authorized: return .granted
    case .notDetermined: return .request
    default: return .settings
    }
  }
  static func speechAction(_ status: SFSpeechRecognizerAuthorizationStatus) -> Action {
    switch status {
    case .authorized: return .granted
    case .notDetermined: return .request
    default: return .settings
    }
  }

  @MainActor func action(requested: Bool = false) -> Action {
    switch self {
    case .screen:
      return Self.desktopAction(granted: CGPreflightScreenCaptureAccess(), requested: requested)
    case .accessibility:
      return Self.desktopAction(granted: AXIsProcessTrusted(), requested: requested)
    case .microphone:
      return Self.audioAction(AVCaptureDevice.authorizationStatus(for: .audio))
    case .speech:
      return Self.speechAction(SFSpeechRecognizer.authorizationStatus())
    }
  }

  @MainActor func authorizeAudio() async -> Bool {
    switch action() {
    case .granted: return true
    case .settings: return false
    case .request:
      switch self {
      case .microphone: return await AVCaptureDevice.requestAccess(for: .audio)
      case .speech:
        return await withCheckedContinuation { c in
          SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
      default: return false
      }
    }
  }
}
