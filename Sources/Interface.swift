import AppKit
import Carbon.HIToolbox
import CoreAudio
import SwiftUI

enum HistoryMode: String, CaseIterable, Identifiable {
  case zh, both, source
  var id: String { rawValue }
  var label: String {
    switch self {
    case .zh: "仅译文"
    case .both: "双语"
    case .source: "仅原文"
    }
  }
}

@MainActor final class Controller: NSObject, ObservableObject, NSApplicationDelegate {
  @Published var language =
    Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "en") ?? .en
  @Published var target: Language = {
    let source = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "en") ?? .en
    guard source == .zh else { return .zh }
    let saved = Language(rawValue: UserDefaults.standard.string(forKey: "target") ?? "en") ?? .en
    return saved == .zh ? .en : saved
  }()
  private var lastForeignTarget: Language = {
    let saved =
      Language(rawValue: UserDefaults.standard.string(forKey: "lastForeignTarget") ?? "en") ?? .en
    return saved == .zh ? .en : saved
  }()
  @Published var source = UserDefaults.standard.string(forKey: "source") ?? ""
  @Published var sources = [SoundSource]()
  @Published var running = false
  @Published var level: Float = 0
  @Published var status = "准备就绪"
  @Published var warning = ""
  @Published var line: Line?
  @Published var history = [Line]()
  @Published var scrollReset = 0
  @Published var needsAudio = false
  private var lyrics = LyricsBuffer()
  private var lastSignal = Date()
  private var shortcutWarning = false
  private let panel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 790, height: 248),
    styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
  private let menuPanel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 316, height: 390),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private var outsideMonitor: Any?
  private var keyMonitor: Any?
  private var icon: NSStatusItem!
  private var session: LiveSession?
  private var engine = LocalEngine()
  private let modelManager = ModelManager()
  private var modelWindow: NSWindow?
  func showModel() {
    closeMenu()
    if modelWindow == nil {
      let view = ModelSettings(controller: self, manager: modelManager)
      let window = NSWindow(contentViewController: NSHostingController(rootView: view))
      window.title = "即时字幕 · 翻译模型"
      window.styleMask = [.titled, .closable]
      window.isReleasedWhenClosed = false
      window.center()
      modelWindow = window
    }
    NSApp.activate()
    modelWindow?.makeKeyAndOrderFront(nil)
  }
  func resetModel() {
    stop()
    changeDevice()
  }
  private var retiring: Task<Void, Never>?
  private var quitting = false
  private var task: Task<Void, Never>?, monitor: Task<Void, Never>?
  private var hotkey: EventHotKeyRef?
  func applicationDidFinishLaunching(_ notification: Notification) {
    refresh()
    if source.isEmpty {
      source =
        sources.first(where: {
          ["zoom.us", "TencentMeeting", "腾讯会议", "Google Chrome", "Safari"].contains($0.name)
        })?.id ?? "*"
    }
    icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    icon.button?.target = self
    icon.button?.action = #selector(toggleMenu)
    updateIcon()
    menuPanel.isOpaque = false
    menuPanel.backgroundColor = .clear
    menuPanel.hasShadow = true
    menuPanel.level = .popUpMenu
    menuPanel.hidesOnDeactivate = false
    menuPanel.isReleasedWhenClosed = false
    menuPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    menuPanel.contentViewController = NSHostingController(rootView: Controls(state: self))
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.minSize = NSSize(width: 410, height: 120)
    panel.contentView = NSHostingView(rootView: Overlay(state: self))
    if let frame = NSScreen.main?.visibleFrame {
      panel.setFrameOrigin(NSPoint(x: frame.midX - 395, y: frame.minY + 65))
    }
    panel.setFrameAutosaveName("SubtitleOverlay")
    if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
      reposition()
    }
    panel.isReleasedWhenClosed = false
    panel.ignoresMouseEvents = UserDefaults.standard.bool(forKey: "pass")
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        Task { @MainActor in (NSApp.delegate as? Controller)?.toggle() }
        return noErr
      }, 1, &type, nil, nil)
    if RegisterEventHotKey(
      UInt32(kVK_ANSI_T), UInt32(cmdKey | optionKey), EventHotKeyID(signature: 0x5441_4e47, id: 1),
      GetApplicationEventTarget(), 0, &hotkey) != noErr
    {
      shortcutWarning = true
      warning = "快捷键已被占用"
    }
    #if QA
      if CommandLine.arguments.contains("--video-test") {
        Task {
          do {
            try await videoTest()
            NSApp.terminate(nil)
          } catch {
            print(error)
            shutdown()
            exit(1)
          }
        }
        return
      }
      if CommandLine.arguments.contains("--menu-test") {
        Task {
          showOnLaunch()
          try? await Task.sleep(for: .seconds(1))
          let visible = NSScreen.main?.visibleFrame ?? .zero
          print(
            "menuPanel", menuPanel.isVisible, "button",
            icon.button?.window?.isVisible ?? false, "frame", menuPanel.frame,
            "visibleMaxY", visible.maxY)
          guard menuPanel.isVisible,
            let view = menuPanel.contentView,
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
          else {
            print("菜单不可见")
            exit(1)
          }
          if menuPanel.frame.maxY > visible.maxY + 0.5 {
            print("菜单遮挡了状态栏", menuPanel.frame.maxY, ">", visible.maxY)
            exit(1)
          }
          view.cacheDisplay(in: view.bounds, to: bitmap)
          try? bitmap.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: ".build/menu.png"))
          print("menu", view.bounds)
          shutdown()
          exit(0)
        }
        return
      }
      if CommandLine.arguments.contains("--source-test") {
        Task {
          do {
            try await sourceTest()
            NSApp.terminate(nil)
          } catch {
            print(error)
            shutdown()
            exit(1)
          }
        }
        return
      }
    #endif
    if CommandLine.arguments.contains("--window-test") {
      Task {
        do {
          try await windowTest()
          NSApp.terminate(nil)
        } catch {
          print(error)
          shutdown()
          exit(1)
        }
      }
    } else {
      showOnLaunch()
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !menuPanel.isVisible { showOnLaunch() }
    return true
  }
  private func showOnLaunch() {
    guard ModelStore.installed else { showModel(); return }
    Task {
      try? await Task.sleep(for: .milliseconds(250))
      if !menuPanel.isVisible { toggleMenu() }
    }
  }
  func repositionMenuIfVisible() {
    if menuPanel.isVisible {
      Task { @MainActor in
        if self.menuPanel.isVisible { self.positionMenu() }
      }
    }
  }
  private func positionMenu() {
    guard let view = menuPanel.contentView else { return }
    view.layoutSubtreeIfNeeded()
    let fitting = view.fittingSize
    let size = NSSize(width: max(316, fitting.width), height: fitting.height)
    let buttonRect: NSRect
    if let button = icon.button, let win = button.window, win.isVisible {
      buttonRect = win.convertToScreen(button.convert(button.bounds, to: nil))
    } else {
      buttonRect = .zero
    }
    let screen =
      (buttonRect != .zero ? NSScreen.screens.first(where: { $0.frame.intersects(buttonRect) }) : nil)
      ?? NSScreen.main
    guard let screen else { return }
    let visible = screen.visibleFrame
    let x: CGFloat
    if buttonRect != .zero {
      x = min(max(buttonRect.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
    } else {
      x = visible.maxX - size.width - 12
    }
    let topY =
      buttonRect != .zero ? min(buttonRect.minY - 6, visible.maxY - 6) : (visible.maxY - 10)
    let y = max(visible.minY + 8, topY - size.height)
    menuPanel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
  }
  private func openMenu() {
    refresh()
    positionMenu()
    menuPanel.orderFrontRegardless()
    icon.button?.highlight(true)
    if outsideMonitor == nil {
      outsideMonitor = NSEvent.addGlobalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown]
      ) { [weak self] _ in
        Task { @MainActor in self?.closeMenu() }
      }
    }
    if keyMonitor == nil {
      keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        if event.keyCode == 53, self?.menuPanel.isVisible == true {
          self?.closeMenu()
          return nil
        }
        return event
      }
    }
  }
  private func closeMenu() {
    menuPanel.orderOut(nil)
    icon.button?.highlight(false)
    if let outsideMonitor {
      NSEvent.removeMonitor(outsideMonitor)
      self.outsideMonitor = nil
    }
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }
  }
  #if QA
    private func videoTest() async throws {
      let expected = "/Applications/ChatGPT.app"
      guard let selection = SoundSource.available().first(where: { $0.id == expected }),
        !selection.processes.isEmpty
      else { throw Problem("内置浏览器没有音源") }
      _ = try await engine.translate(Language.en.sample, .en)
      panel.orderFrontRegardless()
      var ready = Date()
      var final = 0
      var updates = 0
      let words = [
        "explain", "assume", "apple", "innovative", "competition", "why", "leaders", "martin",
        "brothers", "different", "same", "computer", "success", "result", "people", "achieve",
        "others", "assumptions", "challenge",
      ]
      let chinese = [
        "解释", "苹果", "创新", "竞争", "为什么", "领导", "马丁", "兄弟", "不同", "相同", "电脑", "成功", "结果", "人", "实现",
        "其他", "假设", "挑战",
      ]
      let sub = Subtitles(.en, engine) { [weak self] line in
        self?.render(line)
        guard !line.target.isEmpty else { return }
        updates += 1
        if line.final { final += 1 }
        let matched = words.filter { line.source.lowercased().contains($0) }
        let zh = chinese.filter { line.target.contains($0) }
        print(
          "ms", Int(-ready.timeIntervalSinceNow * 1000), "id", line.id, "final", line.final,
          "matched", matched, zh, "delay", Int((-ready.timeIntervalSinceNow - line.end) * 1000))
        fflush(stdout)
      }
      let live = LiveSession(sub)
      session = live
      live.began = {
        ready = Date()
        let active = selection.processes.filter { SoundSource.isRunningOutput($0) }
        print("ready", selection.processes, "active", active)
        fflush(stdout)
      }
      live.status = { [weak self] in self?.status = $0 }
      let stats = try await live.run(ids: selection.processes, duration: 48)
      let activeAfter = selection.processes.filter { SoundSource.isRunningOutput($0) }
      let latest = SoundSource.available().first(where: { $0.id == expected })?.processes ?? []
      print(
        "YT", stats, updates, final, "visible", panel.isVisible, "activeAfter", activeAfter,
        "latest", latest)
      if stats.frames == 0 {
        throw Problem("未收到音频回调（frames=0），请确认内置浏览器正在发声且音频子进程已纳入")
      }
      if stats.peak == 0 {
        throw Problem("已收到音频帧但全静音（peak=0），请检查视频音量或系统录音权限")
      }
      guard final > 0, panel.isVisible else { throw Problem("未确认有效字幕") }
    }
    private func sourceTest() async throws {
      // Do not use system-wide capture, or fall back to another application, in this test.
      let fixture = URL(fileURLWithPath: ".build/CaptionFixture.app").standardizedFileURL
      let aiff = URL(fileURLWithPath: ".build/samples/en.aiff")
      language = .en
      source = fixture.path
      guard hotkey != nil else { throw Problem("未注册快捷键") }
      _ = try await engine.translate(language.sample, language)
      var lastID: AudioObjectID?
      for index in 0..<2 {
        let process = Process()
        process.executableURL = fixture.appendingPathComponent("Contents/MacOS/CaptionFixture")
        process.arguments = [aiff.path]
        try process.run()
        var selection: SoundSource?
        for _ in 0..<28 {
          try await Task.sleep(for: .milliseconds(100))
          refresh()
          selection = sources.first(where: { $0.id == fixture.path })
          if let selection, selection.processes.first != lastID { break }
        }
        guard let selection, let id = selection.processes.first, id != lastID else {
          throw Problem("测试音源未注册或未刷新")
        }
        lastID = id
        if index == 0 { start() }
        print("selected", selection.name, id)
        var peak: Float = 0
        for n in 1...110 {
          try await Task.sleep(for: .milliseconds(100))
          peak = max(peak, level)
          if n % 10 == 0 {
            print(
              n, status, peak, line?.source ?? "-", line?.target ?? "-", panel.isVisible, warning)
          }
          if line?.target.contains("屏幕") == true && peak > 0 { break }
        }
        guard peak > 0, panel.isVisible, line?.target.contains("屏幕") == true else {
          throw Problem("应用音频字幕缺失 " + status)
        }
        print("application audio OK", index)
        while process.isRunning { try await Task.sleep(for: .milliseconds(100)) }
      }
      pass(true)
      guard panel.ignoresMouseEvents else { throw Problem("鼠标穿透失败") }
      stop()
      guard line == nil, !panel.isVisible else { throw Problem("停止后残留字幕") }
      print("source restart, pass-through, stop OK")
    }
  #endif
  private func windowTest() async throws {
    guard icon.button?.image != nil, panel.collectionBehavior.contains(.fullScreenAuxiliary) else {
      throw Problem("悬浮窗配置错误")
    }
    _ = try await engine.translate(Language.en.sample, .en)
    panel.orderFrontRegardless()
    let subs = Subtitles(.en, engine) { [weak self] in self?.render($0) }
    let live = LiveSession(subs)
    session = live
    try await tapTranslation(live)
    try await Task.sleep(for: .milliseconds(100))
    guard let view = panel.contentView, panel.isVisible,
      let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { throw Problem("无法渲染字幕窗口") }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])?.write(
      to: URL(fileURLWithPath: ".build/window.png"))
    guard line?.target.contains("屏幕") == true else { throw Problem("未显示目标字幕") }
    print("window test OK", panel.frame, line!.target)
  }
  func reposition() {
    if let frame = NSScreen.main?.visibleFrame {
      panel.setFrame(
        NSRect(x: frame.midX - 395, y: frame.minY + 65, width: 790, height: 248), display: true)
    }
  }
  func refresh() { sources = SoundSource.available() }
  func pass(_ enabled: Bool) { panel.ignoresMouseEvents = enabled }
  func updateIcon() {
    icon.button?.image = NSImage(
      systemSymbolName: running ? "captions.bubble.fill" : "captions.bubble",
      accessibilityDescription: "即时字幕")
    icon.button?.toolTip = "即时字幕 · ⌥⌘T"
  }
  @objc func toggleMenu() {
    if menuPanel.isVisible {
      closeMenu()
    } else {
      openMenu()
    }
  }
  func selectSource(_ lang: Language) {
    guard lang != language else { return }
    language = lang
    target = lang == .zh ? (lastForeignTarget == .zh ? .en : lastForeignTarget) : .zh
    changed()
  }
  func selectTarget(_ lang: Language) {
    guard lang != .zh, lang != target else { return }
    lastForeignTarget = lang
    target = lang
    changed()
  }
  func changed() {
    #if QA
      if CommandLine.arguments.contains("--source-test") { return }
    #endif
    UserDefaults.standard.set(language.rawValue, forKey: "language")
    UserDefaults.standard.set(target.rawValue, forKey: "target")
    UserDefaults.standard.set(lastForeignTarget.rawValue, forKey: "lastForeignTarget")
    UserDefaults.standard.set(source, forKey: "source")
    if running {
      stop()
      start()
    }
  }
  func changeDevice() {
    guard !quitting else { return }
    retiring = Task.detached { [engine, retiring] in
      await engine.shutdown()
      await retiring?.value
    }
    engine = LocalEngine()
    changed()
  }
  func toggle() { if running { stop() } else { start() } }
  func clearCaptions() {
    lyrics.clear()
    line = nil
    history = []
    scrollReset += 1
  }
  func stop() {
    session?.stop()
    session = nil
    task?.cancel()
    monitor?.cancel()
    running = false
    level = 0
    clearCaptions()
    needsAudio = false
    panel.orderOut(nil)
    status = "已停止"
    warning = ""
    updateIcon()
  }
  func fail(_ message: String) {
    stop()
    status = "无法启动"
    warning = message
    if !menuPanel.isVisible { openMenu() } else { positionMenu() }
  }
  private func render(_ item: Line) {
    lyrics.apply(item)
    history = lyrics.history
    line = lyrics.current
  }
  func start() {
    guard !quitting, !running else { return }
    guard ModelStore.installed else { showModel(); return }
    refresh()
    let ids = sources.first(where: { $0.id == source })?.processes
    guard source == "*" || ids != nil else {
      fail("所选应用未输出音频，请开始播放后刷新音源。")
      return
    }
    running = true
    warning = shortcutWarning ? "快捷键已被占用" : ""
    status = "正在准备本地模型…"
    updateIcon()
    let l = language
    let t = l == .zh ? (target == .zh ? .en : target) : .zh
    let subtitles = Subtitles(l, to: t, engine) { [weak self] in self?.render($0) }
    let live = LiveSession(subtitles)
    session = live
    live.level = { [weak self] peak in
      self?.level = peak
      if peak > 0.0001 {
        self?.lastSignal = Date()
        self?.needsAudio = false
      }
    }
    live.began = { [weak self] in self?.lastSignal = Date() }
    live.status = { [weak self] in self?.status = $0 }
    live.failure = { [weak self] in self?.fail($0) }
    subtitles.failed = { [weak self] _ in self?.warning = "本地翻译不可用，继续显示原文。请检查模型后重试。" }
    panel.orderFrontRegardless()
    task = Task {
      do {
        do { _ = try await engine.translate(l.sample, l, to: t) } catch {
          if !Task.isCancelled { subtitles.failed(error.localizedDescription) }
        }
        try Task.checkCancellation()
        status = "检查语音资源及录音权限…"
        let output = OutputRoute()
        monitor = Task {
          while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            let now =
              source == "*"
              ? nil : SoundSource.available().first(where: { $0.id == source })?.processes
            if status == "正在聆听" && -lastSignal.timeIntervalSinceNow > 6 { needsAudio = true }
            if output != OutputRoute() || (now != nil && now?.sorted() != ids?.sorted()) {
              stop()
              start()
              return
            }
            if source != "*" && now == nil {
              status = "等待所选应用重新播放"
            } else if status == "等待所选应用重新播放" {
              status = "正在聆听"
            }
          }
        }
        _ = try await live.run(ids: ids)
      } catch { if !Task.isCancelled { fail(error.localizedDescription) } }
    }
  }
  // Release model buffers before ggml tears down its Metal devices at process exit.
  private func shutdown() {
    quitting = true
    modelManager.stopDownload()
    closeMenu()
    stop()
    // AppKit may already be in its termination loop. Neither cleanup task
    // can depend on the main actor resuming before this callback returns.
    let done = DispatchSemaphore(value: 0)
    Task.detached { [engine, retiring] in
      await engine.shutdown()
      await retiring?.value
      done.signal()
    }
    done.wait()
  }
  func applicationWillTerminate(_ notification: Notification) { shutdown() }
}

