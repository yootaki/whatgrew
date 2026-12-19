import AVFoundation
import AppKit

@MainActor final class Feedback {
  private weak var button: NSStatusBarButton?
  private var player: AVAudioPlayer?
  private var motion: Task<Void, Never>?
  private let drive = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "WhatGrew")
  private let filled = NSImage(
    systemSymbolName: "internaldrive.fill", accessibilityDescription: "WhatGrew")

  func attach(_ button: NSStatusBarButton) {
    self.button = button
    button.setAccessibilityLabel("WhatGrew")
    button.image = drive
  }

  func weight(_ bytes: Int64) {
    button?.toolTip = "WhatGrew · 整理対象 " + gb(bytes)
  }

  func stop() {
    motion?.cancel()
    motion = nil
    player?.stop()
    player = nil
    button?.image = drive
  }

  func play(_ beat: Beat, haptics: Bool, sound: Bool) {
    stop()
    if sound {
      player = try? AVAudioPlayer(
        data: Self.chime(level: beat.level, count: beat.count, undo: beat.undo))
      player?.play()
    }
    if haptics {
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    guard let button, let filled, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      return
    }
    button.image = filled
    motion = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(240))
      guard !Task.isCancelled else { return }
      self?.button?.image = self?.drive
    }
  }

  // 余韻を重ねた二音。まとめて移動したときだけ、薄い倍音を足す。
  nonisolated static func chime(level: Int, count: Int, undo: Bool) -> Data {
    let rate = 24_000
    let gap = rate * 75 / 1000
    let tail = 180 + 10 * min(4, max(0, level)) + (count > 1 ? 30 : 0)
    var samples = [Double](repeating: 0, count: gap + rate * tail / 1000)
    let notes = undo ? [659.25, 493.88] : [493.88, 659.25]
    for (note, frequency) in notes.enumerated() {
      let start = note * gap
      let decay = note == 0 ? 32.0 : 4800.0 / Double(tail)
      for index in start..<samples.count {
        let time = Double(index - start) / Double(rate)
        let phase = 2 * Double.pi * frequency * time
        let attack = 1 - exp(-340 * time)
        let fade = min(1, Double(samples.count - index) / 360)
        let tone = sin(phase) + (count > 1 ? 0.1 * sin(2 * phase) : 0)
        samples[index] += 0.12 * attack * exp(-decay * time) * fade * tone
      }
    }
    var wav = Data()
    func write<T: FixedWidthInteger>(_ n: T) {
      withUnsafeBytes(of: n.littleEndian) { wav.append(contentsOf: $0) }
    }
    wav.append(contentsOf: "RIFF".utf8)
    write(UInt32(36 + samples.count * 2))
    wav.append(contentsOf: "WAVEfmt ".utf8)
    write(UInt32(16))
    write(UInt16(1))
    write(UInt16(1))
    write(UInt32(rate))
    write(UInt32(rate * 2))
    write(UInt16(2))
    write(UInt16(16))
    wav.append(contentsOf: "data".utf8)
    write(UInt32(samples.count * 2))
    for value in samples { write(Int16(clamping: Int(value * 32767))) }
    return wav
  }
}
