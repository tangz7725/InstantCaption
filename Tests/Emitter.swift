import AVFoundation
import AppKit

// A separate, disposable audio application. No microphone or recording permission needed.
@main struct Emitter {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let file = URL(fileURLWithPath: CommandLine.arguments[1])
    guard let player = try? AVAudioPlayer(contentsOf: file) else { exit(1) }
    player.volume = 0.14
    player.prepareToPlay()
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(4))
      guard player.play() else { exit(2) }
      try? await Task.sleep(for: .seconds(player.duration + 2))
      exit(0)
    }
    withExtendedLifetime(player) { app.run() }
  }
}
