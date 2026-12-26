import SwiftUI
import AVFoundation

/// Records classic BBM Voice Notes (`.m4a` AAC) using AVAudioRecorder.
@MainActor
public final class VoiceNoteRecorder: ObservableObject {
    @Published public var isRecording = false
    @Published public var elapsedSeconds: Double = 0
    @Published public var meterLevel: Float = 0

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var currentURL: URL?

    public func start() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("bbm-voice-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        guard let rec = try? AVAudioRecorder(url: tmp, settings: settings) else { return }
        rec.isMeteringEnabled = true
        rec.record()
        recorder = rec
        currentURL = tmp
        isRecording = true
        elapsedSeconds = 0

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let r = self.recorder else { return }
                r.updateMeters()
                self.elapsedSeconds = r.currentTime
                let power = max(-50.0, r.averagePower(forChannel: 0))
                self.meterLevel = (power + 50.0) / 50.0
            }
        }
    }

    public func stop() -> (url: URL, duration: Double)? {
        timer?.invalidate()
        timer = nil
        guard let rec = recorder, let url = currentURL else { return nil }
        let dur = max(0.5, rec.currentTime)
        rec.stop()
        recorder = nil
        isRecording = false
        return (url, dur)
    }

    public func cancel() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        if let url = currentURL {
            try? FileManager.default.removeItem(at: url)
        }
        recorder = nil
        currentURL = nil
        isRecording = false
    }
}

/// Interactive Voice Note playback bubble with waveform bars and speed toggle (1x / 1.5x / 2x).
public struct VoiceNoteBubbleView: View {
    public let attachment: MessageAttachment?
    public let fallbackText: String

    @State private var isPlaying = false
    @State private var speed: Float = 1.0
    @State private var player: AVAudioPlayer?

    private let bars: [CGFloat] = [0.3, 0.7, 0.5, 0.9, 0.4, 0.85, 0.65, 1.0, 0.55, 0.75, 0.35, 0.8, 0.6, 0.45, 0.7, 0.5, 0.3]

    public var body: some View {
        HStack(spacing: 10) {
            Button {
                togglePlayback()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(BB10Theme.electricBlue)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 2.5) {
                ForEach(Array(bars.enumerated()), id: \.offset) { idx, height in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(isPlaying && idx % 2 == 0 ? BB10Theme.electricBlue : Color.white.opacity(0.65))
                        .frame(width: 3, height: 6 + height * 16)
                }
            }

            VStack(alignment: .trailing, spacing: 2) {
                Button {
                    speed = speed == 1.0 ? 1.5 : (speed == 1.5 ? 2.0 : 1.0)
                    player?.rate = speed
                } label: {
                    Text(speed == 1.0 ? "1x" : (speed == 1.5 ? "1.5x" : "2x"))
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(BB10Theme.electricBlue)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.black.opacity(0.28))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Text(durationLabel)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
        .padding(.vertical, 2)
    }

    private var durationLabel: String {
        let secs = Int((attachment?.durationSeconds ?? 4).rounded())
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }

    private func togglePlayback() {
        if isPlaying {
            player?.stop()
            isPlaying = false
            return
        }
        guard let path = attachment?.localPath else {
            // Simulate quick visual toggle when previewing metadata-only voice note.
            isPlaying = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { isPlaying = false }
            return
        }
        let url = URL(fileURLWithPath: path)
        if let p = try? AVAudioPlayer(contentsOf: url) {
            p.enableRate = true
            p.rate = speed
            p.play()
            player = p
            isPlaying = true
            DispatchQueue.main.asyncAfter(deadline: .now() + (p.duration / Double(speed))) {
                isPlaying = false
            }
        }
    }
}
