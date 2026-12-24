protocol TranslationEngine: Sendable {
  func translate(_ text: String, _ language: Language, to target: Language) async throws -> String
}
extension TranslationEngine {
  func translate(_ text: String, _ language: Language) async throws -> String {
    try await translate(text, language, to: .zh)
  }
}
