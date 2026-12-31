import Foundation
import Speech

#if arch(x86_64)
typealias CaptionTranscriber = DictationTranscriber
#else
typealias CaptionTranscriber = SpeechTranscriber
#endif

enum Language: String, CaseIterable, Identifiable {
  case en, ja, ko, zh
  static let foreignCases: [Language] = [.en, .ja, .ko]
  var id: String { rawValue }
  var name: String { ["en": "英语", "ja": "日语", "ko": "韩语", "zh": "中文"][rawValue]! }
  var locale: String { ["en": "en-US", "ja": "ja-JP", "ko": "ko-KR", "zh": "zh-CN"][rawValue]! }
  var sample: String {
    switch self {
    case .en: "We need to finish this by Friday."
    case .ja: "明日の会議は何時に始まりますか。"
    case .ko: "오늘 회의에 참석해 주셔서 감사합니다."
    case .zh: "我们需要在星期五之前完成这个项目。"
    }
  }
  func speech() async throws -> CaptionTranscriber {
    guard
      let supported = await CaptionTranscriber.supportedLocale(
        equivalentTo: Locale(identifier: locale))
    else {
      throw Problem("系统未提供\(name)语音模型")
    }
    #if arch(x86_64)
    let module = DictationTranscriber(
      locale: supported, contentHints: [], transcriptionOptions: [.punctuation],
      reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange])
    #else
    let module = SpeechTranscriber(
      locale: supported, transcriptionOptions: [],
      reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
    #endif
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await request.downloadAndInstall()
    }
    return module
  }
}
struct Problem: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
