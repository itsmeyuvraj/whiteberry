import Foundation
import AVFoundation
import AppKit

/// Synthesizes classic BBM-inspired acoustic tones procedurally (zero missing audio asset files)
/// and triggers macOS Force Touch haptic feedback for `PING!!!` alerts.
@MainActor
public final class SoundEffects {
    public static let shared = SoundEffects()
    public var enabled: Bool = true

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var isConfigured = false

    private init() {
        configureEngine()
    }

    private func configureEngine() {
        guard !isConfigured else { return }
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
        isConfigured = true
    }

    /// Classic bright ascending two-note BBM incoming message pop.
    public func playMessageReceived() {
        guard enabled else { return }
        playTones([(880, 0.06, 0.20), (1174.66, 0.09, 0.22)])
    }

    /// Subtle soft pop for outgoing message send.
    public func playMessageSent() {
        guard enabled else { return }
        playTones([(620, 0.045, 0.10)])
    }

    /// Unmistakable double-buzz BBM `PING!!!` alert + Force Touch haptic buzz.
    public func playPingAlert() {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        playTones([
            (1046.5, 0.075, 0.32),
            (0.0, 0.045, 0.0),
            (1318.5, 0.085, 0.34),
            (0.0, 0.045, 0.0),
            (1568.0, 0.14, 0.36)
        ])
    }

    /// Short click/pop when a timed message finishes self-destructing.
    public func playTimedExpired() {
        guard enabled else { return }
        playTones([(420, 0.05, 0.12), (240, 0.07, 0.08)])
    }

    private func playTones(_ notes: [(freq: Double, duration: Double, amp: Double)]) {
        if !engine.isRunning {
            try? engine.start()
        }
        let sampleRate = 44_100.0
        let totalSamples = notes.reduce(0) { $0 + Int($1.duration * sampleRate) }
        guard totalSamples > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalSamples)),
              let channel = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(totalSamples)

        var cursor = 0
        for note in notes {
            let count = Int(note.duration * sampleRate)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                let envelope = sin(.pi * Double(i) / Double(max(1, count)))
                let sample = note.freq > 0 ? sin(2.0 * .pi * note.freq * t) * note.amp * envelope : 0.0
                channel[cursor + i] = Float(sample)
            }
            cursor += count
        }

        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        player.play()
    }
}
