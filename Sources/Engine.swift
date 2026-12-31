import CryptoKit
import Foundation

let modelRoot = Bundle.main.resourceURL!.appendingPathComponent("Models")

final class Translator {
  private let handle: UnsafeMutableRawPointer
  init(gpu: Bool = false, threads: Int32 = 4) throws {
    try ModelStore.validate(ModelStore.file)
    #if arch(x86_64)
    let useGPU: Int32 = 0
    #else
    let useGPU: Int32 = gpu ? 1 : 0
    #endif
    guard let h = mt_open(ModelStore.file.path, useGPU, threads)
    else { throw Problem(String(cString: mt_error())) }
    handle = h
  }
  func translate(_ text: String, _ language: Language, to target: Language = .zh) throws -> String {
    guard let output = mt_translate(handle, target.rawValue, text) else {
      throw Problem(String(cString: mt_error()))
    }
    let raw = String(cString: output).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { throw Problem("空译文") }
    guard target == .zh else { return raw }
    return raw.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? raw
  }
  deinit { mt_close(handle) }
}

actor LocalEngine: TranslationEngine {
  private var translator: Translator?
  private var closed = false
  func shutdown() {
    closed = true
    translator = nil
  }

  #if arch(x86_64)
  private var gpu = false
  #else
  private var gpu = !UserDefaults.standard.bool(forKey: "cpuOnly")
  #endif
  func translate(_ text: String, _ language: Language, to target: Language = .zh) throws -> String {
    guard !closed else { throw CancellationError() }
    do {
      if translator == nil { translator = try Translator(gpu: gpu) }
      return try translator!.translate(text, language, to: target)
    } catch  where gpu {
      translator = nil
      gpu = false
      translator = try Translator()
      return try translator!.translate(text, language, to: target)
    }
  }
}

final class VoiceDetector {
  private let handle: UnsafeMutableRawPointer
  private var frame = [Float]()
  private var active = false
  private var quiet = 0
  init() throws {
    guard let h = vad_open(modelRoot.appendingPathComponent("silero.onnx").path)
    else { throw Problem(String(cString: mt_error())) }
    handle = h
    frame.reserveCapacity(512)
  }
  deinit { vad_close(handle) }
  func consume(_ samples: UnsafeBufferPointer<Int16>) throws -> Bool {
    var paused = false
    for sample in samples {
      frame.append(Float(sample) / 32768)
      if frame.count < 512 { continue }
      let score = vad_score(handle, frame)
      frame.removeAll(keepingCapacity: true)
      if score < 0 { throw Problem(String(cString: mt_error())) }
      if score >= 0.5 {
        active = true
        quiet = 0
      } else if active {
        quiet += 1
        if quiet >= 7 {
          paused = true
          active = false
        }
      }
    }
    return paused
  }
}
