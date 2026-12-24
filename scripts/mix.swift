import AVFoundation
import Foundation

for lang in ["en", "ja", "ko"] {
  func file(_ suffix: String) -> URL {
    URL(fileURLWithPath: ".build/samples/\(lang)-\(suffix).aiff")
  }
  func read(_ suffix: String) throws -> AVAudioPCMBuffer {
    let input = try AVAudioFile(forReading: file(suffix))
    let b = AVAudioPCMBuffer(
      pcmFormat: input.processingFormat, frameCapacity: UInt32(input.length))!
    try input.read(into: b)
    return b
  }
  let speech = try read("fast")
  let other = try read("other")
  let rate = speech.format.sampleRate
  let tones = [220.0, 277.18, 329.63, 415.30, 329.63, 277.18]
  for i in 0..<Int(speech.frameLength) {
    let t = Double(i) / rate
    let j = Int((t - 2.0) * other.format.sampleRate)
    let overlay: Float =
      (0..<Int(other.frameLength)).contains(j) ? other.floatChannelData![0][j] * 0.55 : 0
    let pitch = tones[Int(t * 3) % tones.count]
    let tone =
      0.018 * sin(t * 2 * Double.pi * pitch) * exp(-2 * (t * 3).truncatingRemainder(dividingBy: 1))
    speech.floatChannelData![0][i] = speech.floatChannelData![0][i] * 0.75 + overlay + Float(tone)
  }
  let output = try AVAudioFile(forWriting: file("mix"), settings: speech.format.settings)
  try output.write(from: speech)
  print(lang, Double(speech.frameLength) / rate, "seconds", other.frameLength)
}
