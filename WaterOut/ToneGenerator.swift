import AVFAudio
import Combine
import Foundation
import UIKit

private final class ToneState: @unchecked Sendable {
    private let lock = NSLock()
    private var settings = ToneSettings()
    private var renderer = ToneRenderer()

    func update(_ value: ToneSettings) { lock.lock(); settings = value; lock.unlock() }
    func reset() { lock.lock(); renderer.reset(); lock.unlock() }

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, rate: Double) {
        lock.lock()
        let current = settings
        var local = renderer
        lock.unlock()
        for frame in 0..<frames {
            let sample = local.next(current, rate: rate)
            left[frame] = sample.0
            right?[frame] = sample.1
        }
        lock.lock(); renderer = local; lock.unlock()
    }
}

@MainActor
final class ToneGenerator: ObservableObject {
    static let favoritesKey = "gen.favorites"
    static let cautionKey = "gen.cautionAcknowledged"
    static let maxFavorites = 30

    @Published var settings = ToneSettings() { didSet { state.update(settings.normalized) } }
    @Published private(set) var playing = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var favorites: [ToneFavorite] = []
    @Published var problem: String?

    private let state = ToneState()
    private var engine: AVAudioEngine?
    private var ticker: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    var cautionAcknowledged: Bool {
        get { UserDefaults.standard.bool(forKey: Self.cautionKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.cautionKey) }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.favoritesKey),
           let saved = try? JSONDecoder().decode([ToneFavorite].self, from: data) {
            favorites = saved
        }
        if Launch.arguments.contains("-tone-reset") {
            favorites = []
            UserDefaults.standard.removeObject(forKey: Self.cautionKey)
        }
        state.update(settings)
        for name in [UIApplication.willResignActiveNotification, AVAudioSession.interruptionNotification,
                     AVAudioSession.routeChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if name == AVAudioSession.routeChangeNotification,
                       note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt != AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                        return
                    }
                    self?.stop()
                }
            })
        }
    }

    func start() {
        guard !playing else { return }
        problem = nil
        state.update(settings.normalized)
        state.reset()
        elapsed = 0
        if !Launch.testing {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [])
                try session.setActive(true)
                let engine = AVAudioEngine()
                let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate > 0
                    ? engine.outputNode.outputFormat(forBus: 0).sampleRate : 44_100
                guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { throw CocoaError(.featureUnsupported) }
                let state = self.state
                let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
                    let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
                    guard let left = buffers.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                    let right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
                    state.render(frames: Int(frameCount), left: left, right: right, rate: rate)
                    return noErr
                }
                engine.attach(source)
                engine.connect(source, to: engine.mainMixerNode, format: format)
                engine.prepare()
                try engine.start()
                self.engine = engine
            } catch {
                problem = "audio.failed"
                return
            }
        }
        playing = true
        let clock = ContinuousClock()
        let begin = clock.now
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled, self.playing else { return }
                let time = begin.duration(to: clock.now).components
                self.elapsed = Double(time.seconds) + Double(time.attoseconds) / 1e18
                if self.settings.timerSeconds > 0 && self.elapsed >= Double(self.settings.timerSeconds) { self.stop() }
            }
        }
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        engine?.stop()
        engine = nil
        if playing && !Launch.testing {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        playing = false
    }

    var currentFrequency: Double { playing ? settings.normalized.frequency(at: elapsed) : settings.normalized.frequency }

    func nudge(_ delta: Double) { settings.frequency = ToneSettings.clamp(settings.frequency + delta) }

    @discardableResult
    func saveFavorite(name: String? = nil) -> Bool {
        let s = settings.normalized
        guard !favorites.contains(where: { $0.settings == s }) else { return false }
        if favorites.count >= Self.maxFavorites { favorites.removeLast() }
        favorites.insert(ToneFavorite(name: name ?? (s.waveform.title + " " + ToneCode.label(s)), settings: s), at: 0)
        persist()
        return true
    }

    func load(_ favorite: ToneFavorite) {
        let wasPlaying = playing
        stop()
        settings = favorite.settings.normalized
        if wasPlaying { start() }
    }

    func remove(_ favorite: ToneFavorite) {
        favorites.removeAll { $0.id == favorite.id }
        persist()
    }

    @discardableResult
    func importCode(_ text: String) -> Bool {
        guard let favorite = ToneCode.decode(text) else { problem = "gen.pasteFailed"; return false }
        if !favorites.contains(where: { $0.settings == favorite.settings }) {
            if favorites.count >= Self.maxFavorites { favorites.removeLast() }
            favorites.insert(favorite, at: 0)
            persist()
        }
        load(favorite)
        problem = nil
        return true
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(data, forKey: Self.favoritesKey) }
    }
}
