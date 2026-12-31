import Foundation

struct Line {
  let id: Int
  let revision: Int
  let source: String
  var target = ""
  let final: Bool
  let start: Double
  let end: Double
}

struct LyricsBuffer {
  static let maxStored = 80
  private(set) var history = [Line]()
  private(set) var current: Line?

  mutating func clear() {
    history = []
    current = nil
  }

  mutating func apply(_ item: Line) {
    if let active = current {
      if item.id < active.id {
        // Late final translation for an already-archived line should fill in history in place.
        if item.final, let index = history.firstIndex(where: { $0.id == item.id }) {
          if !item.target.isEmpty || history[index].source != item.source {
            var updated = item
            if updated.target.isEmpty && history[index].source == item.source {
              updated.target = history[index].target
            }
            history[index] = updated
          }
        }
        return
      }
      if item.id == active.id && item.revision < active.revision {
        return
      }
      if item.id > active.id {
        if history.last?.id != active.id {
          history.append(active)
          if history.count > Self.maxStored {
            history.removeFirst(history.count - Self.maxStored)
          }
        }
      }
    }
    var updated = item
    if item.final && item.target.isEmpty, let active = current,
      active.id == item.id && active.source == item.source
    {
      updated.target = active.target
    }
    current = updated
  }
}

struct FollowTracker {
  private(set) var following = true
  private var anchorOffsetY: CGFloat = 0
  private var lastContentHeight: CGFloat = 0
  private var ignoreUpwardUntil: TimeInterval = 0

  mutating func reset() {
    following = true
    anchorOffsetY = 0
    lastContentHeight = 0
    ignoreUpwardUntil = 0
  }

  mutating func jumpToLatest(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    following = true
    ignoreUpwardUntil = now + 0.35
  }

