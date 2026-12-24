import AVFoundation
import CoreAudio
import Foundation

func benchmark() throws {
  let vad = try VoiceDetector()
  let silence = [Int16](repeating: 0, count: 16000)
  let paused = try silence.withUnsafeBufferPointer { try vad.consume($0) }
  guard !paused else { throw Problem("静音误检") }
  print("Silero OK")
  let start = Date()
  let mt = try Translator(gpu: CommandLine.arguments.contains("--gpu"))
  print("load ms", Int(-start.timeIntervalSinceNow * 1000))
  if let i = CommandLine.arguments.firstIndex(of: "--cases"), i + 1 < CommandLine.arguments.count {
    _ = try mt.translate(Language.en.sample, .en)
    let rows = try String(contentsOfFile: CommandLine.arguments[i+1], encoding: .utf8)
    for row in rows.split(separator: "\n") {
      let fields = row.split(separator: "\t", maxSplits: 1)
      guard fields.count == 2, let lang = Language(rawValue: String(fields[0])) else {
        throw Problem("无效的基准测试行")
      }
      let now = Date()
      let output = try mt.translate(String(fields[1]), lang)
      print(lang.rawValue, Int(-now.timeIntervalSinceNow * 1000), fields[1], output, separator: "\t")
    }
    return
  }
  let texts = [
    [
      "Good morning.", "Please share your screen.", "The meeting starts at nine.",
      "Do not cancel the meeting.", "We need to finish this by Friday.",
    ],
    ["おはようございます。", "画面を共有してください。", "会議は九時からです。", "会議をキャンセルしないでください。", "金曜日までに終わらせる必要があります。"],
    ["좋은 아침입니다.", "화면을 공유해 주세요.", "회의는 아홉 시에 시작합니다.", "회의를 취소하지 마세요.", "금요일까지 끝내야 합니다."],
  ]
  for (i, language) in Language.foreignCases.enumerated() {
    _ = try mt.translate(language.sample, language)
    var times = [Int]()
    for n in 0..<20 {
      let phrase = texts[i][n % 5]
      let now = Date()
      let result = try mt.translate(phrase, language)
      times.append(Int(-now.timeIntervalSinceNow * 1000))
      if n < 5 { print(phrase, result) }
    }
    times.sort()
    print(language.name, "ms median", Double(times[9] + times[10]) / 2, "P95", times[18])
  }
}

private func hasNine(_ text: String) -> Bool {
  text.contains("九点") || text.contains("9点")
}

@MainActor func clips() async throws {
  let engine = LocalEngine()
  for l in Language.foreignCases {
    let file = URL(fileURLWithPath: ".build/samples/\(l.rawValue).aiff")
    _ = try await engine.translate(l.sample, l)
    for vad in [true, false] {
      var completed = [String]()
      var firstText: Int?
      var firstTranslation: Int?
      var firstNine: Int?
      var lastFinal: Int?
      var badPreview = false
      var start = Date()
      let subtitles = Subtitles(l, engine) { line in
        print(
          Int(-start.timeIntervalSinceNow * 1000), line.id, line.final, line.source, line.target)
        let ms = Int(-start.timeIntervalSinceNow * 1000)
        if firstText == nil { firstText = ms }
        if !line.target.isEmpty && firstTranslation == nil { firstTranslation = ms }
        if hasNine(line.target) && firstNine == nil {
          firstNine = ms
        }
        if line.target.contains("球的屏幕") { badPreview = true }
        if line.final && !line.target.isEmpty {
          completed.append(line.target)
          lastFinal = ms
        }
      }
      let session = LiveSession(subtitles)
      session.began = { start = Date() }
      session.failure = { print("failure", $0) }
      let stats = try await session.run(ids: nil, file: file, vad: vad)
      print(l.rawValue, "vad", vad, stats, "final", completed)
      print(
        "timing", l.rawValue, vad, firstText ?? -1, firstTranslation ?? -1, firstNine ?? -1,
        lastFinal ?? -1)
      session.stop()
      let final = completed.joined()
      guard !badPreview, firstNine != nil, hasNine(final),
        (final.contains("屏幕") || final.contains("画面")),
        (final.contains("共享") || final.contains("分享")), stats.drops == 0,
        !vad || stats.pauses > 0
      else { throw Problem("未完成音频翻译") }
    }
  }
}

@MainActor func tapCheck() async throws {
  let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: ".build/samples/en.aiff"))
  player.volume = 0.12
  player.prepareToPlay()
  var key = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  var pid = getpid()
  var obj: UInt32 = 0
  var size: UInt32 = 4
  guard
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &key, 4, &pid, &size, &obj)
      == 0, obj != 0
  else { throw Problem("无测试音源") }
  let tap = Tap()
  let format = try tap.start([obj])
  defer { tap.stop() }
  print(format)
  guard player.play() else { throw Problem("无法播放测试音频") }
  var peak: Float = 0
  var count = 0
  var frame = [Float](repeating: 0, count: 4096)
  for _ in 0..<160 {
    try await Task.sleep(for: .milliseconds(20))
    let n = tap.ring.take(&frame, 4096)
    count += n
    peak = frame.prefix(n).reduce(peak) { max($0, abs($1)) }
  }
  print("tap frames", count, "peak", peak)
  guard peak > 0 else { throw Problem("没有采集到测试信号，请检查录音授权") }
}

