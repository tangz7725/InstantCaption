import Foundation
import Speech

@main struct IntelSpeech {
  static func main() async {
    precondition(CaptionTranscriber.self == DictationTranscriber.self)
    print("SpeechTranscriber available:", SpeechTranscriber.isAvailable)
    print("Installed dictation locales:", await DictationTranscriber.installedLocales)
    for lang in Language.allCases {
      let locale = Locale(identifier: lang.locale)
      if let supported = await CaptionTranscriber.supportedLocale(equivalentTo: locale) {
        print(lang.rawValue, supported.identifier)
      } else {
        print("::warning::Dictation locale unavailable here: \(lang.locale)")
      }
    }
  }
}
