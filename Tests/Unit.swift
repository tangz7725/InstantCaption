import Foundation

actor Fake: TranslationEngine {
  private(set) var requests = [String]()
  private(set) var pairs = [(Language, Language)]()
  func translate(_ text: String, _ language: Language, to target: Language) async throws -> String {
    requests.append(text)
    pairs.append((language, target))
    try await Task.sleep(for: .milliseconds(45))
    if text == "fail" { throw Problem("expected") }
    return "译" + text
  }
}

#if arch(x86_64)
actor SlowDraft: TranslationEngine {
  private(set) var started = false
  private(set) var cancelled = false
  func translate(_ text: String, _ language: Language, to target: Language) async throws -> String {
    if text == "draft." {
      started = true
      do { try await Task.sleep(for: .seconds(2)) }
      catch { cancelled = Task.isCancelled; throw error }
    }
    return "译" + text
  }
}
#endif

@main struct Unit {
  static func ring() {
    let buffer = AudioRing()
    var output = [Float](repeating: 0, count: 65536)
    for i in 0..<200 {
      let input = (0..<1701).map { Float($0 + 1701 * i) }
      buffer.put(input, input.count)
      precondition(buffer.take(&output, 65536) == input.count)
      precondition(output.prefix(input.count).elementsEqual(input))
    }
    buffer.put(output, 65536)
    buffer.put(output, 4096)
    precondition(buffer.dropped.load(ordering: .relaxed) == 4096)
    precondition(buffer.take(&output, 65536) == 65536)
    precondition(buffer.take(&output, 65536) == 0)
    print("PASS ring wrap, overflow, empty")
  }
  @MainActor static func main() async throws {
    ring()
    #if arch(x86_64)
    let slow = SlowDraft()
    var delivered = [String]()
    let stream = Subtitles(.en, slow) { if !$0.target.isEmpty { delivered.append($0.target) } }
    stream.failed = { _ in preconditionFailure("cancellation is not a translation error") }
    stream.update("draft.", start: 0, end: 0.3, final: false)
    for _ in 0..<200 {
      if await slow.started { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    stream.update("revised.", start: 0, end: 0.6, final: true)
    stream.update("next.", start: 0.6, end: 1.2, final: true)
    while stream.busy { try await Task.sleep(for: .milliseconds(5)) }
    let wasCancelled = await slow.cancelled
    precondition(wasCancelled && delivered == ["译revised.", "译next."])
    print("PASS revised final cancels draft without dropping ordered finals")
    #endif
    let webkit = SoundSource.resolveSource(
      path:
        "/System/Volumes/Preboot/Cryptexes/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU",
      bundleID: "com.apple.WebKit.GPU")
    precondition(webkit?.id == "webkit-gpu" && webkit?.name == "Safari / WebKit")
    let codexHelper = SoundSource.resolveSource(
      path:
        "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Versions/159.0.8154.113/Helpers/Codex (Aperitif).app/Contents/MacOS/Codex (Aperitif)",
      bundleID: "com.openai.codex.helper")
    precondition(codexHelper?.id == "/Applications/ChatGPT.app" && codexHelper?.name == "ChatGPT")
    precondition(
      SoundSource.resolveSource(path: "/usr/libexec/com.apple.something", bundleID: "com.apple.x")
        == nil)
    let appBundle = SoundSource.resolveSource(
      path: "/Applications/Google Chrome.app", bundleID: "com.google.Chrome")
    precondition(appBundle?.id == "/Applications/Google Chrome.app" && appBundle?.name == "Google Chrome")
    print("PASS source resolution (WebKit, Chromium helper, com.apple rejection)")
    precondition(
      Subtitles.parts("Dr. Smith says 3.5 hours. OK?") == ["Dr. Smith says 3.5 hours.", "OK?"])
    precondition(Subtitles.parts("本当ですか？予算は15000ドルです。九時です。").count == 3)
    precondition(Subtitles.parts("회의입니다. 취소하지 마세요.").count == 2)
    print("PASS split languages, abbreviations, decimals")
    precondition(Subtitles.previewSource("시작합니다. 화면을 공", language: .ko) == "시작합니다.")
    precondition(
      Subtitles.previewSource("시작합니다. 화면을 공유해 주세요.", language: .ko) == "시작합니다. 화면을 공유해 주세요.")
    let engine = Fake()
    var seen = [Line]()
    let s = Subtitles(.en, engine) { seen.append($0) }
    s.update("Do not", start: 0, end: 0.5, final: false)
    s.pause(at: 0.75)
    try await Task.sleep(for: .milliseconds(15))
    s.update("Do not cancel", start: 0, end: 1.0, final: true)
    s.update("duplicate", start: 0, end: 1.0, final: true)
    s.update("Next", start: 1, end: 1.5, final: true)
    while s.busy { try await Task.sleep(for: .milliseconds(10)) }
    precondition(seen.filter { !$0.target.isEmpty }.map(\.target) == ["译Do not cancel", "译Next"])
    precondition(!seen.contains { $0.source == "duplicate" })
    print("PASS old revision discarded, duplicate discarded, finals ordered")
    s.update("hello", start: 2, end: 2.3, final: false)
    try await Task.sleep(for: .milliseconds(280))
    s.update("hello", start: 2, end: 2.3, final: true)
    while s.busy { try await Task.sleep(for: .milliseconds(10)) }
    let requests = await engine.requests
    precondition(requests.filter { $0 == "hello" }.count == 1)
    precondition(seen.last?.target == "译hello")
    print("PASS identical translation reused")
    var error = false
    s.failed = { _ in error = true }
    s.update("fail", start: 3, end: 4, final: true)
    while s.busy { try await Task.sleep(for: .milliseconds(10)) }
    precondition(error && seen.last?.source == "fail")
    s.update("old language", start: 4, end: 5, final: true)
    let count = seen.count
    try await Task.sleep(for: .milliseconds(10))
    s.stop()
    s.update("ignore", start: 5, end: 6, final: false)
    try await Task.sleep(for: .milliseconds(60))
    precondition(seen.count == count)
    print("PASS translation failure leaves transcript, stop suppresses in-flight updates")
    var lyrics = LyricsBuffer()
    lyrics.apply(Line(id: 1, revision: 1, source: "Hello", target: "你好", final: false, start: 0, end: 0.5))
    precondition(lyrics.history.isEmpty && lyrics.current?.target == "你好")
    // Final without target preserves existing translation.
    lyrics.apply(Line(id: 1, revision: 2, source: "Hello", target: "", final: true, start: 0, end: 0.5))
    precondition(lyrics.current?.target == "你好" && lyrics.history.isEmpty)
    // Next sentence pushes sentence 1 into history.
    lyrics.apply(Line(id: 2, revision: 3, source: "Next one", target: "下一句", final: false, start: 1, end: 1.5))
    precondition(lyrics.history.map(\.id) == [1] && lyrics.current?.id == 2)
    // Late final translation for sentence 1 updates history without replacing sentence 2.
    lyrics.apply(Line(id: 1, revision: 4, source: "Hello", target: "你好。", final: true, start: 0, end: 0.5))
    precondition(lyrics.history.first?.target == "你好。" && lyrics.current?.id == 2)
    // Stale interim for sentence 1 is ignored.
    lyrics.apply(Line(id: 1, revision: 5, source: "Stale", target: "旧", final: false, start: 0, end: 0.4))
    precondition(lyrics.history.first?.target == "你好。" && lyrics.current?.id == 2)
    // History stays bounded to maxStored.
    let lastID = LyricsBuffer.maxStored + 10
    for id in 3...lastID {
      lyrics.apply(Line(id: id, revision: id * 10, source: "S\(id)", target: "译\(id)", final: true, start: Double(id), end: Double(id) + 0.5))
    }
    precondition(
      lyrics.history.count == LyricsBuffer.maxStored && lyrics.history.last?.id == lastID - 1
        && lyrics.current?.id == lastID)
    lyrics.clear()
    precondition(lyrics.history.isEmpty && lyrics.current == nil)
    print("PASS lyrics history buffer archiving, late final update, bound, clear")
    var tracker = FollowTracker()
    let t: TimeInterval = 10
    // Initial non-overflowing content stays following.
    precondition(!tracker.update(offsetY: 0, contentHeight: 160, containerHeight: 248, now: t))
    precondition(tracker.following)
    // Content grows past container while offset is still 0 (layout frame before auto-scroll).
    precondition(tracker.update(offsetY: 0, contentHeight: 320, containerHeight: 248, now: t))
    precondition(tracker.following)
    // Programmatic scroll catches up to the bottom (320 - 248 = 72).
    precondition(!tracker.update(offsetY: 72, contentHeight: 320, containerHeight: 248, now: t))
    precondition(tracker.following)
    // New sentence wraps/grows (+60 px) without user scrolling -> stays following and asks to scroll.
    precondition(tracker.update(offsetY: 72, contentHeight: 380, containerHeight: 248, now: t))
    precondition(tracker.following)
    precondition(!tracker.update(offsetY: 132, contentHeight: 380, containerHeight: 248, now: t))
    // Tiny rubber-band bounce at bottom stays following.
    precondition(!tracker.update(offsetY: 120, contentHeight: 380, containerHeight: 248, now: t))
    precondition(tracker.following)
    // Slow trackpad scroll upward across several small events eventually pauses following.
    for step in stride(from: 116, through: 80, by: -6) {
      _ = tracker.update(offsetY: CGFloat(step), contentHeight: 380, containerHeight: 248, now: t)
    }
    precondition(!tracker.following)
    // Content grows while user is reading history -> must stay paused and NOT scroll down.
    precondition(!tracker.update(offsetY: 80, contentHeight: 460, containerHeight: 248, now: t))
    precondition(!tracker.following)
    // User scrolls back to bottom -> resumes following automatically.
    precondition(!tracker.update(offsetY: 205, contentHeight: 460, containerHeight: 248, now: t))
    precondition(tracker.following)
    // Jump to latest ignores transient upward delta during settle animation.
    tracker.jumpToLatest(now: t)
    _ = tracker.update(offsetY: 100, contentHeight: 460, containerHeight: 248, now: t + 0.1)
    precondition(tracker.following)
    // Clearing resets state so new overflowing lines always auto-scroll.
    tracker.reset()
    precondition(tracker.following)
    precondition(tracker.update(offsetY: 0, contentHeight: 340, containerHeight: 248, now: t + 1))
    precondition(tracker.following)
    print("PASS FollowTracker content growth, slow scroll up, resume, jump, reset")
    let zhEngine = Fake()
    var zhSeen = [Line]()
    let zhSub = Subtitles(.zh, to: .ja, zhEngine) { zhSeen.append($0) }
    zhSub.update("会议九点开始。请共享屏幕。", start: 0, end: 2.0, final: true)
    while zhSub.busy { try await Task.sleep(for: .milliseconds(10)) }
    let zhPairs = await zhEngine.pairs
    precondition(zhPairs.count == 2 && zhPairs.allSatisfy { $0.0 == .zh && $0.1 == .ja })
    precondition(zhSeen.last?.target == "译会议九点开始。译请共享屏幕。")
    print("PASS Chinese source splits sentences and forwards target language")
  }
}