  // Returns true if the caller should programmatically scroll to the bottom.
  mutating func update(
    offsetY: CGFloat,
    contentHeight: CGFloat,
    containerHeight: CGFloat,
    now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> Bool {
    let clampedOffset = max(0, offsetY)
    let overflows = contentHeight > containerHeight + 4
    let distanceFromBottom = max(0, contentHeight - (clampedOffset + containerHeight))
    let contentChanged = abs(contentHeight - lastContentHeight) > 1
    lastContentHeight = contentHeight

    if !overflows {
      following = true
      anchorOffsetY = 0
      return false
    }

    if distanceFromBottom <= 20 {
      // Near or at the bottom: track the live bottom offset (including when content shrinks).
      following = true
      anchorOffsetY = clampedOffset
      return false
    }

    if following {
      if now >= ignoreUpwardUntil && clampedOffset < anchorOffsetY - 8 && distanceFromBottom > 36 {
        // User genuinely scrolled upward (even slowly across multiple trackpad events).
        following = false
        return false
      }
      if clampedOffset > anchorOffsetY {
        anchorOffsetY = clampedOffset
      }
      return contentChanged && distanceFromBottom > 2
    }

    return false
  }
}

@MainActor final class Subtitles {
  private let engine: any TranslationEngine
  let language: Language
  let target: Language
  private var lastPause = -Double.infinity
  private var draft: Line?
  private var finals = [Line]()
  private var preview: Line?
  #if arch(x86_64)
  private var translationTask: Task<Void, Never>?
  private var pendingDraft: (id: Int, source: String)?
  #endif
  private var working = false
  private var running = true
  private var serial = 0, revision = 0
  private var lastPreview = -Double.infinity
  private var submitted = -1
  private var committedEnd = -Double.infinity
  private var started = 0.0
  private var sentences = [Int: [String: String]]()
  private var translated = [Int: (String, String)]()
  private var timer: Task<Void, Never>?
  private let display: (Line) -> Void
  var failed: (String) -> Void = { _ in }
  private(set) var busy = false
  init(
    _ lang: Language, to target: Language = .zh, _ engine: any TranslationEngine,
    display: @escaping (Line) -> Void
  ) {
    self.engine = engine
    language = lang
    self.target = target
    self.display = display
  }
  func stop() {
    running = false
    #if arch(x86_64)
    translationTask?.cancel()
    #endif
    busy = false
    timer?.cancel()
    draft = nil
    preview = nil
    finals = []
    translated = [:]
    sentences = [:]
  }
  func update(_ text: String, start: Double, end: Double, final: Bool) {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard running, !value.isEmpty, end > committedEnd else { return }
    let previous = draft
    if previous == nil {
      serial += 1
      started = ProcessInfo.processInfo.systemUptime
    }
    if previous?.source == value && !final { return }
    revision += 1
    var line = Line(
      id: serial, revision: revision, source: value, final: final, start: start, end: end)
    if let old = translated[serial], !final && value.hasPrefix(old.0) { line.target = old.1 }
    if final { committedEnd = end }
    display(line)
    preview = nil
    if final {
      timer?.cancel()
      draft = nil
      #if arch(x86_64)
      // A revised final should not wait for a draft that will be discarded.
      // Keep useful work for an unchanged part or a matching complete draft.
      if let pendingDraft, pendingDraft.id == line.id,
        pendingDraft.source != line.source, !Self.parts(line.source).contains(pendingDraft.source) {
        translationTask?.cancel()
      }
      #endif
      finals.append(line)
      pump()
    } else {
      draft = line
      let common = value.commonPrefix(with: previous?.source ?? "")
      let stable = language == .en ? common.split(separator: " ").count >= 2 : common.count >= 2
      let boundary = value.last.map { "。！？、，,.!?".contains($0) } ?? false
      schedule(early: boundary || stable || abs(end - lastPause) < 0.4)
    }
  }
  func pause(at time: Double) {
    lastPause = time
    if let d = draft, time >= d.start && time - d.end < 1.3 { schedule(early: true) }
  }
  private func schedule(early: Bool) {
    guard let d = draft, submitted != d.revision else { return }
    timer?.cancel()
    let now = ProcessInfo.processInfo.systemUptime
    let due = max(
      lastPreview + 0.2, early ? now : (lastPreview < started ? started + 0.12 : lastPreview + 0.5))
    timer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0, due - now)))
      guard !Task.isCancelled, let self, self.running, self.draft?.revision == d.revision else {
        return
      }
      self.preview = d
      self.pump()
    }
  }
  // SpeechTranscriber may combine several sentences in a single revision.
  // Translate complete sentences separately to preserve subtitle boundaries.
  static func parts(_ text: String) -> [String] {
    var output = [String]()
    var segment = ""
    let abbreviations: Set<String> = ["Mr.", "Mrs.", "Dr.", "Ms.", "e.g.", "i.e.", "Prof.", "U.S."]
    for i in text.indices {
      let char = text[i]
      segment.append(char)
      let next = text.index(after: i)
      let period = char == "." && (next == text.endIndex || text[next].isWhitespace)
      guard "。！？!?".contains(char) || period else { continue }
      if period && abbreviations.contains(String(segment.split(separator: " ").last ?? "")) {
        continue
      }
      if next < text.endIndex && "!?。？！.".contains(text[next]) { continue }
      output.append(segment.trimmingCharacters(in: .whitespacesAndNewlines))
      segment = ""
    }
    let rest = segment.trimmingCharacters(in: .whitespacesAndNewlines)
    if !rest.isEmpty { output.append(rest) }
    return output
  }

  // A single Hangul syllable at the end of an interim word can reverse the meaning.
  // Hold only the short new clause. Always translate the complete final revision.
  static func previewSource(_ source: String, language: Language) -> String {
    guard language == .ko else { return source }
    let parts = parts(source)
    guard parts.count > 1, let tail = parts.last, tail.count < 9,
      let word = tail.split(separator: " ").last, word.count == 1,
      let scalar = word.unicodeScalars.first, (0xAC00...0xD7A3).contains(scalar.value)
    else { return source }
    return String(source.dropLast(tail.count)).trimmingCharacters(in: .whitespaces)
  }

  private func translatedText(_ item: Line) async throws -> String {
    let parts = Self.parts(
      item.final ? item.source : Self.previewSource(item.source, language: language))
    var result = ""
    for part in parts {
      guard running else { return "" }
      if let known = sentences[item.id]?[part] {
        result += known
        continue
      }
      #if arch(x86_64)
      try Task.checkCancellation()
      if !item.final { pendingDraft = (item.id, part) }
      #endif
      let value = try await engine.translate(part, language, to: target)
      guard running else { return "" }
      if let c = part.last, "。！？!?.".contains(c), (sentences[item.id]?.count ?? 0) < 32 {
        sentences[item.id, default: [:]][part] = value
      }
      result += value
      if !item.final && draft?.revision != item.revision
        && !finals.contains(where: { $0.id == item.id && $0.source == item.source })
      {
        return ""
      }
    }
    return result
  }

  private func pump() {
    guard running, !working else { return }
    var item: Line
    if !finals.isEmpty {
      item = finals.removeFirst()
    } else if let p = preview {
      item = p
      preview = nil
      submitted = p.revision
      lastPreview = ProcessInfo.processInfo.systemUptime
    } else {
      busy = false
      return
    }
    working = true
    busy = true
    let work = Task {
      defer {
        #if arch(x86_64)
        translationTask = nil
        pendingDraft = nil
        #endif
        working = false
        pump()
      }
      guard running else { return }
      do {
        if let (input, result) = translated[item.id], input == item.source {
          item.target = result
        } else {
          item.target = try await translatedText(item)
        }
        guard running else { return }
        if item.final {
          sentences[item.id] = nil
          translated[item.id] = nil
          display(item)
        } else if draft?.revision == item.revision
          || finals.contains(where: { $0.id == item.id && $0.source == item.source })
        {
          translated[item.id] = (Self.previewSource(item.source, language: language), item.target)
          if draft?.revision == item.revision { display(item) }
        }
      } catch {
        #if arch(x86_64)
        if Task.isCancelled { return }
        #endif
        sentences[item.id] = nil
        translated[item.id] = nil
        if running { failed(error.localizedDescription) }
      }
    }
    #if arch(x86_64)
    translationTask = work
    if !item.final { pendingDraft = (item.id, item.source) }
    #else
    _ = work
    #endif
  }
}
