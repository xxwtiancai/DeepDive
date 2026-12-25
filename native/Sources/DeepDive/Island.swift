import SwiftUI

typealias ViewState<Value> = SwiftUI.State<Value>

private let ice = Color(red: 0.54, green: 0.87, blue: 1)
private let lilac = Color(red: 0.74, green: 0.69, blue: 1)

/// Two light paths folding through the same point. Coordinates are shared with the app icon.
struct DiveMark: View {
  var body: some View {
    Canvas { ctx, size in
      ctx.scaleBy(x: size.width / 40, y: size.height / 40)
      var upper = Path()
      upper.move(to: CGPoint(x: 2, y: 16))
      upper.addCurve(
        to: CGPoint(x: 29, y: 17), control1: CGPoint(x: 10, y: -7), control2: CGPoint(x: 12, y: 31))
      upper.addCurve(
        to: CGPoint(x: 2, y: 16), control1: CGPoint(x: 14, y: 38), control2: CGPoint(x: 11, y: 5))
      ctx.fill(
        upper,
        with: .linearGradient(
          Gradient(colors: [.white, ice, Color(red: 0.32, green: 0.43, blue: 1)]),
          startPoint: CGPoint(x: 5, y: 8), endPoint: CGPoint(x: 24, y: 25)))
      var lower = Path()
      lower.move(to: CGPoint(x: 8, y: 25))
      lower.addCurve(
        to: CGPoint(x: 38, y: 10), control1: CGPoint(x: 25, y: 38), control2: CGPoint(x: 25, y: 4))
      lower.addCurve(
        to: CGPoint(x: 8, y: 25), control1: CGPoint(x: 29, y: 14), control2: CGPoint(x: 26, y: 50))
      ctx.fill(
        lower,
        with: .linearGradient(
          Gradient(colors: [Color(red: 0.39, green: 0.35, blue: 1), lilac, .white]),
          startPoint: CGPoint(x: 9, y: 34), endPoint: CGPoint(x: 33, y: 10)))
    }
  }
}

struct AppSymbol: View {
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 224, style: .continuous)
        .fill(
          LinearGradient(
            colors: [
              Color(red: 0.15, green: 0.19, blue: 0.32), Color(red: 0.03, green: 0.04, blue: 0.1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 224, style: .continuous).stroke(
            .white.opacity(0.28), lineWidth: 6)
        )
        .shadow(color: .black.opacity(0.3), radius: 19, y: 22).frame(width: 844, height: 844)
      DiveMark().frame(width: 628, height: 628).shadow(color: ice.opacity(0.23), radius: 50)
    }.frame(width: 1024, height: 1024)
  }
}

struct ToolButton: View {
  var symbol: String
  var help: String
  var bright = false
  var destructive = false
  var size: CGFloat = 30
  var action: () -> Void
  @ViewState private var over = false
  var body: some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: size * 0.47, weight: bright ? .bold : .medium))
        .frame(width: size, height: size).contentShape(Circle())
        .foregroundStyle(
          bright ? Color.black : destructive ? Color.pink : .white.opacity(over ? 1 : 0.82)
        )
        .background(
          Circle().fill(bright ? .white.opacity(over ? 0.83 : 1) : .white.opacity(over ? 0.12 : 0)))
    }
    .buttonStyle(.plain).focusable(false).help(help).accessibilityLabel(help)
    .onHover { over = $0 }.animation(.easeOut(duration: 0.13), value: over)
  }
}