struct Controls: View {
  @ObservedObject var state: Controller
  @AppStorage("pass") var pass = false
  @AppStorage("cpuOnly") var cpu = false
  @AppStorage("size") var size = 24.0
  @AppStorage("opacity") var opacity = 0.82
  @AppStorage("historyCount") var historyCount = 2.0
  @AppStorage("historyMode") var historyMode = HistoryMode.zh.rawValue
  private let accent = Color(red: 0.36, green: 0.91, blue: 0.78)
  private let ink = Color(red: 0.06, green: 0.12, blue: 0.16)
  private var sourceName: String {
    if state.source == "*" { return "全部系统音频" }
    return state.sources.first(where: { $0.id == state.source })?.name ?? "等待应用播放"
  }
  var body: some View {
    let hasHistory = Int(historyCount) > 0
    let hasCaptions = state.line != nil || !state.history.isEmpty
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        Image(systemName: "waveform").font(.headline.bold()).foregroundStyle(accent)
        Text("即时字幕").font(.headline.weight(.semibold))
        Spacer()
        Label("本机处理", systemImage: "lock").font(.caption2).foregroundStyle(.secondary)
      }
      HStack(spacing: 3) {
        ForEach(Language.allCases) { language in
          let selected = language == state.language
          Button {
            state.selectSource(language)
          } label: {
            Text(language.name).font(.callout.weight(selected ? .semibold : .regular))
              .foregroundStyle(selected ? accent : Color.white.opacity(0.72))
              .frame(maxWidth: .infinity).padding(.vertical, 5)
              .background(
                selected ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
        }
      }.padding(2).background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
      if state.language == .zh {
        HStack(spacing: 8) {
          Text("译为").font(.caption).foregroundStyle(.secondary)
          HStack(spacing: 3) {
            ForEach(Language.foreignCases) { dest in
              let selected = dest == state.target
              Button {
                state.selectTarget(dest)
              } label: {
                Text(dest.name).font(.caption.weight(selected ? .semibold : .regular))
                  .foregroundStyle(selected ? accent : Color.white.opacity(0.72))
                  .frame(maxWidth: .infinity).padding(.vertical, 3.5)
                  .background(
                    selected ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5)
                  )
                  .contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
          }.padding(2).background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
        }
      }
      HStack(spacing: 8) {
        Text("音源").font(.callout).foregroundStyle(.secondary)
        Menu {
          Button("全部系统音频") {
            state.source = "*"
            state.changed()
          }
          Divider()
          ForEach(state.sources) { source in
            Button(source.name) {
              state.source = source.id
              state.changed()
            }
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "speaker.wave.2").font(.caption)
            Text(sourceName).font(.callout).lineLimit(1)
            Spacer()
            Image(systemName: "chevron.up.chevron.down").font(.caption2)
          }.padding(.horizontal, 9).padding(.vertical, 5)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(
          horizontal: false, vertical: true)
        Button {
          state.refresh()
        } label: {
          Image(systemName: "arrow.clockwise").font(.callout)
        }.buttonStyle(.plain).help("刷新正在使用音频的应用")
      }
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Circle().fill(state.running ? accent : Color.secondary).frame(width: 6, height: 6)
          Text(state.status).font(.caption).lineLimit(1)
          Spacer()
          HStack(spacing: 2.5) {
            ForEach(0..<10, id: \.self) { index in
              Capsule().fill(
                Double(state.level) * 40 > Double(index) ? accent : Color.white.opacity(0.18)
              )
              .frame(width: 3.5, height: 9)
            }
          }.accessibilityLabel("音频电平")
        }
        if state.needsAudio {
          Text("若持续无声，请检查音源及系统录音权限。").font(.caption2).foregroundStyle(.secondary)
        }
        if !state.warning.isEmpty {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(state.warning).font(.caption2).foregroundStyle(.orange).fixedSize(
              horizontal: false, vertical: true)
            if state.running { Button("重试") { state.changed() }.font(.caption2) }
          }
        }
        Button(action: state.toggle) {
          HStack {
            Image(systemName: state.running ? "stop.fill" : "play.fill").font(.callout)
            Text(state.running ? "停止字幕" : "开启双语字幕").font(.callout.weight(.semibold))
            Spacer()
            Text("⌥⌘T").font(.caption).opacity(0.72)
          }.padding(.horizontal, 12).padding(.vertical, 9)
            .foregroundStyle(state.running ? Color.white : ink)
            .background(
              state.running ? Color.white.opacity(0.15) : accent,
              in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      Divider().opacity(0.5)
      VStack(spacing: 6) {
        HStack(spacing: 8) {
          Text("字号").font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
          Slider(value: $size, in: 16...40, step: 1)
          Text("\(Int(size))").font(.caption).monospacedDigit().frame(width: 32, alignment: .trailing)
        }
        HStack(spacing: 8) {
          Text("底色").font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
          Slider(value: $opacity, in: 0.2...1)
          Text("\(Int((opacity*100).rounded()))%").font(.caption).monospacedDigit().frame(
            width: 32, alignment: .trailing)
        }
        HStack(spacing: 8) {
          Text("历史").font(.caption).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
          Slider(value: $historyCount, in: 0...4, step: 1)
          Text(hasHistory ? "\(Int(historyCount))句" : "关").font(.caption).monospacedDigit().frame(
            width: 32, alignment: .trailing)
        }
        HStack(spacing: 3) {
          ForEach(HistoryMode.allCases) { mode in
            let selected = historyMode == mode.rawValue
            Button {
              historyMode = mode.rawValue
            } label: {
              Text(mode.label).font(.caption2.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? accent : Color.white.opacity(0.68))
                .frame(maxWidth: .infinity).padding(.vertical, 4)
                .background(
                  selected ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5)
                )
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
        .padding(2)
        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 7))
        .opacity(hasHistory ? 1 : 0.4)
        .disabled(!hasHistory)
        .padding(.top, 2)
      }
      HStack {
        Toggle("鼠标穿透", isOn: $pass).font(.caption).onChange(of: pass) { state.pass(pass) }
        Spacer()
        #if arch(x86_64)
        Text("Intel · 仅用 CPU").font(.caption).foregroundStyle(.secondary)
        #else
        Toggle("仅用 CPU", isOn: $cpu).font(.caption).onChange(of: cpu) { state.changeDevice() }
          .help("仅使用 CPU 运行本地翻译")
        #endif
      }
      Divider().opacity(0.5)
      HStack(spacing: 12) {
        Button("重置位置") { state.reposition() }
          .font(.caption).buttonStyle(.plain).foregroundStyle(accent)
        Button {
          state.clearCaptions()
        } label: {
          HStack(spacing: 3) {
            Image(systemName: "trash").font(.caption2)
            Text(state.history.isEmpty ? "清除字幕" : "清除 (\(state.history.count + (state.line == nil ? 0 : 1)))")
              .font(.caption)
          }
        }
        .buttonStyle(.plain)
        .foregroundStyle(hasCaptions ? .orange : .secondary)
        .disabled(!hasCaptions)
        Spacer()
        Button("模型") { state.showModel() }.font(.caption).buttonStyle(.plain)
        Button("退出") { NSApp.terminate(nil) }.font(.caption).buttonStyle(.plain)
          .foregroundStyle(.white.opacity(0.85))
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 13)
    .frame(width: 316)
    .tint(accent)
    .toggleStyle(.switch)
    .controlSize(.mini)
    .onChange(of: state.warning) { state.repositionMenuIfVisible() }
    .onChange(of: state.needsAudio) { state.repositionMenuIfVisible() }
    .onChange(of: state.language) { state.repositionMenuIfVisible() }
    .background(
      LinearGradient(
        colors: [
          Color(red: 0.095, green: 0.16, blue: 0.21), Color(red: 0.065, green: 0.09, blue: 0.13),
        ], startPoint: .topLeading, endPoint: .bottomTrailing),
      in: RoundedRectangle(cornerRadius: 14)
    )
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.14)))
    .environment(\.colorScheme, .dark)
  }
}

