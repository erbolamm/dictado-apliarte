import AppKit
import AVFoundation

protocol ClipboardTextProvider {
    func plainText() -> String?
}

struct PasteboardClipboardTextProvider: ClipboardTextProvider {
    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    func plainText() -> String? {
        // Read-only access: never modifies or clears NSPasteboard.general.
        pasteboard.string(forType: .string)
    }
}

public struct SpeechVoiceOption: Equatable {
    public let identifier: String
    public let name: String
    public let language: String

    public var displayTitle: String {
        "\(name) (\(language))"
    }
}

protocol SpeechSynthesizing: AnyObject {
    var onDidFinish: (() -> Void)? { get set }
    func speak(_ text: String, language: String, rate: Float, voiceIdentifier: String?) -> Bool
    func stop()
    func availableSpanishVoices() -> [SpeechVoiceOption]
}

final class SystemSpeechSynthesizer: NSObject, SpeechSynthesizing, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    private var activeUtterance: AVSpeechUtterance?
    var onDidFinish: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, language: String, rate: Float, voiceIdentifier: String?) -> Bool {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = rate
        utterance.voice = Self.resolveVoice(identifier: voiceIdentifier, language: language)
        activeUtterance = utterance
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    func availableSpanishVoices() -> [SpeechVoiceOption] {
        Self.spanishVoices(from: AVSpeechSynthesisVoice.speechVoices())
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        handleCompletion(for: utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        handleCompletion(for: utterance)
    }

    private func handleCompletion(for utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeUtterance === utterance else { return }
            self.activeUtterance = nil
            self.onDidFinish?()
        }
    }

    static func spanishVoices(from voices: [AVSpeechSynthesisVoice]) -> [SpeechVoiceOption] {
        voices
            .filter { $0.language.lowercased().hasPrefix("es") }
            .map { SpeechVoiceOption(identifier: $0.identifier, name: $0.name, language: $0.language) }
            .sorted { lhs, rhs in
                let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return lhs.language.localizedCaseInsensitiveCompare(rhs.language) == .orderedAscending
            }
    }

    private static func resolveVoice(identifier: String?, language: String) -> AVSpeechSynthesisVoice? {
        if let identifier, !identifier.isEmpty,
           let selected = AVSpeechSynthesisVoice(identifier: identifier) {
            return selected
        }
        if let exact = AVSpeechSynthesisVoice(language: language) {
            return exact
        }
        let prefix = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? "es"
        return AVSpeechSynthesisVoice.speechVoices().first {
            $0.language.lowercased().hasPrefix(prefix)
        }
    }
}

/// On-demand clipboard read-aloud controller. Never observes or mutates the clipboard automatically.
public final class ClipboardSpeaker {
    public static let shared = ClipboardSpeaker()

    static let speedDefaultsKey = "DictadoApliArte.SpeechSpeed"
    static let voiceDefaultsKey = "DictadoApliArte.SpeechVoiceIdentifier"

    public enum SpeechSpeed: Int, CaseIterable, Equatable {
        case normal = 1
        case fast = 2
        case veryFast = 3

        public var label: String {
            String(rawValue)
        }

        public var next: SpeechSpeed {
            switch self {
            case .normal: return .fast
            case .fast: return .veryFast
            case .veryFast: return .normal
            }
        }

        /// Three clearly distinct natural Spanish speech speeds on AVSpeechUtterance's rate scale.
        public var utteranceRate: Float {
            switch self {
            case .normal: return AVSpeechUtteranceDefaultSpeechRate
            case .fast: return 0.58
            case .veryFast: return 0.66
            }
        }

        public var descriptionText: String {
            switch self {
            case .normal: return "Normal"
            case .fast: return "Rápida"
            case .veryFast: return "Muy rápida"
            }
        }
    }

    public enum Notice: Equatable {
        case emptyClipboard
        case speechUnavailable

        public var title: String {
            switch self {
            case .emptyClipboard: return "Sin texto"
            case .speechUnavailable: return "Error al leer"
            }
        }

        public var message: String {
            switch self {
            case .emptyClipboard:
                return "No hay texto plano en el portapapeles."
            case .speechUnavailable:
                return "No se pudo iniciar la lectura en voz alta."
            }
        }
    }

    private let clipboard: any ClipboardTextProvider
    private let synthesizer: any SpeechSynthesizing
    private let defaults: UserDefaults
    private let language: String

    public private(set) var isSpeaking = false
    public private(set) var speed: SpeechSpeed
    public private(set) var selectedVoiceIdentifier: String?
    public var onSpeakingStateChanged: ((Bool) -> Void)?
    public var onSpeedChanged: ((SpeechSpeed) -> Void)?

    public convenience init(language: String = "es-ES", defaults: UserDefaults = .standard) {
        self.init(
            clipboard: PasteboardClipboardTextProvider(),
            synthesizer: SystemSpeechSynthesizer(),
            language: language,
            defaults: defaults
        )
    }

    init(
        clipboard: any ClipboardTextProvider,
        synthesizer: any SpeechSynthesizing,
        language: String = "es-ES",
        defaults: UserDefaults = .standard
    ) {
        self.clipboard = clipboard
        self.synthesizer = synthesizer
        self.defaults = defaults
        self.language = language
        self.speed = SpeechSpeed(rawValue: defaults.integer(forKey: Self.speedDefaultsKey)) ?? .normal
        let storedVoice = defaults.string(forKey: Self.voiceDefaultsKey)
        self.selectedVoiceIdentifier = (storedVoice?.isEmpty == false) ? storedVoice : nil
        self.synthesizer.onDidFinish = { [weak self] in
            self?.handleSynthesizerFinished()
        }
    }

    @discardableResult
    public func cycleSpeed() -> SpeechSpeed {
        setSpeed(speed.next)
        return speed
    }

    public func setSpeed(_ newSpeed: SpeechSpeed) {
        speed = newSpeed
        defaults.set(newSpeed.rawValue, forKey: Self.speedDefaultsKey)
        onSpeedChanged?(newSpeed)
    }

    public func setVoiceIdentifier(_ identifier: String?) {
        let normalized = (identifier?.isEmpty == false) ? identifier : nil
        selectedVoiceIdentifier = normalized
        if let normalized {
            defaults.set(normalized, forKey: Self.voiceDefaultsKey)
        } else {
            defaults.removeObject(forKey: Self.voiceDefaultsKey)
        }
    }

    public func availableSpanishVoices() -> [SpeechVoiceOption] {
        synthesizer.availableSpanishVoices()
    }

    @discardableResult
    public func toggle() -> Notice? {
        if isSpeaking {
            stop()
            return nil
        }

        guard let rawText = clipboard.plainText() else {
            return .emptyClipboard
        }
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .emptyClipboard
        }

        guard synthesizer.speak(
            text,
            language: language,
            rate: speed.utteranceRate,
            voiceIdentifier: selectedVoiceIdentifier
        ) else {
            return .speechUnavailable
        }
        isSpeaking = true
        onSpeakingStateChanged?(true)
        return nil
    }

    public func stop() {
        guard isSpeaking else { return }
        isSpeaking = false
        synthesizer.stop()
        onSpeakingStateChanged?(false)
    }

    private func handleSynthesizerFinished() {
        guard isSpeaking else { return }
        isSpeaking = false
        onSpeakingStateChanged?(false)
    }
}
