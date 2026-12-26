import Foundation
import Combine

/// Listens to macOS Apple Music and Spotify playback notifications to power classic BBM
/// "Show What I'm Listening To" status broadcasts.
@MainActor
public final class NowPlayingMonitor: ObservableObject {
    @Published public private(set) var currentTrack: String = ""
    @Published public var isEnabled: Bool = false {
        didSet {
            if isEnabled {
                start()
            } else {
                stop()
                currentTrack = ""
            }
        }
    }

    private var observers: [NSObjectProtocol] = []

    public init() {}

    public func start() {
        guard observers.isEmpty else { return }
        let dnc = DistributedNotificationCenter.default()

        let musicObs = dnc.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let state = info?["Player State"] as? String ?? ""
            guard state == "Playing" else {
                Task { @MainActor in self?.currentTrack = "" }
                return
            }
            let title = info?["Name"] as? String ?? ""
            let artist = info?["Artist"] as? String ?? ""
            let formatted = [title, artist].filter { !$0.isEmpty }.joined(separator: " — ")
            Task { @MainActor in self?.currentTrack = formatted }
        }

        let spotifyObs = dnc.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let state = info?["Player State"] as? String ?? ""
            guard state == "Playing" else {
                Task { @MainActor in self?.currentTrack = "" }
                return
            }
            let title = info?["Name"] as? String ?? ""
            let artist = info?["Artist"] as? String ?? ""
            let formatted = [title, artist].filter { !$0.isEmpty }.joined(separator: " — ")
            Task { @MainActor in self?.currentTrack = formatted }
        }

        observers = [musicObs, spotifyObs]
    }

    public func stop() {
        let dnc = DistributedNotificationCenter.default()
        for obs in observers {
            dnc.removeObserver(obs)
        }
        observers.removeAll()
    }

    deinit {
        let dnc = DistributedNotificationCenter.default()
        for obs in observers {
            dnc.removeObserver(obs)
        }
    }
}
