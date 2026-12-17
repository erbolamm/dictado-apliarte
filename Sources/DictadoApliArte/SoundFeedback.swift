import AppKit

protocol SoundCuePlaying: AnyObject {
    func play(named name: String, volume: Float)
}

final class SystemSoundCuePlayer: NSObject, SoundCuePlaying, NSSoundDelegate {
    private var activeSounds: [NSSound] = []

    var activeSoundCount: Int {
        activeSounds.count
    }

    func play(named name: String, volume: Float) {
        let performPlay = { [weak self] in
            guard let self, let sound = NSSound(named: NSSound.Name(name)) else { return }
            // Copy and retain until didFinishPlaying so ARC never cuts off playback early.
            let instance = (sound.copy() as? NSSound) ?? sound
            instance.volume = volume
            instance.delegate = self
            self.activeSounds.append(instance)
            if !instance.play() {
                self.release(instance)
            }
        }
        if Thread.isMainThread {
            performPlay()
        } else {
            DispatchQueue.main.async(execute: performPlay)
        }
    }

    func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        if Thread.isMainThread {
            release(sound)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.release(sound)
            }
        }
    }

    private func release(_ sound: NSSound) {
        sound.delegate = nil
        activeSounds.removeAll { $0 === sound }
    }
}

/// Non-blocking audio feedback cues for dictation start and stop/cancel.
public final class SoundFeedback {
    public static let shared = SoundFeedback()

    static let enabledDefaultsKey = "DictadoApliArte.DictationSoundsEnabled"

    public enum Cue: Equatable {
        case startListening
        case stopListening

        public var soundName: String {
            switch self {
            case .startListening: return "Tink"
            case .stopListening: return "Pop"
            }
        }

        public var volume: Float {
            switch self {
            case .startListening: return 0.90
            case .stopListening: return 0.90
            }
        }
    }

    private let defaults: UserDefaults
    private let player: any SoundCuePlaying

    public var isEnabled: Bool {
        get {
            guard defaults.object(forKey: Self.enabledDefaultsKey) != nil else { return true }
            return defaults.bool(forKey: Self.enabledDefaultsKey)
        }
        set {
            defaults.set(newValue, forKey: Self.enabledDefaultsKey)
        }
    }

    public convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, player: SystemSoundCuePlayer())
    }

    init(defaults: UserDefaults = .standard, player: any SoundCuePlaying) {
        self.defaults = defaults
        self.player = player
    }

    public func play(_ cue: Cue) {
        guard isEnabled else { return }
        player.play(named: cue.soundName, volume: cue.volume)
    }

    public func playStart() {
        play(.startListening)
    }

    public func playStop() {
        play(.stopListening)
    }
}
