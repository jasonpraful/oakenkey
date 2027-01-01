import AVKit
import SwiftUI

/// Explains saving copies from all apps, asks for a yes, and then leads to the
/// one iOS setting it needs. The short film keeps playing over Settings.
struct PasteGuideView: View {
    let history: ClipboardHistory

    @Environment(\.dismiss) private var dismiss
    @StateObject private var film = GuideFilm()
    @Environment(\.scenePhase) private var scenePhase
    @State private var isOpening = false
    @State private var wentToSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    GuideFilmView(film: film)
                        .aspectRatio(GuideFilm.aspectRatio, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityLabel("Film: in Settings, tap Paste from Other Apps, then tap Allow.")

                    Text("When the keyboard opens, Oakenkey will read the text you last copied in any app and save it on this device. That can include private text. Nothing is uploaded.")

                    VStack(alignment: .leading, spacing: 10) {
                        step(1, "Tap **Paste from Other Apps**.")
                        step(2, "Tap **Allow**. With Ask, iOS checks with you each time.")
                    }

                    Text("iOS may ask about pasting first. Tap Allow Paste. If Settings opens on its main page, go to Apps, then Oakenkey. If the setting is missing, copy some text in another app and try again.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: agree) {
                    Text(history.scope == .everything ? "Open Settings" : "Turn On and Open Settings")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isOpening)
                .padding(20)
                .background(.bar)
            }
            .navigationTitle("Save from All Apps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear { film.play() }
        .onDisappear { film.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, wentToSettings { dismiss() }
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)").font(.headline).foregroundStyle(.tint)
            Text(text)
        }
    }

    private func agree() {
        isOpening = true
        history.scope = .everything
        Task {
            // iOS only lists the setting for an app that has tried to paste.
            _ = await Task.detached { UIPasteboard.general.string }.value
            await film.float()
            if let url = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(url) }
            wentToSettings = true
            isOpening = false
        }
    }
}

@MainActor
final class GuideFilm: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    static let aspectRatio: CGFloat = 4 / 3

    let layer = AVPlayerLayer()
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var floating: AVPictureInPictureController?

    override init() {
        super.init()
        guard let url = Bundle.main.url(forResource: "paste-guide", withExtension: "mp4") else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        layer.player = player
        if AVPictureInPictureController.isPictureInPictureSupported() {
            floating = AVPictureInPictureController(playerLayer: layer)
            floating?.canStartPictureInPictureAutomaticallyFromInline = true
        }
    }

    func play() {
        // Picture in Picture needs this, but the film is silent. Leave music alone.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
    }

    /// Starts the small window and waits for it, but never for long.
    func float() async {
        guard let floating, floating.isPictureInPicturePossible else { return }
        floating.startPictureInPicture()
        for _ in 0..<15 where !floating.isPictureInPictureActive { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func stop() {
        floating?.stopPictureInPicture()
        player.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct GuideFilmView: UIViewRepresentable {
    let film: GuideFilm

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.layer.addSublayer(film.layer)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {}

    final class LayerView: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.sublayers?.forEach { $0.frame = bounds }
        }
    }
}
