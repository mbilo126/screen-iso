import AVFoundation
import SwiftUI

/// A muted video that starts over when it ends.
struct LoopingVideo: NSViewRepresentable {
    let url: URL
    /// False keeps the first frame, for who asked macOS to reduce motion.
    let plays: Bool

    func makeNSView(context: Context) -> PlayerView {
        PlayerView(url: url)
    }

    func updateNSView(_ view: PlayerView, context: Context) {
        view.setPlaying(plays)
    }

    static func dismantleNSView(_ view: PlayerView, coordinator: ()) {
        view.setPlaying(false)
    }

    final class PlayerView: NSView {
        private let player = AVQueuePlayer()
        private let playerLayer = AVPlayerLayer()
        private let looper: AVPlayerLooper

        init(url: URL) {
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            super.init(frame: .zero)
            player.isMuted = true
            // By default a playing video keeps the display awake: that is only for the activities the user switched on.
            player.preventsDisplaySleepDuringVideoPlayback = false
            playerLayer.player = player
            playerLayer.videoGravity = .resizeAspectFill
            layer = playerLayer
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        func setPlaying(_ playing: Bool) {
            if playing {
                player.play()
            } else {
                player.pause()
            }
        }
    }
}
