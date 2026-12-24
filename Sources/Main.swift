import AppKit

@main struct Main {
  @MainActor static func main() {
    let args = CommandLine.arguments
    if args.contains("--stress") || args.contains("--soak") || args.contains("--clips")
      || args.contains("--benchmark") || args.contains("--tap-test") || args.contains("--zh-check")
    {
      Task { @MainActor in
        do {
          if args.contains("--stress") {
            try await stress()
          } else if args.contains("--soak") {
            try await soak(1800)
          } else if args.contains("--clips") {
            try await clips()
          } else if args.contains("--tap-test") {
            try await tapCheck()
          } else if args.contains("--zh-check") {
            try await zhCheck()
          } else {
            try benchmark()
          }
          exit(0)
        } catch {
          print(error, error as NSError)
          exit(1)
        }
      }
      RunLoop.main.run()
    } else {
      let app = NSApplication.shared
      let delegate = Controller()
      app.delegate = delegate
      app.setActivationPolicy(.accessory)
      withExtendedLifetime(delegate) { app.run() }
    }
  }
}
