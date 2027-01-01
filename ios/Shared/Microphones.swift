import AVFoundation

/// A microphone someone picked. It is remembered while it is not connected.
struct Microphone: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let isBuiltIn: Bool
}

/// The microphones iOS offers right now.
@MainActor
final class Microphones: ObservableObject {
    static let shared = Microphones()

    @Published private(set) var available: [Microphone] = []
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in Microphones.shared.refresh() }
        }
    }

    func refresh() {
        Task {
            var found = await Self.find()
            // Right after launch iOS can answer with nothing.
            for _ in 0..<10 where found.isEmpty {
                try? await Task.sleep(for: .milliseconds(300))
                found = await Self.find()
            }
            if found != available { available = found }
        }
    }

    /// The ones to show, with the chosen one even when it is away.
    func choices(including chosen: Microphone?) -> [Microphone] {
        guard let chosen, !available.contains(where: { $0.id == chosen.id }) else { return available }
        return available + [chosen]
    }

    func isConnected(_ microphone: Microphone) -> Bool { available.contains { $0.id == microphone.id } }

    private nonisolated static func find() async -> [Microphone] {
        await withCheckedContinuation { done in
            TinyASRWebEngine.audioQueue.async {
                let session = AVAudioSession.sharedInstance()
                // Inputs are only listed for a category that records. Setting one
                // does not open a microphone or interrupt other sound.
                if session.category != .playAndRecord { try? session.setCategory(.playAndRecord, options: [.mixWithOthers, .allowBluetoothHFP]) }
                done.resume(returning: (session.availableInputs ?? []).map(Microphone.init))
            }
        }
    }
}

extension Microphone {
    init(_ port: AVAudioSessionPortDescription) {
        self.init(id: port.uid, name: port.portName, isBuiltIn: port.portType == .builtInMic)
    }
}
