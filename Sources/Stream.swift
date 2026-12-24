import AVFoundation
import Foundation
import Speech

final class Resampler {
  private let converter: AVAudioConverter
  private let output: AVAudioFormat
  init(_ input: AVAudioFormat, _ output: AVAudioFormat) throws {
    guard let c = AVAudioConverter(from: input, to: output) else { throw Problem("无法建立音频转换器") }
    converter = c
    self.output = output
  }
  func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
    let capacity = Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate
    let pcm = AVAudioPCMBuffer(
      pcmFormat: output, frameCapacity: UInt32(capacity.rounded(.up)) + 128)!
    var used = false
    var error: NSError?
    let status = converter.convert(to: pcm, error: &error) { _, state in
      if used {
        state.pointee = .noDataNow
        return nil
      }
      state.pointee = .haveData
      used = true
      return buffer
    }
    if let error { throw error }
    if status == .error { throw Problem("重采样失败") }
    return pcm
  }
}

struct StreamStats {
  var frames = 0, pauses = 0, drops = 0
  var peak: Float = 0
}

@MainActor final class LiveSession {
  let sub: Subtitles
  private let tap = Tap()
  private var analyzer: SpeechAnalyzer?
  private var reader: Task<Void, Never>?
  private var feeding: Task<StreamStats, Error>?
  private var input: AsyncStream<AnalyzerInput>.Continuation?
  private var closed = false
  var began: () -> Void = {}
  var level: (Float) -> Void = { _ in }
  var status: (String) -> Void = { _ in }
  var failure: (String) -> Void = { _ in }
  init(_ sub: Subtitles) { self.sub = sub }
  func stop() {
    guard !closed else { return }
    closed = true
    sub.stop()
    tap.stop()
    feeding?.cancel()
    reader?.cancel()
    input?.finish()
    if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
  }
  func run(ids: [AudioObjectID]?, file: URL? = nil, vad: Bool = true, duration: Double = 0)
    async throws -> StreamStats
  {
    let module = try await sub.language.speech()

    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
      format.sampleRate == 16000, format.commonFormat == .pcmFormatInt16, format.channelCount == 1
    else { throw Problem("当前识别资源未提供 16 kHz 单声道 Int16 格式") }
    try Task.checkCancellation()
    let analyzer = SpeechAnalyzer(
      modules: [module], options: .init(priority: .userInitiated, modelRetention: .lingering))
    self.analyzer = analyzer
    try await analyzer.prepareToAnalyze(in: format)

    try Task.checkCancellation()
    let (stream, continuation) = AsyncStream.makeStream(
      of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(100))
    input = continuation
    reader = Task { [weak self] in
      do {
        for try await result in module.results {
          guard let self, !closed else { break }
          sub.update(
            String(result.text.characters), start: result.range.start.seconds,
            end: result.range.end.seconds, final: result.isFinal)
        }
      } catch { if let self, !closed { failure(error.localizedDescription) } }
    }
    try await analyzer.start(inputSequence: stream)

    try Task.checkCancellation()
    guard !closed else { throw CancellationError() }

    let audio = try file.map { try AVAudioFile(forReading: $0) }
    let source = try audio?.processingFormat ?? tap.start(ids)
    let ring = tap.ring
    status("正在聆听")
    began()
    let task = Task.detached(priority: .userInitiated) { [weak self] () throws -> StreamStats in
      let resampler = try Resampler(source, format)
      let detector = vad ? try VoiceDetector() : nil
      let block = AVAudioPCMBuffer(
        pcmFormat: source, frameCapacity: UInt32(source.sampleRate / 50))!
      var stats = StreamStats()
      var lastMeter = 0
      let clock = ContinuousClock()
      let origin = clock.now
      var due = origin
      var silence = 30
      defer { continuation.finish() }
      while !Task.isCancelled {
        if let audio {
          if audio.framePosition >= audio.length {
            block.frameLength = 0
          } else {
            try audio.read(
              into: block,
              frameCount: min(block.frameCapacity, UInt32(audio.length - audio.framePosition)))
          }
          if block.frameLength == 0 {
            if silence == 0 {
              if duration <= 0 || clock.now >= origin.advanced(by: .seconds(duration)) { break }
              audio.framePosition = 0
              silence = 30
              continue
            }
            silence -= 1
            block.frameLength = block.frameCapacity
            for c in 0..<Int(source.channelCount) {
              block.floatChannelData![c].update(repeating: 0, count: Int(block.frameLength))
            }
          }
          due = due.advanced(by: .seconds(Double(block.frameLength) / source.sampleRate))
          try await clock.sleep(until: due, tolerance: .milliseconds(1))
        } else {
          let count = ring.take(block.floatChannelData![0], Int(block.frameCapacity))
          if duration > 0 && clock.now >= origin.advanced(by: .seconds(duration)) { break }
          if count == 0 {
            try await Task.sleep(for: .milliseconds(6))
            continue
          }
          block.frameLength = UInt32(count)
        }
        let pcm = try resampler.convert(block)
        guard pcm.frameLength > 0 else { continue }
        let samples = UnsafeBufferPointer(
          start: pcm.int16ChannelData![0], count: Int(pcm.frameLength))
        stats.frames += samples.count
        let peak = samples.reduce(Float.zero) { max($0, abs(Float($1)) / 32768) }
        stats.peak = max(stats.peak, peak)
        if stats.frames - lastMeter >= 1600 {
          lastMeter = stats.frames
          await self?.meter(peak)
        }
        if try detector?.consume(samples) == true {
          stats.pauses += 1
          await self?.onPause(at: Double(stats.frames) / 16000)
        }
        if case .dropped = continuation.yield(AnalyzerInput(buffer: pcm)) { stats.drops += 1 }
      }
      stats.drops += ring.dropped.load(ordering: .relaxed)
      return stats
    }
    feeding = task
    let stats = try await task.value
    if file != nil { print("fed", stats) }
    try Task.checkCancellation()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    await reader?.value
    while sub.busy { try await Task.sleep(for: .milliseconds(10)) }
    return stats
  }
  private func meter(_ peak: Float) { if !closed { level(peak) } }
  private func onPause(at time: Double) { if !closed { sub.pause(at: time) } }
}
