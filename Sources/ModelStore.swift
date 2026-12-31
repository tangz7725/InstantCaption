import SwiftUI
import CryptoKit

enum ModelStore {
  #if arch(x86_64)
  static let quantization = "Q4_K_M"
  static let size: Int64 = 1_133_080_448
  static let checksum = "dc5f44fcf1fa496ee7ad725982c0c8c553a4de00259b53af84c4b89fb0c06699"
  static let directory = "InstantCaption-Intel"
  #else
  static let quantization = "Q8_0"
  static let size: Int64 = 1_908_528_192
  static let checksum = "5c3fe0b1408a5ceb0143184ef247b11b579c525f4b02b060e6c851bb76fef1a4"
  static let directory = "InstantCaption"
  #endif
  static let name = "Hy-MT2-1.8B-\(quantization).gguf"
  static let source = URL(string: "https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF/resolve/6c541cd9ceb0f6ae60efb2c29fb597a498203db1/" + name)!
  static let folder = URL.applicationSupportDirectory.appendingPathComponent(directory + "/Models")
  static let file = folder.appendingPathComponent(name)
  static let partial = folder.appendingPathComponent(name + ".part")
  static let fm = FileManager.default
  static var installed: Bool { fm.fileExists(atPath: file.path) }

  static func validate(_ url: URL) throws {
    guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == Int(size) else {
      throw Problem("文件大小不匹配，请选择腾讯官方 \(quantization) 模型")
    }
    let data = try Data(contentsOf: url, options: .alwaysMapped)
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    guard hex == checksum
    else { throw Problem("模型 SHA-256 校验失败，请重新下载") }
  }

  static func prepare(bytes: Int64) throws {
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    if let available = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
      .volumeAvailableCapacityForImportantUsage, available < bytes {
      throw Problem("磁盘空间不足，请预留 2 GB")
    }
  }

  static func install(_ url: URL) throws {
    let temp = folder.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    if url == partial {
      try fm.moveItem(at: url, to: temp)
    } else {
      try prepare(bytes: size)
      try fm.copyItem(at: url, to: temp)
    }
    try validate(temp)
    if installed { _ = try fm.replaceItemAt(file, withItemAt: temp) }
    else { try fm.moveItem(at: temp, to: file) }
    try? fm.removeItem(at: partial)
  }
}

@MainActor final class ModelManager: ObservableObject {
  @Published var installed = ModelStore.installed
  @Published var busy = false
  @Published var downloading = false
  @Published var message = ""
  @Published var bytes = ModelManager.received()
  private var process: Process?
  func stopDownload() {
    if let process, process.isRunning { process.terminate() }
  }
  private var pauseRequested = false
  private var discard = false

  static func received() -> Int64 {
    Int64((try? ModelStore.partial.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
  }

  func cancel() {
    if downloading { discard = true; process?.terminate() }
    else {
      do {
        try ModelStore.fm.removeItem(at: ModelStore.partial)
        bytes = 0
        message = ""
      } catch { message = error.localizedDescription }
    }
  }
  func pause() { pauseRequested = true; process?.terminate() }

  func begin(_ input: URL?, controller: Controller) {
    guard !busy else { return }
    busy = true
    discard = false
    pauseRequested = false
    Task {
      defer {
        busy = false
        downloading = false
        process = nil
        bytes = Self.received()
        installed = ModelStore.installed
      }
      do {
        if input == nil && bytes != ModelStore.size {
          try ModelStore.prepare(bytes: ModelStore.size - bytes)
          let p = Process()
          p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
          p.arguments = ["-q", "--proto", "=https", "--proto-redir", "=https", "-fsSL",
            "--connect-timeout", "20", "--speed-limit", "1024", "--speed-time", "45",
            "-C", "-", "-o", ModelStore.partial.path, ModelStore.source.absoluteString]
          p.standardError = FileHandle.nullDevice
          try p.run()
          process = p
          downloading = true
          message = "正在从 Hugging Face 下载…"
          while p.isRunning {
            try await Task.sleep(for: .milliseconds(250))
            bytes = Self.received()
          }
          downloading = false
          if discard { cancel(); return }
          if pauseRequested { message = "已暂停，可继续下载"; return }
          guard p.terminationStatus == 0 else {
            throw Problem("下载失败（curl \(p.terminationStatus)），可重试、清除进度或导入本地文件")
          }
        }
        message = "正在校验 SHA-256…"
        try await Task.detached { try ModelStore.install(input ?? ModelStore.partial) }.value
        controller.resetModel()
        message = "模型已就绪，请从菜单栏开启字幕"
      } catch { message = (error as? Problem)?.message ?? error.localizedDescription }
    }
  }
}

struct ModelSettings: View {
  unowned let controller: Controller
  @ObservedObject var manager: ModelManager
  @State private var confirm = false

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label("即时字幕  ·  InstantCaption", systemImage: "captions.bubble").font(.title2.bold())
      Text("翻译在 Mac 上完成。下载仅获取模型，不上传会议音频或字幕。")
      GroupBox {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("Hy-MT2 1.8B \(ModelStore.quantization)").bold()
            Spacer()
            Text(manager.installed ? "已安装" : "未安装").foregroundStyle(.secondary)
          }
          HStack {
            Text(String(format: "Tencent  ·  %.2f GB", Double(ModelStore.size) / 1e9))
            Link("Apache 2.0", destination: URL(string: "https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF/blob/main/LICENSE.txt")!)
            Spacer()
            Link("官方下载 ↗", destination: ModelStore.source)
          }
          if manager.bytes > 0 || manager.downloading {
            ProgressView(value: min(1, Double(manager.bytes) / Double(ModelStore.size)))
            Text("\(manager.bytes / 1_000_000) MB / \((ModelStore.size + 999_999) / 1_000_000) MB").monospacedDigit()
          }
        }.padding(8)
      }
      Text("可导入官方 \(ModelStore.quantization) 文件或包含该模型的应用。更换或删除模型将停止当前字幕。")
        .font(.callout).foregroundStyle(.secondary)
      if !manager.message.isEmpty { Text(manager.message).font(.callout).textSelection(.enabled) }
      HStack {
        if manager.downloading {
          Button("暂停") { manager.pause() }
          Button("取消下载") { manager.cancel() }
        } else if manager.busy {
          ProgressView().controlSize(.small)
        } else {
          Button(manager.bytes > 0 ? "继续下载" : manager.installed ? "重新下载" : "下载并安装") {
            manager.begin(nil, controller: controller)
          }.buttonStyle(.borderedProminent)
          Button("导入…") {
            let panel = NSOpenPanel()
            panel.prompt = "导入"
            if panel.runModal() == .OK, let url = panel.url {
              manager.begin(url.pathExtension == "app"
                ? url.appendingPathComponent("Contents/Resources/Models/" + ModelStore.name)
                : url, controller: controller)
            }
          }
          if manager.bytes > 0 { Button("清除进度") { manager.cancel() } }
          Spacer()
          if manager.installed {
            Button("访达") { NSWorkspace.shared.activateFileViewerSelecting([ModelStore.file]) }
            Button("删除", role: .destructive) { confirm = true }
          }
        }
      }
    }.padding(24).frame(width: 520, height: 375, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
    .alert("删除本地翻译模型并停止字幕？", isPresented: $confirm) {
      Button("取消", role: .cancel) {}
      Button("删除", role: .destructive) {
        do {
          try ModelStore.fm.removeItem(at: ModelStore.file)
          controller.resetModel()
          manager.installed = false
          manager.message = ""
        } catch { manager.message = error.localizedDescription }
      }
    }
  }
}
