import AppKit
import CoreAudio

@main struct BrowserSources {
  static func main() {
    for s in SoundSource.available() where s.name == "ChatGPT" { print("ChatGPT", s.processes) }
    var key = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    let sys = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sys, &key, 0, nil, &size) == 0, size > 0 else { return }
    var arr = [UInt32](repeating: 0, count: Int(size / 4))
    guard AudioObjectGetPropertyData(sys, &key, 0, nil, &size, &arr) == 0 else { return }
    for obj in arr {
      var active: UInt32 = 0
      var pid: pid_t = 0
      size = 4
      key.mSelector = kAudioProcessPropertyIsRunningOutput
      AudioObjectGetPropertyData(obj, &key, 0, nil, &size, &active)
      key.mSelector = kAudioProcessPropertyPID
      AudioObjectGetPropertyData(obj, &key, 0, nil, &size, &pid)
      var text: Unmanaged<CFString>?
      key.mSelector = kAudioProcessPropertyBundleID
      size = UInt32(MemoryLayout.size(ofValue: text))
      AudioObjectGetPropertyData(obj, &key, 0, nil, &size, &text)
      let name = text?.takeRetainedValue() as String? ?? ""
      if active > 0
        || ["openai", "codex", "webkit", "chatgpt", "browser", "chromium"].contains(
          where: name.lowercased().contains)
      {
        print(
          "output", active, obj, pid, name,
          NSRunningApplication(processIdentifier: pid)?.bundleURL?.lastPathComponent ?? "-")
      }
    }
  }
}