// Keep the most recent complete clause when a long transcript overflows the panel.
private func visibleTail(_ value: String, limit: Int) -> String {
  guard value.count > limit else { return value }
  let tail = value.suffix(limit)
  if let boundary = tail.prefix(limit / 2).firstIndex(where: { "，。！？、,.!?".contains($0) }) {
    return String(tail[tail.index(after: boundary)...]).trimmingCharacters(in: .whitespaces)
  }
  return "…" + tail
}

private struct ScrollSnapshot: Equatable {
  let offsetY: CGFloat
  let contentHeight: CGFloat
  let containerHeight: CGFloat
}

struct Overlay: View {
  @ObservedObject var state: Controller
  @AppStorage("size") var size = 24.0
  @AppStorage("opacity") var opacity = 0.82
  @AppStorage("historyCount") var historyCount = 2.0
  @AppStorage("historyMode") var historyMode = HistoryMode.zh.rawValue
  @AppStorage("pass") var pass = false
  @State private var tracker = FollowTracker()
  @State private var isAtBottom = true
  @State private var hovering = false
  private var mode: HistoryMode { HistoryMode(rawValue: historyMode) ?? .zh }
  private var hasCaptions: Bool { state.line != nil || !state.history.isEmpty }
  private var canScrollBack: Bool { state.history.count > max(0, Int(historyCount)) || !isAtBottom }
  private func historyOpacity(index: Int, total: Int, limit: Int) -> Double {
    if !isAtBottom { return 0.84 }
    let age = total - index
    guard age <= limit else { return 0 }
    switch age {
    case 1: return 0.56
    case 2: return 0.38
    default: return 0.26
    }
  }
  private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool = false) {
    tracker.jumpToLatest()
    isAtBottom = true
    let jump = {
      if animated {
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
      } else {
        proxy.scrollTo("bottom", anchor: .bottom)
      }
    }
    jump()
    // Re-pin once history compaction (full text -> single-line spotlight) finishes layout.
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(60))
      if isAtBottom { proxy.scrollTo("bottom", anchor: .bottom) }
    }
  }
  @ViewBuilder private func historyList(limit: Int) -> some View {
    if !state.history.isEmpty {
      let total = state.history.count
      VStack(spacing: 6) {
        ForEach(Array(state.history.enumerated()), id: \.element.id) { index, prev in
          let age = total - index
          let isSpotlight = age <= limit
          let alpha = historyOpacity(index: index, total: total, limit: limit)
          let showFull = !isAtBottom || !isSpotlight
          VStack(spacing: 1) {
            if mode == .both || mode == .source {
              Text(showFull ? prev.source : visibleTail(prev.source, limit: 110))
                .font(.system(size: size * (mode == .source ? 0.64 : 0.48)))
                .foregroundStyle(.white.opacity(mode == .source ? alpha : alpha * 0.78))
                .lineLimit(showFull ? nil : 1)
            }
            if mode == .zh || mode == .both {
              let text = prev.target.isEmpty ? prev.source : prev.target
              Text(showFull ? text : visibleTail(text, limit: 64))
                .font(.system(size: size * 0.68, weight: .medium))
                .foregroundStyle(.white.opacity(alpha))
                .lineLimit(showFull ? nil : 1)
            }
          }
          .frame(maxWidth: .infinity)
          .truncationMode(.tail)
          .id(prev.id)
        }
      }
    }
  }
  private func currentLineView(_ line: Line) -> some View {
    let target = line.target.isEmpty ? (state.warning.isEmpty ? "…" : "翻译暂不可用") : line.target
    return VStack(spacing: 4) {
      Text(visibleTail(line.source, limit: 135))
        .font(.system(size: size * 0.72))
        .foregroundStyle(.white.opacity(isAtBottom ? 0.85 : 0.72))
        .lineLimit(2)
      Text(visibleTail(target, limit: 74))
        .font(.system(size: size * 1.12, weight: .semibold))
        .foregroundStyle(.white)
        .lineLimit(2)
    }
    .frame(maxWidth: .infinity)
    .truncationMode(.head)
    .id("current")
  }
  private func scrollContent(_ line: Line, limit: Int) -> some View {
    VStack(spacing: 10) {
      historyList(limit: limit)
      currentLineView(line)
    }
    .multilineTextAlignment(.center)
    .padding(.horizontal, 20)
    .padding(.top, 26)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity)
    .overlay(alignment: .bottom) {
      Color.clear.frame(height: 1).id("bottom")
    }
  }
  private func handleScrollGeometry(_ snap: ScrollSnapshot, proxy: ScrollViewProxy) {
    let wasFollowing = isAtBottom
    let shouldScroll = tracker.update(
      offsetY: snap.offsetY,
      contentHeight: snap.contentHeight,
      containerHeight: snap.containerHeight)
    if isAtBottom != tracker.following {
      isAtBottom = tracker.following
    }
    if shouldScroll || (!wasFollowing && tracker.following) {
      Task { @MainActor in
        if isAtBottom { proxy.scrollTo("bottom", anchor: .bottom) }
      }
    }
  }
  private func clearButton() -> some View {
    Button {
      state.clearCaptions()
    } label: {
      HStack(spacing: 3) {
        Image(systemName: "trash").font(.caption2)
        Text("清除").font(.caption2.weight(.medium))
      }
      .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.55))
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .background(.white.opacity(hovering ? 0.16 : 0.07), in: Capsule())
    }
    .buttonStyle(.plain)
    .help("清除当前与历史字幕")
    .padding(.top, 8)
    .padding(.trailing, 14)
  }
  var body: some View {
    let limit = max(0, Int(historyCount))
    ZStack(alignment: .topTrailing) {
      if let line = state.line {
        ScrollViewReader { proxy in
          ScrollView(.vertical) {
            scrollContent(line, limit: limit)
          }
          .defaultScrollAnchor(.bottom)
          .scrollIndicators(canScrollBack ? .visible : .hidden)
          .onScrollGeometryChange(for: ScrollSnapshot.self) { geo in
            ScrollSnapshot(
              offsetY: geo.contentOffset.y,
              contentHeight: geo.contentSize.height,
              containerHeight: geo.containerSize.height)
          } action: { _, snap in
            handleScrollGeometry(snap, proxy: proxy)
          }
          .onChange(of: state.line?.id) {
            if isAtBottom { scrollToLatest(proxy, animated: true) }
          }
          .onChange(of: state.line?.source) {
            if isAtBottom { proxy.scrollTo("bottom", anchor: .bottom) }
          }
          .onChange(of: state.line?.target) {
            if isAtBottom { proxy.scrollTo("bottom", anchor: .bottom) }
          }
          .onChange(of: state.history.count) {
            if isAtBottom { scrollToLatest(proxy, animated: true) }
          }
          .onChange(of: Int(historyCount)) {
            if isAtBottom { scrollToLatest(proxy) }
          }
          .onChange(of: historyMode) {
            if isAtBottom { scrollToLatest(proxy) }
          }
          .overlay(alignment: .bottom) {
            if !isAtBottom && !pass {
              Button {
                scrollToLatest(proxy, animated: true)
              } label: {
                Label("回到最新", systemImage: "arrow.down")
                  .font(.caption.weight(.medium))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 4)
                  .background(.black.opacity(0.75), in: Capsule())
                  .overlay(Capsule().stroke(.white.opacity(0.25)))
              }
              .buttonStyle(.plain)
              .padding(.bottom, 8)
            }
          }
        }
      } else {
        Label(state.needsAudio ? "暂未检测到声音，请检查音源" : state.status, systemImage: "waveform")
          .foregroundStyle(.white.opacity(0.82))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if hasCaptions && !pass {
        clearButton()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onHover { hovering = $0 }
    .onChange(of: state.scrollReset) {
      tracker.reset()
      isAtBottom = true
    }
    .onChange(of: state.line == nil) { _, empty in
      if empty {
        tracker.reset()
        isAtBottom = true
      }
    }
    .animation(.easeOut(duration: 0.18), value: isAtBottom)
    .animation(.easeOut(duration: 0.18), value: Int(historyCount))
    .animation(.easeOut(duration: 0.18), value: historyMode)
    .background(.black.opacity(opacity), in: RoundedRectangle(cornerRadius: 18))
    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.16)))
  }
}
