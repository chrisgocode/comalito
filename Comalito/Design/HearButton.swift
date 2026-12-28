import AVFoundation
import ComalitoKit
import SwiftUI

/// Plays recordings. One at a time, everywhere.
@Observable final class Player {
    private(set) var playing: URL?
    private(set) var startedAt: TimeInterval = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var end: Task<Void, Never>?

    func isPlaying(_ url: URL, from time: TimeInterval) -> Bool { playing == url && startedAt == time }

    /// Plays from `time`, for `length` seconds or to the end. Tapping the same one again stops it.
    func toggle(_ url: URL, from time: TimeInterval = 0, for length: TimeInterval? = nil) {
        let wasPlaying = isPlaying(url, from: time)
        stop()
        guard !wasPlaying else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.currentTime = time
            player.play()
            self.player = player
            playing = url
            startedAt = time
            let duration = min(length ?? .infinity, player.duration - time)
            end = Task {
                try? await Task.sleep(for: .seconds(duration))
                if !Task.isCancelled { stop() }
            }
        } catch {
            stop()
        }
    }

    func stop() {
        end?.cancel()
        player?.stop()
        player = nil
        guard playing != nil else { return }
        playing = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// A play button with its words and time. The whole row is the target.
struct HearButton: View {
    var text: String
    var time: TimeInterval
    var url: URL
    /// Plays just this moment when set, or the whole recording.
    var moment: TimeInterval?

    @Environment(Player.self) private var player

    var body: some View {
        let start = moment.map { max(0, $0 - 0.5) } ?? 0
        let isPlaying = player.isPlaying(url, from: start)
        Button {
            player.toggle(url, from: start, for: moment == nil ? nil : 7)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.onAction)
                    .frame(width: 44, height: 44)
                    .background(Color.action, in: .circle)
                Text("\(text)  \(Text(time.clock).foregroundStyle(Color.secondaryInk))")
                    .type(.supporting)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(Color.ink)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPlaying ? Text("Stop") : Text(text))
        .accessibilityValue(Text(Duration.seconds(time.rounded()).formatted(.units(width: .wide))))
    }
}

extension TimeInterval {
    /// "4:12", or "1:04:12".
    var clock: String {
        let duration = Duration.seconds(rounded())
        return duration.formatted(.time(pattern: self >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}
