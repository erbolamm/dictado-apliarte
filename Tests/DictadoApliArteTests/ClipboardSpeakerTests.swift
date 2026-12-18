import AppKit
import AVFoundation
import XCTest
@testable import DictadoApliArte

final class ClipboardSpeakerTests: XCTestCase {
    private var temporarySuites: [String] = []

    override func tearDown() {
        TestUserDefaults.cleanUp(suites: &temporarySuites)
        super.tearDown()
    }

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "DictadoApliArteTests.ClipboardSpeaker.\(UUID().uuidString)"
        temporarySuites.append(suite)
        return (EphemeralUserDefaults(), suite)
    }

    func testReadsPlainTextFromPasteboardWithoutMutatingOrClearingIt() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("Hola desde el portapapeles", forType: .string)
        let initialChangeCount = pasteboard.changeCount

        let provider = PasteboardClipboardTextProvider(pasteboard: pasteboard)
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: provider, synthesizer: synthesizer, defaults: defaults)

        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(speaker.isSpeaking)
        XCTAssertEqual(synthesizer.spokenItems.count, 1)
        XCTAssertEqual(synthesizer.spokenItems.first?.text, "Hola desde el portapapeles")
        XCTAssertEqual(synthesizer.spokenItems.first?.language, "es-ES")
        XCTAssertEqual(synthesizer.spokenItems.first?.rate, ClipboardSpeaker.SpeechSpeed.normal.utteranceRate)
        XCTAssertNil(synthesizer.spokenItems.first?.voiceIdentifier)
        XCTAssertEqual(pasteboard.changeCount, initialChangeCount, "Reading clipboard must never mutate changeCount")
        XCTAssertEqual(pasteboard.string(forType: .string), "Hola desde el portapapeles")
    }

    func testToggleSpeaksTrimmedTextInSpanishAndStopsOnSecondTap() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "  Texto de prueba para leer. \n")
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        var stateChanges: [Bool] = []
        speaker.onSpeakingStateChanged = { stateChanges.append($0) }

        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(speaker.isSpeaking)
        XCTAssertEqual(synthesizer.spokenItems.count, 1)
        XCTAssertEqual(synthesizer.spokenItems[0].text, "Texto de prueba para leer.")
        XCTAssertEqual(synthesizer.spokenItems[0].language, "es-ES")

        XCTAssertNil(speaker.toggle())
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertEqual(synthesizer.stopCount, 1)
        XCTAssertEqual(stateChanges, [true, false])
    }

    func testHandlesEmptyWhitespaceAndNonTextClipboardGracefully() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        let pngChangeCount = pasteboard.changeCount

        let synthesizer = FakeSpeechSynthesizer()
        let nonTextSpeaker = ClipboardSpeaker(
            clipboard: PasteboardClipboardTextProvider(pasteboard: pasteboard),
            synthesizer: synthesizer,
            defaults: defaults
        )
        XCTAssertEqual(nonTextSpeaker.toggle(), .emptyClipboard)
        XCTAssertFalse(nonTextSpeaker.isSpeaking)
        XCTAssertEqual(pasteboard.changeCount, pngChangeCount)
        XCTAssertEqual(synthesizer.spokenItems.count, 0)

        let whitespaceSpeaker = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "   \n\t  "),
            synthesizer: synthesizer,
            defaults: defaults
        )
        XCTAssertEqual(whitespaceSpeaker.toggle(), .emptyClipboard)
        XCTAssertFalse(whitespaceSpeaker.isSpeaking)
        XCTAssertEqual(synthesizer.spokenItems.count, 0)

        let nilSpeaker = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: nil),
            synthesizer: synthesizer,
            defaults: defaults
        )
        XCTAssertEqual(nilSpeaker.toggle(), .emptyClipboard)
        XCTAssertFalse(nilSpeaker.isSpeaking)
        XCTAssertEqual(synthesizer.spokenItems.count, 0)
    }

    func testNaturalSpeechCompletionResetsSpeakingState() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "Lectura breve")
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        var stateChanges: [Bool] = []
        speaker.onSpeakingStateChanged = { stateChanges.append($0) }

        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(speaker.isSpeaking)

        synthesizer.simulateFinish()
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertEqual(stateChanges, [true, false])
    }

    func testExplicitStopImmediatelyHaltsPlaybackAndIsIdempotent() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "Interrumpir al dictar")
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        var stateChanges: [Bool] = []
        speaker.onSpeakingStateChanged = { stateChanges.append($0) }

        speaker.stop()
        XCTAssertEqual(synthesizer.stopCount, 0)
        XCTAssertTrue(stateChanges.isEmpty)

        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(speaker.isSpeaking)

        speaker.stop()
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertEqual(synthesizer.stopCount, 1)
        XCTAssertEqual(stateChanges, [true, false])

        speaker.stop()
        XCTAssertEqual(synthesizer.stopCount, 1)
        XCTAssertEqual(stateChanges, [true, false])
    }

    func testSynthesizerFailureReturnsSpeechUnavailableWithoutStickingInSpeakingState() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "Hola")
        let synthesizer = FakeSpeechSynthesizer()
        synthesizer.shouldSucceed = false
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        XCTAssertEqual(speaker.toggle(), .speechUnavailable)
        XCTAssertFalse(speaker.isSpeaking)
    }

    func testDoesNotAutoReadWhenClipboardChanges() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "Primer texto")
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        clipboard.text = "Segundo texto copiado"
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertEqual(synthesizer.spokenItems.count, 0)
    }

    func testSpeedCyclesThroughOneTwoThreeAndBackToOneWithDistinctRates() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let speaker = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "Velocidad"),
            synthesizer: FakeSpeechSynthesizer(),
            defaults: defaults
        )

        var observed: [ClipboardSpeaker.SpeechSpeed] = []
        speaker.onSpeedChanged = { observed.append($0) }

        XCTAssertEqual(speaker.speed, .normal)
        XCTAssertEqual(speaker.speed.label, "1")

        XCTAssertEqual(speaker.cycleSpeed(), .fast)
        XCTAssertEqual(speaker.speed.label, "2")

        XCTAssertEqual(speaker.cycleSpeed(), .veryFast)
        XCTAssertEqual(speaker.speed.label, "3")

        XCTAssertEqual(speaker.cycleSpeed(), .normal)
        XCTAssertEqual(speaker.speed.label, "1")
        XCTAssertEqual(observed, [.fast, .veryFast, .normal])

        let rate1 = ClipboardSpeaker.SpeechSpeed.normal.utteranceRate
        let rate2 = ClipboardSpeaker.SpeechSpeed.fast.utteranceRate
        let rate3 = ClipboardSpeaker.SpeechSpeed.veryFast.utteranceRate
        XCTAssertGreaterThanOrEqual(rate1, AVSpeechUtteranceMinimumSpeechRate)
        XCTAssertLessThan(rate1, rate2)
        XCTAssertLessThan(rate2, rate3)
        XCTAssertLessThanOrEqual(rate3, AVSpeechUtteranceMaximumSpeechRate)
    }

    func testSpeedPersistsAcrossInstancesAndIsAppliedToSynthesizer() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "Prueba"),
            synthesizer: FakeSpeechSynthesizer(),
            defaults: defaults
        )
        XCTAssertEqual(first.cycleSpeed(), .fast)
        XCTAssertEqual(first.cycleSpeed(), .veryFast)

        let synthesizer = FakeSpeechSynthesizer()
        let restored = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "Velocidad persistida"),
            synthesizer: synthesizer,
            defaults: defaults
        )
        XCTAssertEqual(restored.speed, .veryFast)
        XCTAssertNil(restored.toggle())
        XCTAssertEqual(synthesizer.spokenItems.first?.rate, ClipboardSpeaker.SpeechSpeed.veryFast.utteranceRate)
    }

    func testVoiceSelectionPersistsAcrossInstancesAndSupportsAutomaticReset() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let voiceID = "com.apple.voice.compact.es-ES.Monica"
        let first = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "Hola"),
            synthesizer: FakeSpeechSynthesizer(),
            defaults: defaults
        )
        XCTAssertNil(first.selectedVoiceIdentifier)

        first.setVoiceIdentifier(voiceID)
        XCTAssertEqual(first.selectedVoiceIdentifier, voiceID)

        let synthesizer = FakeSpeechSynthesizer()
        let restored = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "Hola con voz elegida"),
            synthesizer: synthesizer,
            defaults: defaults
        )
        XCTAssertEqual(restored.selectedVoiceIdentifier, voiceID)
        XCTAssertNil(restored.toggle())
        XCTAssertEqual(synthesizer.spokenItems.first?.voiceIdentifier, voiceID)

        restored.stop()
        restored.setVoiceIdentifier(nil)
        XCTAssertNil(restored.selectedVoiceIdentifier)

        let resetInstance = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: "Automática"),
            synthesizer: FakeSpeechSynthesizer(),
            defaults: defaults
        )
        XCTAssertNil(resetInstance.selectedVoiceIdentifier)
    }

    func testAvailableSpanishVoicesListsOptionsFromSynthesizerAndSystemFilter() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let synthesizer = FakeSpeechSynthesizer()
        synthesizer.voices = [
            SpeechVoiceOption(identifier: "com.apple.voice.es-ES.Monica", name: "Mónica", language: "es-ES"),
            SpeechVoiceOption(identifier: "com.apple.voice.es-MX.Paulina", name: "Paulina", language: "es-MX")
        ]
        let speaker = ClipboardSpeaker(
            clipboard: FakeClipboardProvider(text: nil),
            synthesizer: synthesizer,
            defaults: defaults
        )

        XCTAssertEqual(speaker.availableSpanishVoices().count, 2)
        XCTAssertEqual(speaker.availableSpanishVoices()[0].displayTitle, "Mónica (es-ES)")

        let systemSpanish = SystemSpeechSynthesizer.spanishVoices(from: AVSpeechSynthesisVoice.speechVoices())
        XCTAssertTrue(systemSpanish.allSatisfy { $0.language.lowercased().hasPrefix("es") })
    }

    func testSplitsClipboardIntoNonEmptyParagraphsAndAutoAdvancesToCompletion() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let raw = "  Primer párrafo.\r\n\r\n   \nSegundo párrafo.\nTercer párrafo.  "
        XCTAssertEqual(
            ClipboardSpeaker.splitParagraphs(raw),
            ["Primer párrafo.", "Segundo párrafo.", "Tercer párrafo."]
        )

        let clipboard = FakeClipboardProvider(text: raw)
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        var playbackHistory: [ClipboardSpeaker.PlaybackState] = []
        speaker.onPlaybackStateChanged = { playbackHistory.append($0) }

        XCTAssertNil(speaker.toggle())
        XCTAssertEqual(speaker.currentParagraphIndex, 0)
        XCTAssertEqual(speaker.paragraphs.count, 3)
        XCTAssertFalse(speaker.playbackState.canGoToPrevious)
        XCTAssertTrue(speaker.playbackState.canGoToNext)
        XCTAssertEqual(synthesizer.spokenItems.map(\.text), ["Primer párrafo."])

        synthesizer.simulateFinish()
        XCTAssertEqual(speaker.currentParagraphIndex, 1)
        XCTAssertTrue(speaker.playbackState.canGoToPrevious)
        XCTAssertTrue(speaker.playbackState.canGoToNext)
        XCTAssertEqual(synthesizer.spokenItems.map(\.text), ["Primer párrafo.", "Segundo párrafo."])

        synthesizer.simulateFinish()
        XCTAssertEqual(speaker.currentParagraphIndex, 2)
        XCTAssertTrue(speaker.playbackState.canGoToPrevious)
        XCTAssertFalse(speaker.playbackState.canGoToNext)
        XCTAssertEqual(synthesizer.spokenItems.map(\.text), ["Primer párrafo.", "Segundo párrafo.", "Tercer párrafo."])

        synthesizer.simulateFinish()
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertFalse(speaker.isPaused)
        XCTAssertTrue(speaker.paragraphs.isEmpty)
        XCTAssertEqual(speaker.playbackState, .idle)
        XCTAssertEqual(playbackHistory.last, .idle)
    }

    func testPauseAndResumeTogglePlaybackStateReliably() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "Uno\nDos")
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        XCTAssertFalse(speaker.togglePause())

        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(speaker.isSpeaking)
        XCTAssertFalse(speaker.isPaused)

        XCTAssertTrue(speaker.togglePause())
        XCTAssertTrue(speaker.isSpeaking)
        XCTAssertTrue(speaker.isPaused)
        XCTAssertEqual(synthesizer.pauseCount, 1)

        XCTAssertTrue(speaker.togglePause())
        XCTAssertTrue(speaker.isSpeaking)
        XCTAssertFalse(speaker.isPaused)
        XCTAssertEqual(synthesizer.resumeCount, 1)

        XCTAssertTrue(speaker.togglePause())
        XCTAssertTrue(speaker.isPaused)

        speaker.stop()
        XCTAssertFalse(speaker.isSpeaking)
        XCTAssertFalse(speaker.isPaused)
        XCTAssertEqual(synthesizer.stopCount, 1)
        XCTAssertEqual(speaker.playbackState, .idle)
    }

    func testPreviousAndNextParagraphNavigationAndBounds() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = FakeClipboardProvider(text: "P1\n\nP2\n\nP3")
        let synthesizer = FakeSpeechSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)

        XCTAssertNil(speaker.toggle())
        XCTAssertFalse(speaker.previousParagraph())
        XCTAssertEqual(speaker.currentParagraphIndex, 0)

        XCTAssertTrue(speaker.nextParagraph())
        XCTAssertEqual(speaker.currentParagraphIndex, 1)
        XCTAssertEqual(synthesizer.spokenItems.last?.text, "P2")

        XCTAssertTrue(speaker.togglePause())
        XCTAssertTrue(speaker.isPaused)

        XCTAssertTrue(speaker.nextParagraph())
        XCTAssertEqual(speaker.currentParagraphIndex, 2)
        XCTAssertFalse(speaker.isPaused)
        XCTAssertEqual(synthesizer.spokenItems.last?.text, "P3")

        XCTAssertFalse(speaker.nextParagraph())
        XCTAssertEqual(speaker.currentParagraphIndex, 2)

        XCTAssertTrue(speaker.previousParagraph())
        XCTAssertEqual(speaker.currentParagraphIndex, 1)
        XCTAssertEqual(synthesizer.spokenItems.last?.text, "P2")
    }

    func testPillViewControllerExpandsPlaybackControlsWhileSpeakingAndCleansUpOnStop() {
        let controller = PillViewController()
        controller.loadView()

        let stack = controller.view.subviews.compactMap { $0 as? NSStackView }.first
        XCTAssertNotNil(stack)

        let idleViews = stack?.arrangedSubviews.filter { !$0.isHidden } ?? []
        XCTAssertEqual(idleViews.count, 5, "Idle pill must show [dot, mic, speaker, speed, gear]")

        controller.setPlaybackState(
            ClipboardSpeaker.PlaybackState(isSpeaking: true, isPaused: false, currentParagraphIndex: 0, paragraphCount: 3)
        )
        let playingViews = stack?.arrangedSubviews.filter { !$0.isHidden } ?? []
        XCTAssertEqual(playingViews.count, 8, "Speaking pill must show [dot, mic, prev, pause/resume, next, stop, speed, gear]")

        let buttons = playingViews.compactMap { $0 as? NSButton }
        let prevButton = buttons.first { $0.toolTip?.hasPrefix("Párrafo anterior") == true }
        let pauseButton = buttons.first { $0.toolTip == "Pausar lectura" }
        let nextButton = buttons.first { $0.toolTip?.hasPrefix("Párrafo siguiente") == true }
        let stopButton = buttons.first { $0.toolTip == "Detener lectura en voz alta" }
        XCTAssertNotNil(prevButton)
        XCTAssertNotNil(pauseButton)
        XCTAssertNotNil(nextButton)
        XCTAssertNotNil(stopButton)
        XCTAssertEqual(prevButton?.isEnabled, false)
        XCTAssertEqual(nextButton?.isEnabled, true)

        controller.setPlaybackState(
            ClipboardSpeaker.PlaybackState(isSpeaking: true, isPaused: true, currentParagraphIndex: 1, paragraphCount: 3)
        )
        XCTAssertEqual(prevButton?.isEnabled, true)
        XCTAssertEqual(nextButton?.isEnabled, true)
        XCTAssertEqual(pauseButton?.toolTip, "Reanudar lectura")

        controller.setPlaybackState(.idle)
        let restoredIdleViews = stack?.arrangedSubviews.filter { !$0.isHidden } ?? []
        XCTAssertEqual(restoredIdleViews.count, 5, "Stopping reading must restore compact 5-item idle pill")
    }
}