private struct Frost: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.blendingMode = .behindWindow
    v.material = .hudWindow
    v.state = .active
    v.appearance = NSAppearance(named: .darkAqua)
    return v
  }
  func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct Island: View {
  @ObservedObject var s: Session
  @FocusState private var typing: Bool
  @ViewState private var logoHover = false
  @ViewState private var copied = false
  @ViewState private var showPlan = false
  private enum PickerMode { case target, extra }
  @ViewState private var picker: PickerMode?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var selector
  let width: CGFloat = 468
  private let viewportHeight: CGFloat = 138
  var open: Bool { s.phase != .idle }
  var hasInput: Bool { !s.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  var shape: RoundedRectangle { RoundedRectangle(cornerRadius: open ? 26 : 31, style: .continuous) }
  var body: some View {
    VStack(spacing: 0) {
      if open {
        VStack(spacing: 14) {
          header.frame(height: 26)
          if s.phase == .home {
            tools.frame(height: viewportHeight)
          } else if s.isLong {
            pilotTask.frame(height: viewportHeight)
          } else {
            task
          }
        }.padding(.horizontal, 19).padding(.top, 16).padding(.bottom, 15)
        Rectangle().fill(.white.opacity(0.11)).frame(height: 1).padding(.horizontal, 17)
      }
      composer
    }
    .frame(width: width)
    .fixedSize(horizontal: true, vertical: true)
    .background {
      ZStack {
        Frost()
        Color(red: 0.06, green: 0.064, blue: 0.095).opacity(0.82)
        RadialGradient(
          colors: [Color.indigo.opacity(0.30), .clear], center: .bottomLeading, startRadius: 2,
          endRadius: 165)
      }
    }
    .clipShape(shape)
    .overlay(
      shape.strokeBorder(
        LinearGradient(
          colors: [ice.opacity(0.58), .white.opacity(0.17), lilac.opacity(0.38)],
          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
    )
    .overlay {
      if s.phase == .busy && !reduceMotion {
        ActivityBorder().allowsHitTesting(false).accessibilityHidden(true)
      }
    }
    .environment(\.colorScheme, .dark)
    .foregroundStyle(.white)
    .onChange(of: s.focusID) { _, _ in typing = true }
    .onChange(of: s.phase) { _, state in
      if state != .home { picker = nil }
      showPlan = false
    }
    .onExitCommand { if picker != nil { picker = nil } else { s.back() } }
  }

  // The task owns one fixed viewport. Only its contents scroll, so a new
  // screenshot or a long model response cannot displace the approval controls.
  private var pilotTask: some View {
    VStack(alignment: .leading, spacing: 10) {
      if s.phase == .busy {
        Text(s.goal.components(separatedBy: "\n更新：").last ?? s.goal)
          .font(.system(size: 16, weight: .medium)).lineSpacing(3).lineLimit(3)
          .frame(maxWidth: .infinity, alignment: .leading)
        Spacer(minLength: 0)
        if s.mode == .festival && !s.researchProgress.isEmpty {
          Text(s.researchProgress).font(.system(size: 13, weight: .medium)).foregroundStyle(ice)
            .lineLimit(1).monospacedDigit()
        } else if !s.lastPage.isEmpty && s.target?.bundle != "com.apple.TextEdit" {
          Label(s.lastPage, systemImage: "globe").lineLimit(1)
            .font(.system(size: 14, weight: .medium)).foregroundStyle(ice)
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: s.lastPage)
        }
        HStack(spacing: 8) {
          if s.mode == .festival {
            Image(systemName: "globe").foregroundStyle(ice)
          } else if let image = s.target?.app?.icon {
            Image(nsImage: image).resizable().frame(width: 20, height: 20)
          }
          Text(s.status).font(.system(size: 14)).lineLimit(1)
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: s.status)
          Spacer(minLength: 2)
          if s.reviews > 0 {
            Text("已复核 \(s.reviews) 次").font(.caption).monospacedDigit()
          }
        }.foregroundStyle(.secondary)
      } else {
        HStack(spacing: 12) {
          if let shot = s.shot, s.phase == .consent || s.phase == .review,
            s.decision?.action != "fill", s.decision?.action != "calculate"
          {
            preview(shot, maxWidth: 142, maxHeight: 93)
          }
          ScrollView {
            VStack(alignment: .leading, spacing: 6) {
              if s.phase == .review, s.decision?.action == "fill", let text = s.decision?.text {
                Text(s.status).font(.caption).foregroundStyle(.secondary)
                Text(text).font(.system(size: 14)).lineSpacing(3)
              } else {
                if s.phase == .review || s.phase == .result {
                  Text(s.goal.components(separatedBy: "\n更新：").last ?? s.goal).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(s.status).font(.system(size: s.phase == .consent ? 12 : 14))
                  .lineSpacing(3)
              }
              if s.phase == .consent && s.canOfferSearch {
                Toggle("允许自主搜索并打开公开链接，向模型共享链接标题、域名与页面地址", isOn: $s.publicSearch)
                  .toggleStyle(.checkbox).font(.caption)
                Text("搜索词会发送到 Google、Bing 或 DuckDuckGo。").font(.caption2).foregroundStyle(.secondary)
              }
              if s.phase == .verify && !s.milestones.isEmpty {
                Text(s.milestones).font(.caption).foregroundStyle(.secondary)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
          }.id(s.phase)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        taskControls
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: s.phase)
  }

  private func toggleTools() {
    if !s.live { s.phase = open ? .idle : .home }
  }

  private var hideButton: some View {
    ToolButton(symbol: "minus", help: s.live ? "暂停并隐藏  ⌥空格" : "隐藏悬浮栏  ⌥空格", size: 26) {
      s.hideBar()
    }
  }

  private var composer: some View {
    HStack(spacing: 7) {
      HStack(spacing: 5) {
        VStack(spacing: 3) {
          ForEach(0..<3) { _ in
            HStack(spacing: 3) {
              Circle().frame(width: 2.5, height: 2.5)
              Circle().frame(width: 2.5, height: 2.5)
            }
          }
        }.foregroundStyle(.white.opacity(logoHover ? 0.86 : 0.42))
        DiveMark().frame(width: 34, height: 34).shadow(
          color: ice.opacity(logoHover ? 0.55 : 0.24), radius: 6
        ).scaleEffect(logoHover && !reduceMotion ? 1.06 : 1)
      }
      .frame(height: 44)
      .overlay { BarHandle(click: toggleTools) }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("DeepDive 快捷操作")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { toggleTools() }
      .help("拖动悬浮栏 · 点按展开或收起")
      .onHover { logoHover = $0 }.animation(.easeOut(duration: 0.14), value: logoHover)
      if s.listening {
        HStack(spacing: 2) {
          ForEach(0..<7) { i in
            Capsule().fill(ice).frame(
              width: 2, height: 4 + s.volume * [8.0, 16, 24, 11, 21, 12, 8][i])
          }
        }.animation(.easeOut(duration: 0.1), value: s.volume)
      }
      TextField(
        "", text: $s.draft,
        prompt: Text(
          s.listening
            ? (s.decoding ? "正在识别…" : s.live ? "持续聆听中，可随时插话…" : "持续聆听中，说完自动运行…")
            : s.live
              ? "补充或修改任务…"
              : s.isLong
                ? "描述任务和完成条件…"
                : s.mode == .local ? "告诉我你想做什么…" : "向 \(s.target?.name ?? "当前窗口") 提问…"
        ).foregroundColor(.white)
      )
      .textFieldStyle(.plain).focused($typing).font(.system(size: 15, weight: .regular))
      .padding(.leading, 5).onSubmit {
        if hasInput { s.start() } else if !s.live && !s.listening { s.phase = .home }
      }
      .accessibilityLabel("任务指令")
      if !open { hideButton }
      if s.live {
        if s.phase != .paused { ToolButton(symbol: "pause.fill", help: "暂停") { s.pause() } }
        ToolButton(symbol: "stop.fill", help: "停止  ⌃⌥.", destructive: true) { s.stop() }
      } else if !hasInput && !open && !s.listening {
        ToolButton(symbol: "clock.arrow.circlepath", help: "任务历史") { s.showLibrary(false) }
        ToolButton(symbol: "slider.horizontal.3", help: "模式与工具") { s.phase = .home }
        Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 18).padding(.horizontal, 3)
      }
      if hasInput {
        if !s.live && !s.listening { ToolButton(symbol: s.microphoneAvailable ? "mic" : "mic.slash", help: s.microphoneAvailable ? "听写并追加到草稿" : "未连接麦克风") { s.voice() } }
        ToolButton(symbol: "arrow.up", help: "运行  ↩", bright: true, size: 36) { s.start() }
      }
      if s.listening || (!s.live && !hasInput) {
        ToolButton(
          symbol: s.listening ? "mic.slash.fill" : (s.microphoneAvailable ? "waveform" : "mic.slash"),
          help: s.listening ? "停止持续聆听  ⌥⇧Space" : (s.microphoneAvailable ? "开启持续聆听，说完自动运行  ⌥⇧Space" : "未连接麦克风，点按查看说明"), bright: true, size: 36
        ) { s.voice() }
      } else if !hasInput {
        ToolButton(symbol: "mic", help: "听写补充说明") { s.voice() }
      }
    }.frame(height: 58).padding(.leading, 15).padding(.trailing, 11)
  }

  private var header: some View {
    HStack(spacing: 7) {
      if s.phase == .busy {
        Image(systemName: "waveform").font(.system(size: 15, weight: .medium))
          .foregroundStyle(ice).symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
      } else if s.phase == .verify || s.phase == .result {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint)
          .symbolEffect(.bounce, value: s.phase)
      } else if s.phase != .home {
        Circle().fill(s.phase == .problem ? .orange : ice).frame(width: 6, height: 6)
      }
      Text(s.heading).contentTransition(.opacity).animation(
        reduceMotion ? nil : .easeOut(duration: 0.15), value: s.heading
      ).font(.system(size: 14, weight: .semibold, design: .rounded))
      if s.mode == .festival && s.phase != .home {
        Text("·  影展排片").foregroundStyle(.secondary).font(.system(size: 12))
      } else if s.phase == .paused && !s.uncertain {
        Menu(s.target?.name ?? "切换应用") {
          ForEach(s.candidates, id: \.pid) { app in
            Button(app.name) { s.switchTarget(app) }
          }
        }.menuStyle(.borderlessButton).fixedSize().frame(maxWidth: 155)
      } else if s.phase != .home, let app = s.target {
        Text("·  \(app.name)").foregroundStyle(.white.opacity(0.65)).font(.system(size: 12))
          .lineLimit(1)
      }
      Spacer()
      if s.phase == .consent && s.selection != nil {
        Button("清除框选") { s.selection = nil }.buttonStyle(.plain).foregroundStyle(ice)
      }
      if s.isLong && (s.live || s.phase == .result) && !s.milestones.isEmpty {
        Button {
          showPlan.toggle()
        } label: {
          Image(systemName: "checklist").foregroundStyle(ice)
        }.buttonStyle(.plain).accessibilityLabel("查看计划与进度")
          .popover(isPresented: $showPlan) {
            ScrollView {
              Text(s.milestones).textSelection(.enabled).frame(
                maxWidth: .infinity, alignment: .leading)
            }.frame(width: 320, height: 180).padding()
          }
      }
      if s.actions > 0 && s.live {
        Text("\(s.actions) 步").monospacedDigit().font(.system(size: 12)).foregroundStyle(ice)
      }
      if !s.live {
        ToolButton(symbol: "clock.arrow.circlepath", help: "任务历史", size: 26) {
          s.showLibrary(false)
        }
        ToolButton(symbol: "gearshape", help: "设置", size: 26) { s.showLibrary(true) }
      }
      hideButton
      ToolButton(symbol: "xmark", help: s.live ? "结束任务" : "收起", size: 26) { s.back() }
    }
  }

  private var tools: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        if s.mode == .festival {
          Label("Chrome", systemImage: "globe").font(.system(size: 13, weight: .medium))
        } else {
          Button {
            picker = picker == .target ? nil : .target
          } label: {
            HStack(spacing: 6) {
              if let icon = s.target?.app?.icon {
                Image(nsImage: icon).resizable().frame(width: 19, height: 19)
              } else {
                Image(systemName: "macwindow")
              }
              Text(s.target?.name ?? "选择目标应用").lineLimit(1)
              Image(systemName: "chevron.down").font(.system(size: 9))
            }.font(.system(size: 13, weight: .medium))
          }.buttonStyle(.plain).focusable(false).fixedSize().frame(
            maxWidth: 184, alignment: .leading
          ).clipped()
        }
        Spacer()
        HStack(spacing: 1) {
          ForEach(Mode.allCases, id: \.self) { m in
            Button {
              picker = nil
              withAnimation(reduceMotion ? nil : .spring(duration: 0.35)) { s.choose(m) }
            } label: {
              Text(m.rawValue).font(.system(size: 12, weight: .medium))
                .foregroundStyle(s.mode == m ? Color.white : Color.white.opacity(0.6))
                .frame(width: 46, height: 26)
                .background {
                  if s.mode == m {
                    Capsule().fill(lilac.opacity(0.24)).matchedGeometryEffect(
                      id: "mode", in: selector)
                  }
                }
                .contentShape(Capsule())
            }.buttonStyle(.plain).focusable(false)
          }
        }.padding(3).background(Capsule().fill(.black.opacity(0.22)))
      }
      if let picker {
        ScrollView {
          LazyVGrid(
            columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
            spacing: 7
          ) {
            ForEach(s.candidates.filter { picker == .target || $0.pid != s.target?.pid }, id: \.pid)
            { app in
              let selected =
                picker == .target
                ? s.target?.pid == app.pid : s.additional.contains { $0.pid == app.pid }
              Button {
                s.additional.removeAll { $0.pid == app.pid }
                if picker == .target {
                  s.switchTarget(app)
                } else if !selected {
                  s.additional.append(app)
                }
                self.picker = nil
              } label: {
                HStack(spacing: 5) {
                  if let icon = app.app?.icon {
                    Image(nsImage: icon).resizable().frame(width: 24, height: 24)
                  }
                  Text(app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                  Spacer(minLength: 0)
                  if selected { Image(systemName: "checkmark").foregroundStyle(ice) }
                }.padding(7).background(
                  .white.opacity(selected ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 10))
              }.buttonStyle(.plain).focusable(false).accessibilityLabel(app.name)
            }
          }
        }.frame(height: 90)
      } else if s.mode == .local {
        HStack(spacing: 8) {
          quick("text.viewfinder", "提取文字") { s.start("提取文字") }
          quick("scope", "定位") {
            s.draft = "定位 "
            s.focusID = UUID()
          }
          quick("cursorarrow.click", "点击") {
            s.draft = "点击 "
            s.focusID = UUID()
          }
          quick("eye", "等待") {
            s.draft = "等待 "
            s.focusID = UUID()
          }
        }
      } else if s.mode == .festival {
        Text("描述影片主题、天数和时段。自动选片、查证片长并生成排片表。")
          .font(.system(size: 13)).foregroundStyle(.secondary)
      } else if s.mode == .pilot {
        HStack(spacing: 15) {
          Button {
            picker = picker == .extra ? nil : .extra
          } label: {
            HStack(spacing: 6) {
              if s.additional.count == 1, let icon = s.additional.first?.app?.icon {
                Image(nsImage: icon).resizable().frame(width: 19, height: 19)
              } else {
                Image(systemName: "macwindow.badge.plus")
              }
              Text(
                s.additional.isEmpty
                  ? "添加应用"
                  : s.additional.count == 1 ? s.additional[0].name : "另含 \(s.additional.count) 个应用"
              ).lineLimit(1)
              Image(systemName: picker == .extra ? "chevron.up" : "chevron.down").font(
                .system(size: 9))
            }
          }.buttonStyle(.plain).focusable(false)
          Spacer()
          Toggle("自动执行", isOn: $s.autoRun)
          Toggle("语音打断", isOn: $s.handsFree)
        }.toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
      } else {
        Text(s.mode == .guide ? "查看窗口并标出下一步，由你执行。" : "逐步预览并确认，随时可暂停或接管。")
          .font(.system(size: 13)).foregroundStyle(.white.opacity(0.72))
      }
    }
  }

  private func quick(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium))
        .frame(maxWidth: .infinity).frame(height: 35)
        .background(RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.075)))
    }.buttonStyle(.plain).focusable(false)
  }

  private func preview(_ shot: Shot, maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
    let w = min(maxWidth, maxHeight * shot.rect.width / shot.rect.height)
    let h = w * shot.rect.height / shot.rect.width
    return ZStack {
      Image(decorative: shot.image, scale: 1).resizable().frame(width: w, height: h)
      if s.phase == .consent && s.mode != .pilot {
        SelectionLayer(area: $s.selection, width: w, height: h)
      }
      if s.phase == .review, let x = s.decision?.x, let y = s.decision?.y {
        Circle().stroke(.white, lineWidth: 2).background(Circle().fill(.indigo.opacity(0.8)))
          .shadow(radius: 2).frame(width: 13, height: 13)
          .position(x: w * CGFloat(x) / 1000, y: h * CGFloat(y) / 1000)
      }
    }.frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 8))
  }

  private var task: some View {
    VStack(alignment: .leading, spacing: 12) {
      if !s.goal.isEmpty {
        Text(s.goal.components(separatedBy: "\n更新：").last ?? s.goal).font(.system(size: 12)).lineLimit(2).foregroundStyle(.white.opacity(0.59))
      }
      if let shot = s.shot, [.consent, .review, .verify].contains(s.phase),
        s.decision?.action != "fill"
      {
        preview(shot, maxWidth: 424, maxHeight: s.phase == .consent ? 200 : 144)
          .frame(maxWidth: .infinity)
      }
      ScrollView(.vertical) {
        Text(s.status).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true).frame(
            maxWidth: .infinity, alignment: .leading)
      }.frame(height: messageHeight)
      if s.phase == .review, s.decision?.action == "fill", let text = s.decision?.text {
        ScrollView {
          Text(text).lineSpacing(4).textSelection(.enabled).font(.body).frame(
            maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 86).padding(12).background(
          .white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
      }
      if s.phase != .busy { taskControls }
    }
  }
  private var taskControls: some View {
    HStack(spacing: 8) {
      if s.phase == .result {
        if let url = s.programme {
          quick("tablecells", "查看排片表") { NSWorkspace.shared.open(url) }
        } else {
          quick(copied ? "checkmark" : "doc.on.doc", copied ? "已复制" : "复制结果") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(s.status, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
          }
        }
      } else if s.phase == .problem {
        if AppPermission.isPermissionError(s.status) {
          quick("lock.shield", "系统权限") { s.showPermissions() }
        } else if s.canOfferPilot && s.draft == s.goal && s.mode == .local {
          quick("arrow.right.circle", "用连续模式") { s.offerPilot() }
        } else if s.mode != .local && s.status != Dictation.noInput {
          quick("gearshape", "打开设置") { s.showLibrary(true) }
        }
      } else if s.live {
        quick("xmark", "停止") { s.stop() }
      }
      Button {
        if s.live {
          s.next()
        } else {
          let resumeTyping = s.phase == .problem && (s.status == Dictation.noInput || !s.draft.isEmpty)
          s.back()
          if resumeTyping { s.focusID = UUID() }
        }
      } label: {
        Text(primary).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
          .frame(maxWidth: .infinity).frame(height: 35).background(
            RoundedRectangle(cornerRadius: 11).fill(.white))
      }.buttonStyle(.plain).focusable(false)
    }
  }
  var messageHeight: CGFloat {
    let measured = (s.status as NSString).boundingRect(
      with: NSSize(width: 420, height: 5000),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: [.font: NSFont.systemFont(ofSize: 14)])
    return min(145, max(23, ceil(measured.height * 1.25) + 4))
  }
  var primary: String {
    switch s.phase {
    case .problem where s.status == Dictation.noInput: return "继续打字"
    case .problem where s.mode == .local && !s.draft.isEmpty: return "修改指令"
    case .guide: return "已操作，继续"
    case .review:
      if s.decision?.action == "calculate" { return "确认计算" }
      if s.decision?.action == "fill" { return "确认填入" }
      if s.isLong { return "确认这一步" }
      switch s.decision?.action {
      case "fill": return "确认填入"
      case "click": return "确认点击"
      case "up": return "确认向上滚动"
      default: return "确认向下滚动"
      }
    case .consent:
      if s.mode == .pilot { return "共享并开始" }
      if s.isLong { return "授权并开始" }
      return s.selection == nil ? "共享此窗口" : "只共享框选区"
    case .verify: return "确认完成"
    case .paused:
      if s.mode == .festival { return "继续调研" }
      return s.resumeTitle
    default: return "收起"
    }
  }
}

private struct SelectionLayer: View {
  @Binding var area: CGRect?
  let width: CGFloat
  let height: CGFloat
  var body: some View {
    Canvas { ctx, size in
      if let unit = area {
        let rect = unit.applying(.init(scaleX: width, y: height))
        var shade = Path(CGRect(origin: .zero, size: size))
        shade.addRect(rect)
        ctx.fill(shade, with: .color(.black.opacity(0.58)), style: FillStyle(eoFill: true))
        ctx.stroke(Path(rect), with: .color(ice), lineWidth: 1.7)
      }
    }
    .contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 2).onChanged { gesture in
        let x = min(gesture.location.x, gesture.startLocation.x)
        let y = min(gesture.location.y, gesture.startLocation.y)
        let box = CGRect(
          x: x / width, y: y / height, width: abs(gesture.translation.width) / width,
          height: abs(gesture.translation.height) / height)
        area = box.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
      }
    )
    .help("拖动框选要分享的区域，在本次任务后续观察中保持不变。")
  }
}
