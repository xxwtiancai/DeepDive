import AVFoundation
import Combine
import Speech
import SwiftUI

@MainActor final class LibraryState: ObservableObject {
  @Published var section = 0
}

struct Library: View {
  @ObservedObject var s: Session
  @ObservedObject var state: LibraryState
  @AppStorage("pointerTolerance") private var pointerTolerance = "standard"
  @AppStorage("systemDictation") private var systemDictation = false
  @ViewState private var query = ""
  @ViewState private var selected: UUID?
  @ViewState private var address = ""
  @ViewState private var provider = ""
  @ViewState private var secret = ""
  @ViewState private var note = ""
  @ViewState private var access: [AppPermission: AppPermission.Action] = [:]
  @ViewState private var requested = Set<AppPermission>()
  @ViewState private var requesting = false
  @ViewState private var clear = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          DiveMark().frame(width: 30, height: 30).background(
            RoundedRectangle(cornerRadius: 8).fill(.indigo.opacity(0.2)))
          Text("DeepDive").font(.system(size: 17, weight: .bold, design: .rounded))
        }.padding(.bottom, 22).padding(.leading, 8)
        side(0, "clock.arrow.circlepath", "任务历史")
        side(1, "slider.horizontal.3", "通用")
        side(2, "sparkles", "视觉模型")
        side(3, "lock.shield", "系统权限")
        Spacer()
        Text("DeepDive  0.3").foregroundStyle(.tertiary).font(.system(size: 11)).padding(10)
      }.padding(.horizontal, 12).padding(.vertical, 24).frame(width: 171).background(
        .ultraThinMaterial)
      Divider()
      VStack(alignment: .leading, spacing: 20) {
        Text(["任务历史", "通用", "视觉模型", "系统权限"][state.section]).font(.system(size: 23, weight: .bold))
        if !s.warning.isEmpty { Text(s.warning).foregroundStyle(.orange) }
        switch state.section {
        case 0: history
        case 1: general
        case 2: connection
        default: permissions
        }
        Spacer(minLength: 0)
      }.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .frame(width: 748, height: 562)
    .background(Color(nsColor: .windowBackgroundColor))
    .onAppear {
      address = s.endpoint
      provider = s.model
    }
    .onChange(of: state.section) { _, _ in
      secret = ""
      note = ""
    }
  }
  func side(_ i: Int, _ icon: String, _ title: String) -> some View {
    Button {
      state.section = i
    } label: {
      HStack(spacing: 10) {
        Image(systemName: icon).frame(width: 17).foregroundStyle(
          state.section == i ? Color.accentColor : Color.secondary)
        Text(title).font(.system(size: 13, weight: .medium))
        Spacer()
      }.padding(.horizontal, 10).frame(height: 34).background(
        RoundedRectangle(cornerRadius: 9)
          .fill(.primary.opacity(state.section == i ? 0.09 : 0))
      ).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  var history: some View {
    VStack(spacing: 12) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("搜索任务、应用或操作", text: $query).textFieldStyle(.plain)
      }.padding(10).background(RoundedRectangle(cornerRadius: 10).fill(.primary.opacity(0.05)))
      let rows = s.records.filter {
        query.isEmpty
          || ([$0.goal, $0.app] + $0.trail).joined().localizedCaseInsensitiveContains(query)
      }
      if rows.isEmpty {
        ContentUnavailableView(
          query.isEmpty ? "还没有任务" : "没有匹配结果", systemImage: "clock.arrow.circlepath",
          description: Text(query.isEmpty ? "开启本机历史后，可以从这里重新发起任务。" : "试试另一个关键词。"))
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(rows) { record in
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  Button {
                    selected = selected == record.id ? nil : record.id
                  } label: {
                    HStack {
                      Image(systemName: selected == record.id ? "chevron.down" : "chevron.right")
                        .font(.caption).frame(width: 13)
                      Text(record.goal).lineLimit(1).fontWeight(.medium)
                      Spacer()
                    }.contentShape(Rectangle())
                  }.buttonStyle(.plain)
                  if record.canResume {
                    Button("从检查点继续") {
                      s.restore(record)
                      NSApp.keyWindow?.orderOut(nil)
                      s.reveal()
                    }.disabled(s.live)
                  }
                  Button("重新发起") {
                    s.stop()
                    s.target = s.candidates.first(where: { $0.name == record.app }) ?? s.target
                    s.draft = record.goal
                    s.phase = .home
                    NSApp.keyWindow?.orderOut(nil)
                    s.reveal()
                  }.disabled(s.live)
                  Button {
                    s.remove(record.id)
                  } label: {
                    Image(systemName: "trash")
                  }.buttonStyle(.borderless)
                }
                HStack {
                  Text(record.app)
                  Text(record.date, format: .dateTime.month().day().hour().minute())
                  Spacer()
                  Text(record.status == "进行中" && !s.live ? "已中断" : record.status)
                  Text("\(record.trail.count) 步")
                }.font(.caption).foregroundStyle(.secondary).padding(.leading, 21)
                if selected == record.id {
                  Text(
                    ([record.goal, record.summary].filter { !$0.isEmpty } + record.trail).joined(
                      separator: "\n")
                  ).textSelection(
                    .enabled
                  ).padding(10)
                }
              }.padding(.vertical, 11)
              Divider()
            }
          }
        }
      }
    }
  }
  var general: some View {
    Form {
      Section("快捷键") {
        LabeledContent("显示或隐藏悬浮栏", value: "⌥ Space")
        LabeledContent("开始或结束听写", value: "⌥ ⇧ Space")
        LabeledContent("立即停止", value: "⌃ ⌥ .")
      }
      if LocalSpeech.available {
        Section("本地语音") {
          Picker("听写与语音打断", selection: $systemDictation) {
            Text("Qwen3-ASR 1.7B · Silero VAD").tag(false)
            Text("macOS 设备端听写").tag(true)
          }.disabled(s.listening || s.live)
        }
      }
      Section("连续执行") {
        Picker("移动指针时暂停", selection: $pointerTolerance) {
          Text("轻微移动").tag("sensitive")
          Text("标准").tag("standard")
          Text("忽略轻微抖动").tag("assistive")
        }
      }
      Section("本机数据") {
        Toggle("保存最近 100 条任务", isOn: $s.remember).onChange(of: s.remember) { _, flag in
          UserDefaults.standard.set(flag, forKey: "remember")
        }
        .disabled(s.live)
        Toggle("连续模式 · 保存任务画面供恢复", isOn: $s.archiveFrames)
          .disabled(!s.remember || s.live)
          .onChange(of: s.archiveFrames) { _, flag in
            UserDefaults.standard.set(flag, forKey: "archiveFrames")
          }
        Text("默认仅存任务原文、步骤和复核摘要。开启后，本机将额外保存已授权窗口截图。继续同一任务时，模型可回查旧画面。关闭不会删除已有记录。请勿用于敏感窗口。")
          .font(.caption).foregroundStyle(.secondary)
        Button("清除任务历史", role: .destructive) { clear = true }.disabled(s.live)
          .alert("清除全部本机任务历史？", isPresented: $clear) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
              s.clearHistory()
            }
          }
      }
      Section("本机指令") {
        Text("打开 计算器  ·  提取文字  ·  定位 标题  ·  点击 确定\n输入 你好  ·  向下滚动  ·  等待 已完成").lineSpacing(5)
      }
    }.formStyle(.grouped).scrollContentBackground(.hidden)
  }
  var connection: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("兼容 Chat Completions 的视觉模型").fontWeight(.semibold)
      Text("连续模式需支持流式视觉对话。仅在授权后共享所选窗口。").foregroundStyle(.secondary).fixedSize(
        horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 8) {
        Text("接口完整地址").font(.caption).foregroundStyle(.secondary)
        TextField("https://example.com/v1/chat/completions", text: $address)
        Text("模型名称").font(.caption).foregroundStyle(.secondary)
        TextField("填写服务商提供的模型 ID", text: $provider)
        TextField("复核模型 ID · 留空沿用主模型", text: $s.reviewModel).disabled(s.live)
        Stepper("连续任务上限  \(s.stepLimit) 步", value: $s.stepLimit, in: 10...150, step: 10).disabled(
          s.live)
        Text("API 密钥 · 保存到本机钥匙串").font(.caption).foregroundStyle(.secondary)
        SecureField("留空保留当前地址的密钥", text: $secret)
      }.textFieldStyle(.roundedBorder).controlSize(.large)
      HStack {
        Button("授权读取密钥") {
          do {
            let found = try Service(address, provider).key(interactive: true) != nil
            note = found ? "钥匙串已允许本次读取。未连接模型。" : "此地址还没有保存密钥。"
          } catch { note = error.localizedDescription }
        }.help("仅检查本机钥匙串，macOS 可能要求登录密码。")
        Button("移除密钥") {
          do {
            try Service(address, provider).clearKey()
            secret = ""
            note = "已移除该地址的密钥。"
          } catch { note = error.localizedDescription }
        }
        Spacer()
        Button("保存连接") {
          do {
            let svc = try Service(address, provider)
            if !secret.isEmpty { try svc.saveKey(secret) }
            secret = ""
            s.endpoint = svc.origin
            s.model = svc.model
            UserDefaults.standard.set(s.reviewModel, forKey: "reviewModel")
            UserDefaults.standard.set(s.stepLimit, forKey: "stepLimit")
            UserDefaults.standard.set(s.endpoint, forKey: "endpoint")
            UserDefaults.standard.set(s.model, forKey: "model")
            note = "已保存。下次模型任务将使用此连接。"
          } catch { note = error.localizedDescription }
        }.buttonStyle(.borderedProminent)
      }.disabled(s.live)
      Text(note).foregroundStyle(.secondary)
    }
  }
  private func refreshPermissions() {
    for item in AppPermission.allCases where item != .speech || !s.dictation.useLocal {
      access[item] = item.action(requested: requested.contains(item))
    }
  }

  private func handlePermission(_ item: AppPermission) {
    guard !requesting else { return }
    // Recheck on click. Never open System Settings alongside a system prompt.
    switch item.action(requested: requested.contains(item)) {
    case .granted: refreshPermissions()
    case .settings:
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(item.rawValue)") {
        NSWorkspace.shared.open(url)
      }
    case .request:
      requesting = true
      requested.insert(item)
      Task { @MainActor in
        defer { requesting = false; refreshPermissions() }
        switch item {
        case .screen: _ = CGRequestScreenCaptureAccess()
        case .accessibility:
          _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .microphone, .speech: _ = await item.authorizeAudio()
        }
      }
    }
  }

  var permissions: some View {
    VStack(alignment: .leading, spacing: 0) {
      permission("屏幕与系统音频录制", "读取目标窗口，不录制系统声音", .screen)
      permission("辅助功能", "点击、滚动和填入文字", .accessibility)
      permission("麦克风", "使用听写或语音打断时开启", .microphone)
      if !LocalSpeech.available || systemDictation {
        permission("语音识别", "使用设备上的中文听写", .speech)
      } else {
        Label("Qwen3-ASR 本地识别无需系统听写权限", systemImage: "checkmark.circle.fill")
          .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
      }
      HStack {
        Text(Bundle.main.bundleURL.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        Spacer()
        Button("重新检测") { refreshPermissions() }.disabled(requesting)
      }.font(.caption).foregroundStyle(.secondary).padding(.top, 15)
      if access.values.contains(where: { $0 != .granted }) {
        Text("若系统已打开开关，请先完全退出再打开上面这份应用。旧签名的同名条目可能仍留在系统设置中。")
          .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          .padding(.top, 8)
      }
    }.onAppear { refreshPermissions() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        refreshPermissions()
      }
  }

  func permission(_ name: String, _ detail: String, _ item: AppPermission) -> some View {
    let granted = access[item] == .granted
    return VStack {
      HStack(spacing: 14) {
        Image(systemName: granted ? "checkmark.circle.fill" : "circle").foregroundStyle(
          granted ? Color.green : Color.secondary)
        VStack(alignment: .leading, spacing: 5) {
          Text(name).fontWeight(.medium)
          Text(detail).foregroundStyle(.secondary).font(.caption)
        }
        Spacer()
        if granted {
          Text("已允许").foregroundStyle(.secondary)
        } else {
          Button(access[item] == .settings ? "系统设置" : "请求授权") {
            handlePermission(item)
          }.disabled(requesting || access[item] == nil)
        }
      }.padding(.vertical, 12)
      Divider()
    }
  }
}