@MainActor func soak(_ seconds: Double) async throws {
  let engine = LocalEngine()
  _ = try await engine.translate(Language.en.sample, .en)
  var start = Date()
  var total = 0
  var last = 0
  var delays = [Double]()
  let subtitles = Subtitles(.en, engine) { item in
    if item.final && !item.target.isEmpty {
      let elapsed = -start.timeIntervalSinceNow
      delays.append(elapsed - item.end)
      total += 1
      if Int(elapsed) / 60 > last {
        last = Int(elapsed) / 60
        let sorted = delays.sorted()
        print(
          "minute", last, "translated", total, "median", sorted[sorted.count / 2], "P95",
          sorted[Int(Double(sorted.count) * 0.95)])
        fflush(stdout)
        delays = []
      }
    }
  }
  let live = LiveSession(subtitles)
  live.began = { start = Date() }
  let stats = try await live.run(
    ids: nil, file: URL(fileURLWithPath: ".build/samples/en.aiff"), duration: seconds)
  print(stats, "translated", total)
  live.stop()
  guard total > Int(seconds / 4), stats.drops == 0 else { throw Problem("持续测试失败") }
}

@MainActor func tapTranslation(_ session: LiveSession) async throws {
  let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: ".build/samples/en.aiff"))
  player.volume = 0.18
  player.prepareToPlay()
  var key = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  var pid = getpid()
  var obj: UInt32 = 0
  var size: UInt32 = 4
  guard
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &key, 4, &pid, &size, &obj)
      == 0, obj != 0
  else { throw Problem("无测试音源") }
  session.began = { _ = player.play() }
  let stats = try await session.run(ids: [obj], duration: 5)
  print(stats)
  guard stats.peak > 0, stats.drops == 0 else { throw Problem("系统音频链路异常") }
}

@MainActor func stress() async throws {
  let engine = LocalEngine()
  for lang in Language.foreignCases {
    _ = try await engine.translate(lang.sample, lang)
    for flavor in ["fast", "mix"] {
      var start = Date()
      var final = [String]()
      let s = Subtitles(lang, engine) { line in
        if line.final && !line.target.isEmpty {
          print(
            lang.rawValue, flavor, Int(1000 * (-start.timeIntervalSinceNow - line.end)),
            line.source, "→", line.target)
          final.append(line.target)
        }
      }
      let session = LiveSession(s)
      session.began = { start = Date() }
      let stats = try await session.run(
        ids: nil, file: URL(fileURLWithPath: ".build/samples/\(lang.rawValue)-\(flavor).aiff"))
      session.stop()
      print(lang.rawValue, flavor, stats)
      fflush(stdout)
      guard !final.isEmpty, stats.drops == 0 else { throw Problem("复杂语音测试失败") }
    }
  }
}

@MainActor func zhCheck() async throws {
  let engine = LocalEngine()
  let phrases = [
    "早上好。",
    "请共享您的屏幕。",
    "会议在九点开始。",
    "请不要取消会议。",
    "我们需要在周五之前完成这个项目。",
  ]
  for dest in Language.foreignCases {
    _ = try await engine.translate(Language.zh.sample, .zh, to: dest)
    var times = [Int]()
    for phrase in phrases {
      let now = Date()
      let result = try await engine.translate(phrase, .zh, to: dest)
      let ms = Int(-now.timeIntervalSinceNow * 1000)
      times.append(ms)
      print("zh->\(dest.rawValue)", "\(ms)ms", phrase, "→", result)
      guard !result.isEmpty else { throw Problem("中文译文为空") }
    }
    times.sort()
    print("zh->\(dest.rawValue) median ms", times[times.count / 2])
  }
  let file = URL(fileURLWithPath: ".build/samples/zh.aiff")
  if FileManager.default.fileExists(atPath: file.path) {
    for dest in Language.foreignCases {
      var finals = [String]()
      let s = Subtitles(.zh, to: dest, engine) { line in
        if line.final && !line.target.isEmpty {
          print("clip zh->\(dest.rawValue)", line.source, "→", line.target)
          finals.append(line.target)
        }
      }
      let session = LiveSession(s)
      let stats = try await session.run(ids: nil, file: file, vad: true)
      session.stop()
      guard !finals.isEmpty, stats.drops == 0 else { throw Problem("中文语音流式翻译失败") }
    }
  }
  await engine.shutdown()
}