private final class FakeClipboardProvider: ClipboardTextProvider {
    var text: String?

    init(text: String?) {
        self.text = text
    }

    func plainText() -> String? {
        text
    }
}

private final class FakeSpeechSynthesizer: SpeechSynthesizing {
    struct SpokenItem {
        let text: String
        let language: String
        let rate: Float
        let voiceIdentifier: String?
    }

    var onDidFinish: (() -> Void)?
    var shouldSucceed = true
    var shouldPauseSucceed = true
    var shouldResumeSucceed = true
    var voices: [SpeechVoiceOption] = []
    private(set) var spokenItems: [SpokenItem] = []
    private(set) var pauseCount = 0
    private(set) var resumeCount = 0
    private(set) var stopCount = 0
    private(set) var isPaused = false

    func speak(_ text: String, language: String, rate: Float, voiceIdentifier: String?) -> Bool {
        guard shouldSucceed else { return false }
        isPaused = false
        spokenItems.append(SpokenItem(text: text, language: language, rate: rate, voiceIdentifier: voiceIdentifier))
        return true
    }

    func pause() -> Bool {
        guard shouldPauseSucceed, !isPaused else { return false }
        isPaused = true
        pauseCount += 1
        return true
    }

    func resume() -> Bool {
        guard shouldResumeSucceed, isPaused else { return false }
        isPaused = false
        resumeCount += 1
        return true
    }

    func stop() {
        isPaused = false
        stopCount += 1
    }

    func availableSpanishVoices() -> [SpeechVoiceOption] {
        voices
    }

    func simulateFinish() {
        onDidFinish?()
    }
}
