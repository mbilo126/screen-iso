import AVFoundation
import SwiftUI

/// A still frame of a saver, which plays only while the pointer is over it.
struct SaverPreview: View {
    let url: URL?
    let posterTime: Double
    let plays: Bool
    /// Too small for the sentence: a missing preview shows a symbol instead.
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var poster: CGImage?
    @State private var failed = false

    var body: some View {
        Color.black
            .overlay {
                if let poster {
                    Image(decorative: poster, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else if url == nil || failed {
                    if compact {
                        Image(systemName: "photo")
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.5))
                            .help(Labels.saverPreviewMissing)
                    } else {
                        Text(Labels.saverPreviewMissing)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .overlay {
                if let url, plays, !reduceMotion {
                    LoopingVideo(url: url, start: posterTime)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: url) { await loadPoster() }
    }

    private func loadPoster() async {
        guard let url else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        do {
            poster = try await generator.image(at: CMTime(seconds: posterTime, preferredTimescale: 600)).image
            failed = false
        } catch is CancellationError {
            return
        } catch {
            AppLog.app.error("saver_poster_failed error=\(error.localizedDescription, privacy: .public)")
            failed = true
        }
    }
}
