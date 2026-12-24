import AVFoundation
import AppKit
import CoreAudio
import Synchronization

private let systemID = AudioObjectID(kAudioObjectSystemObject)
private func check(_ result: OSStatus) throws {
  if result != noErr { throw Problem("系统音频错误 \(result)，请检查系统设置 → 隐私与安全性 → 屏幕与系统录音。") }
}
private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
  .init(
    mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
}
private func number(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32 {
  var value: UInt32 = 0
  var size: UInt32 = 4
  var addr = address(key)
  AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
  return value
}
struct OutputRoute: Equatable {
  let id: UInt32
  let sampleRate: Double
  init() {
    id = number(systemID, kAudioHardwarePropertyDefaultOutputDevice)
    var addr = address(kAudioDevicePropertyNominalSampleRate)
    var frequency = 0.0
    var size: UInt32 = 8
    if id != 0 { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &frequency) }
    sampleRate = frequency
  }
}

struct SoundSource: Identifiable, Equatable {
  let id: String
  let name: String
  var processes: [AudioObjectID]
  static func isRunningOutput(_ object: AudioObjectID) -> Bool {
    number(object, kAudioProcessPropertyIsRunningOutput) != 0
  }
  static func bundleID(of object: AudioObjectID) -> String {
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    var addr = address(kAudioProcessPropertyBundleID)
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == 0,
      let text = value?.takeRetainedValue()
    else { return "" }
    return text as String
  }
  static func resolveSource(path: String, bundleID: String) -> (id: String, name: String)? {
    if bundleID == "com.apple.WebKit.GPU" {
      return ("webkit-gpu", "Safari / WebKit")
    }
    let root: String
    if let range = path.range(of: ".app/") {
      root = String(path[..<range.lowerBound]) + ".app"
    } else if path.hasSuffix(".app") {
      root = path
    } else {
      return nil
    }
    let name = URL(fileURLWithPath: root).deletingPathExtension().lastPathComponent
    return (root, name)
  }
  static func available() -> [Self] {
    var addr = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(systemID, &addr, 0, nil, &size) == 0, size > 0 else {
      return []
    }
    var objects = [UInt32](repeating: 0, count: Int(size / 4))
    guard AudioObjectGetPropertyData(systemID, &addr, 0, nil, &size, &objects) == 0 else {
      return []
    }
    var sources = [String: Self]()
    for obj in objects {
      let pid = pid_t(bitPattern: number(obj, kAudioProcessPropertyPID))
      guard pid > 0, pid != getpid() else { continue }
      // Chromium audio services often have no NSRunningApplication or bundle URL.
      // Resolve the outermost app from their executable path too.
      var executable = [CChar](repeating: 0, count: 4096)
      let length = proc_pidpath(pid, &executable, 4096)
      let path =
        length > 0
        ? String(cString: executable)
        : (NSRunningApplication(processIdentifier: pid)?.bundleURL?.path ?? "")
      let bundle = bundleID(of: obj)
      guard let resolved = resolveSource(path: path, bundleID: bundle),
        resolved.id != Bundle.main.bundlePath
      else { continue }
      sources[resolved.id, default: Self(id: resolved.id, name: resolved.name, processes: [])]
        .processes.append(obj)
    }
    return sources.values.sorted { $0.name < $1.name }
  }
}

// One producer on the real-time audio thread, one consumer on the conversion task.
final class AudioRing: @unchecked Sendable {
  private let capacity = 65536
  private let storage = UnsafeMutablePointer<Float>.allocate(capacity: 65536)
  private let read = Atomic(0), write = Atomic(0)
  let dropped = Atomic(0)
  deinit { storage.deallocate() }
  func put(_ data: UnsafePointer<Float>, _ count: Int) {
    let w = write.load(ordering: .relaxed)
    guard w + count - read.load(ordering: .acquiring) <= capacity else {
      dropped.wrappingAdd(count, ordering: .relaxed)
      return
    }
    let start = w % capacity
    let n = min(count, capacity - start)
    storage.advanced(by: start).update(from: data, count: n)
    if n < count { storage.update(from: data + n, count: count - n) }
    write.store(w + count, ordering: .releasing)
  }
  func take(_ out: UnsafeMutablePointer<Float>, _ limit: Int) -> Int {
    let r = read.load(ordering: .relaxed)
    let count = min(limit, write.load(ordering: .acquiring) - r)
    let start = r % capacity
    let n = min(count, capacity - start)
    out.update(from: storage + start, count: n)
    if n < count { (out + n).update(from: storage, count: count - n) }
    read.store(r + count, ordering: .releasing)
    return count
  }
}

final class Tap {
  private var tap: AudioObjectID = 0, device: AudioObjectID = 0
  private var proc: AudioDeviceIOProcID?
  let ring = AudioRing()
  func start(_ ids: [AudioObjectID]?) throws -> AVAudioFormat {
    let desc =
      ids.map { CATapDescription(monoMixdownOfProcesses: $0) }
      ?? CATapDescription(monoGlobalTapButExcludeProcesses: [])
    desc.isPrivate = true
    desc.muteBehavior = .unmuted
    desc.name = "即时字幕"
    try check(AudioHardwareCreateProcessTap(desc, &tap))
    var addr = address(kAudioTapPropertyFormat)
    var format = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    try check(AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &format))
    guard let audio = AVAudioFormat(streamDescription: &format), audio.channelCount == 1,
      audio.commonFormat == .pcmFormatFloat32
    else { throw Problem("无法取得单声道浮点音频") }
    let props: [String: Any] = [
      kAudioAggregateDeviceNameKey: "即时字幕",
      kAudioAggregateDeviceUIDKey: UUID().uuidString,
      kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceTapAutoStartKey: true,
      kAudioAggregateDeviceTapListKey: [
        [kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
      ],
    ]
    try check(AudioHardwareCreateAggregateDevice(props as CFDictionary, &device))
    try check(
      AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { [ring] _, input, _, _, _ in
        guard input.pointee.mNumberBuffers > 0 else { return }
        let b = input.pointee.mBuffers
        if let data = b.mData {
          ring.put(data.assumingMemoryBound(to: Float.self), Int(b.mDataByteSize) / 4)
        }
      })
    try check(AudioDeviceStart(device, proc))
    return audio
  }
  func stop() {
    if let proc {
      AudioDeviceStop(device, proc)
      AudioDeviceDestroyIOProcID(device, proc)
      self.proc = nil
    }
    if device != 0 {
      AudioHardwareDestroyAggregateDevice(device)
      device = 0
    }
    if tap != 0 {
      AudioHardwareDestroyProcessTap(tap)
      tap = 0
    }
  }
  deinit { stop() }
}
