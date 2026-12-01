import AVFoundation
import SwiftUI

/// A muted video that starts over when it ends.
struct LoopingVideo: NSViewRepresentable {
    let url: URL
    /// Seconds into the video at which it starts the first time.
    let start: Double

    func makeNSView(context: Context) -> PlayerView {
        let view = PlayerView(url: url)
        view.play(from: start)
        return view
    }

    func updateNSView(_ view: PlayerView, context: Context) {}

    static func dismantleNSView(_ view: PlayerView, coordinator: ()) {
        view.stop()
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

        func play(from seconds: Double) {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            player.play()
        }

        func stop() {
            player.pause()
        }
    }
}
