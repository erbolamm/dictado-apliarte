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
    func pause() -> Bool
    func resume() -> Bool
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
        activeUtterance = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        activeUtterance = utterance
        synthesizer.speak(utterance)
        return true
    }

    func pause() -> Bool {
        guard activeUtterance != nil, synthesizer.isSpeaking, !synthesizer.isPaused else { return false }
        return synthesizer.pauseSpeaking(at: .immediate)
    }

    func resume() -> Bool {
        guard activeUtterance != nil, synthesizer.isPaused else { return false }
        return synthesizer.continueSpeaking()
    }

    func stop() {
        activeUtterance = nil
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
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

    public struct PlaybackState: Equatable {
        public let isSpeaking: Bool
        public let isPaused: Bool
        public let currentParagraphIndex: Int
        public let paragraphCount: Int
        public let currentParagraphText: String

        public init(
            isSpeaking: Bool,
            isPaused: Bool,
            currentParagraphIndex: Int,
            paragraphCount: Int,
            currentParagraphText: String = ""
        ) {
            self.isSpeaking = isSpeaking
            self.isPaused = isPaused
            self.currentParagraphIndex = currentParagraphIndex
            self.paragraphCount = paragraphCount
            self.currentParagraphText = currentParagraphText
        }

        public var canGoToPrevious: Bool {
            isSpeaking && currentParagraphIndex > 0
        }

        public var canGoToNext: Bool {
            isSpeaking && currentParagraphIndex + 1 < paragraphCount
        }

        public static let idle = PlaybackState(
            isSpeaking: false,
            isPaused: false,
            currentParagraphIndex: 0,
            paragraphCount: 0,
            currentParagraphText: ""
        )
    }

    private let clipboard: any ClipboardTextProvider
    private let synthesizer: any SpeechSynthesizing
    private let defaults: UserDefaults
    private let language: String

    public private(set) var isSpeaking = false
    public private(set) var isPaused = false
    public private(set) var paragraphs: [String] = []
    public private(set) var currentParagraphIndex = 0
    public private(set) var speed: SpeechSpeed
    public private(set) var selectedVoiceIdentifier: String?
    public var onSpeakingStateChanged: ((Bool) -> Void)?
    public var onPlaybackStateChanged: ((PlaybackState) -> Void)?
    public var onSpeedChanged: ((SpeechSpeed) -> Void)?

    public var playbackState: PlaybackState {
        guard isSpeaking else { return .idle }
        let currentText = paragraphs.indices.contains(currentParagraphIndex) ? paragraphs[currentParagraphIndex] : ""
        return PlaybackState(
            isSpeaking: true,
            isPaused: isPaused,
            currentParagraphIndex: currentParagraphIndex,
            paragraphCount: paragraphs.count,
            currentParagraphText: currentText
        )
    }

    public static func splitParagraphs(_ rawText: String) -> [String] {
        rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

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
        let parsedParagraphs = Self.splitParagraphs(rawText)
        guard let firstParagraph = parsedParagraphs.first else {
            return .emptyClipboard
        }

        guard synthesizer.speak(
            firstParagraph,
            language: language,
            rate: speed.utteranceRate,
            voiceIdentifier: selectedVoiceIdentifier
        ) else {
            return .speechUnavailable
        }

        paragraphs = parsedParagraphs
        currentParagraphIndex = 0
        isPaused = false
        isSpeaking = true
        onSpeakingStateChanged?(true)
        onPlaybackStateChanged?(playbackState)
        return nil
    }

    @discardableResult
    public func togglePause() -> Bool {
        guard isSpeaking else { return false }
        if isPaused {
            guard synthesizer.resume() else { return false }
            isPaused = false
            onPlaybackStateChanged?(playbackState)
            return true
        } else {
            guard synthesizer.pause() else { return false }
            isPaused = true
            onPlaybackStateChanged?(playbackState)
            return true
        }
    }

    @discardableResult
    public func previousParagraph() -> Bool {
        guard isSpeaking, currentParagraphIndex > 0 else { return false }
        return jumpToParagraph(at: currentParagraphIndex - 1)
    }

    @discardableResult
    public func nextParagraph() -> Bool {
        guard isSpeaking, currentParagraphIndex + 1 < paragraphs.count else { return false }
        return jumpToParagraph(at: currentParagraphIndex + 1)
    }

    public func stop() {
        guard isSpeaking else { return }
        resetPlaybackState()
        synthesizer.stop()
        notifyPlaybackEnded()
    }

    private func jumpToParagraph(at index: Int) -> Bool {
        guard paragraphs.indices.contains(index) else { return false }
        synthesizer.stop()
        guard synthesizer.speak(
            paragraphs[index],
            language: language,
            rate: speed.utteranceRate,
            voiceIdentifier: selectedVoiceIdentifier
        ) else {
            resetPlaybackState()
            notifyPlaybackEnded()
            return false
        }
        currentParagraphIndex = index
        isPaused = false
        onPlaybackStateChanged?(playbackState)
        return true
    }

    private func handleSynthesizerFinished() {
        guard isSpeaking else { return }
        let nextIndex = currentParagraphIndex + 1
        if nextIndex < paragraphs.count {
            guard synthesizer.speak(
                paragraphs[nextIndex],
                language: language,
                rate: speed.utteranceRate,
                voiceIdentifier: selectedVoiceIdentifier
            ) else {
                resetPlaybackState()
                notifyPlaybackEnded()
                return
            }
            currentParagraphIndex = nextIndex
            isPaused = false
            onPlaybackStateChanged?(playbackState)
            return
        }

        resetPlaybackState()
        notifyPlaybackEnded()
    }

    private func resetPlaybackState() {
        isSpeaking = false
        isPaused = false
        paragraphs = []
        currentParagraphIndex = 0
    }

    private func notifyPlaybackEnded() {
        onSpeakingStateChanged?(false)
        onPlaybackStateChanged?(.idle)
    }
}
