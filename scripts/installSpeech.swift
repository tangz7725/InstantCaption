import Speech

@main struct Assets {
  static func main() async throws {
    for language in Language.allCases {
      do {
        let m = try await language.speech()
        print(
          language.name, await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [m]) as Any)
      } catch { print(language.name, error) }
    }
    print(await CaptionTranscriber.installedLocales)
  }
}
