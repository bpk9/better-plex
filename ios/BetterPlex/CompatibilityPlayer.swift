import MobileVLCKit
import SwiftUI

/// Local playback for originals that AVFoundation cannot decode.
@MainActor final class CompatibilityPlayer: NSObject, ObservableObject, @preconcurrency VLCMediaPlayerDelegate {
    let surface = UIView()
    private let engine = VLCMediaPlayer()
    @Published private(set) var elapsed = 0
    @Published private(set) var length = 0
    @Published private(set) var playing = false
    @Published private(set) var didFinish = false

    var onCheckpoint: ((Int, Int, String) -> Void)?
    var onResume: ((Int) -> Void)?
    var onEnd: ((Int) -> Void)?
    var onFailure: (() -> Void)?
    private var resumeOffset: Int
    private var lastReport = Date.distantPast
    private var receivedTime = false

    init(url: URL, offset: Int) {
        resumeOffset = offset
        super.init()
        surface.backgroundColor = .black
        engine.drawable = surface
        engine.media = VLCMedia(url: url)
        engine.delegate = self
    }

    func play() { engine.play() }

    func togglePlayback() {
        if playing {
            engine.pause()
        } else {
            if didFinish {
                didFinish = false
                receivedTime = false
                elapsed = 0
                engine.stop()
            }
            play()
        }
    }

    func seek(to value: Int) {
        guard engine.isSeekable, length > 0 else { return }
        elapsed = max(0, min(value, length - 1))
        engine.time = VLCTime(int: Int32(clamping: elapsed))
    }

    func checkpoint(_ state: String? = nil) {
        guard receivedTime, !didFinish, length > 0 else { return }
        lastReport = Date()
        onCheckpoint?(elapsed, length, state ?? (playing ? "playing" : "paused"))
    }

    func mediaPlayerTimeChanged(_ notification: Notification) {
        guard !didFinish else { return }
        length = max(length, Int(engine.media?.length.intValue ?? 0))
        guard length > 0 else { return }
        if resumeOffset > 0 {
            guard engine.isSeekable else { return }
            let offset = resumeOffset
            resumeOffset = 0
            if offset < length - 1000 {
                seek(to: offset)
                onResume?(offset)
                return
            }
        }
        elapsed = max(0, min(length, Int(engine.time.intValue)))
        receivedTime = true
        if Date().timeIntervalSince(lastReport) >= 10 { checkpoint() }
    }

    func mediaPlayerStateChanged(_ notification: Notification) {
        switch engine.state {
        case .playing:
            playing = true
            checkpoint()
        case .paused:
            playing = false
            checkpoint()
        case .ended:
            guard !didFinish else { return }
            playing = false
            guard receivedTime, length > 0 else { onFailure?(); return }
            didFinish = true
            elapsed = length
            onEnd?(length)
        case .error:
            onFailure?()
        default:
            break
        }
    }

    func close() {
        engine.delegate = nil
        engine.stop()
        engine.drawable = nil
    }
}

private struct VideoSurface: UIViewRepresentable {
    let surface: UIView
    func makeUIView(context: Context) -> UIView { surface }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct CompatibilityVideoView: View {
    @ObservedObject var player: CompatibilityPlayer
    @State private var scrubPosition: Double?

    var body: some View {
        VStack {
            VideoSurface(surface: player.surface)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button {
                    player.togglePlayback()
                } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.playing ? "Pause" : "Play")
                Text(playbackTime(Int(scrubPosition ?? Double(player.elapsed))))
                Slider(value: Binding(
                    get: { scrubPosition ?? Double(player.elapsed) },
                    set: { scrubPosition = $0 }
                ), in: 0...Double(max(1, player.length)), onEditingChanged: { editing in
                    if !editing, let position = scrubPosition {
                        player.seek(to: Int(position))
                        scrubPosition = nil
                    }
                })
                .disabled(player.length == 0 || player.didFinish)
                .accessibilityLabel("Playback position")
                Text(playbackTime(player.length))
            }
            .monospacedDigit().font(.caption).padding(.horizontal)
        }
    }
}
