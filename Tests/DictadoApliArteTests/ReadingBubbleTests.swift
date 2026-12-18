import AppKit
import XCTest
@testable import DictadoApliArte

final class ReadingBubbleTests: XCTestCase {
    private var temporarySuites: [String] = []

    override func tearDown() {
        TestUserDefaults.cleanUp(suites: &temporarySuites)
        super.tearDown()
    }

    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "DictadoApliArteTests.ReadingBubble.\(UUID().uuidString)"
        temporarySuites.append(suite)
        return (EphemeralUserDefaults(), suite)
    }

    func testReadingBubblePanelEnforcesNonFocusStealingConfiguration() {
        let bubble = ReadingBubbleController()
        let panel = bubble.panel

        XCTAssertFalse(panel.canBecomeKey, "Reading bubble must never become key window")
        XCTAssertFalse(panel.canBecomeMain, "Reading bubble must never become main window")
        XCTAssertTrue(panel.isFloatingPanel, "Reading bubble must be a floating panel")
        XCTAssertEqual(panel.level, .floating, "Reading bubble must float at .floating level")
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel), "Reading bubble must use .nonactivatingPanel")
        XCTAssertTrue(panel.styleMask.contains(.borderless), "Reading bubble must be borderless")
        XCTAssertFalse(panel.hidesOnDeactivate, "Reading bubble must stay visible while user works in other apps")
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    }

    func testBubbleShowsUpdatesOnNavigationAndAutoClosesOnFinish() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let p1 = "Primer párrafo completo con suficiente texto para verificar que no se trunca."
        let p2 = "Segundo párrafo completo con detalles adicionales para comprobar el cambio inmediato."
        let p3 = "Tercer y último párrafo del texto copiado en el portapapeles."

        let clipboard = BubbleTestClipboardProvider(text: "\(p1)\n\n\(p2)\n\n\(p3)")
        let synthesizer = BubbleTestSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)
        let bubble = ReadingBubbleController()
        let visibleScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pillAnchor = NSRect(x: 16, y: 840, width: 236, height: 44)

        speaker.onPlaybackStateChanged = { state in
            bubble.update(playbackState: state, anchorFrame: pillAnchor, visibleScreenFrame: visibleScreen)
        }

        XCTAssertFalse(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, "")

        // Start playback -> bubble appears with full first paragraph
        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, p1)
        XCTAssertEqual(bubble.paragraphIndicatorText, "1/3")
        XCTAssertEqual(bubble.statusText, "Leyendo")
        XCTAssertFalse(bubble.isPaused)

        // Advance to next paragraph -> bubble updates immediately
        XCTAssertTrue(speaker.nextParagraph())
        XCTAssertTrue(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, p2)
        XCTAssertEqual(bubble.paragraphIndicatorText, "2/3")
        XCTAssertEqual(bubble.statusText, "Leyendo")

        // Pause -> bubble stays shown with paused status and same full paragraph
        XCTAssertTrue(speaker.togglePause())
        XCTAssertTrue(bubble.isShown)
        XCTAssertTrue(bubble.isPaused)
        XCTAssertEqual(bubble.statusText, "En pausa")
        XCTAssertEqual(bubble.displayedText, p2)

        // Rewind to previous paragraph -> bubble updates immediately and resumes
        XCTAssertTrue(speaker.previousParagraph())
        XCTAssertTrue(bubble.isShown)
        XCTAssertFalse(bubble.isPaused)
        XCTAssertEqual(bubble.statusText, "Leyendo")
        XCTAssertEqual(bubble.displayedText, p1)
        XCTAssertEqual(bubble.paragraphIndicatorText, "1/3")

        // Auto-advance through remaining paragraphs to natural completion
        synthesizer.simulateFinish()
        XCTAssertTrue(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, p2)
        XCTAssertEqual(bubble.paragraphIndicatorText, "2/3")

        synthesizer.simulateFinish()
        XCTAssertTrue(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, p3)
        XCTAssertEqual(bubble.paragraphIndicatorText, "3/3")

        // Final paragraph finishes -> bubble auto-closes cleanly
        synthesizer.simulateFinish()
        XCTAssertFalse(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, "")
        XCTAssertEqual(bubble.paragraphIndicatorText, "")
        XCTAssertEqual(bubble.statusText, "")
    }

    func testBubbleAutoClosesCleanlyOnExplicitStop() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let clipboard = BubbleTestClipboardProvider(text: "Párrafo uno\nPárrafo dos")
        let synthesizer = BubbleTestSynthesizer()
        let speaker = ClipboardSpeaker(clipboard: clipboard, synthesizer: synthesizer, defaults: defaults)
        let bubble = ReadingBubbleController()
        let visibleScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pillAnchor = NSRect(x: 16, y: 840, width: 236, height: 44)

        speaker.onPlaybackStateChanged = { state in
            bubble.update(playbackState: state, anchorFrame: pillAnchor, visibleScreenFrame: visibleScreen)
        }

        XCTAssertNil(speaker.toggle())
        XCTAssertTrue(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, "Párrafo uno")

        speaker.stop()
        XCTAssertFalse(bubble.isShown)
        XCTAssertEqual(bubble.displayedText, "")
        XCTAssertEqual(bubble.paragraphIndicatorText, "")
    }

    func testBubblePlacementPrefersAbovePillAndFallsBackBelowNearTopEdge() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let bubbleSize = NSSize(width: 360, height: 100)

        // Pill near bottom-center -> room above, so bubble sits above pill
        let lowPill = NSRect(x: 500, y: 120, width: 236, height: 44)
        let aboveFrame = ReadingBubbleController.computeBubbleFrame(
            size: bubbleSize,
            anchorFrame: lowPill,
            visibleFrame: screen
        )
        XCTAssertEqual(aboveFrame.minY, lowPill.maxY + 8)
        XCTAssertEqual(aboveFrame.minX, lowPill.minX)

        // Pill at default top-left -> no room above, so bubble sits cleanly below pill
        let topLeftPill = NSRect(x: 16, y: 840, width: 236, height: 44)
        let belowFrame = ReadingBubbleController.computeBubbleFrame(
            size: bubbleSize,
            anchorFrame: topLeftPill,
            visibleFrame: screen
        )
        XCTAssertEqual(belowFrame.maxY, topLeftPill.minY - 8)
        XCTAssertEqual(belowFrame.minX, topLeftPill.minX)

        // Pill near right edge -> bubble stays clamped inside visible screen
        let rightEdgePill = NSRect(x: 1250, y: 400, width: 236, height: 44)
        let clampedFrame = ReadingBubbleController.computeBubbleFrame(
            size: bubbleSize,
            anchorFrame: rightEdgePill,
            visibleFrame: screen
        )
        XCTAssertLessThanOrEqual(clampedFrame.maxX, screen.maxX - 12)
        XCTAssertGreaterThanOrEqual(clampedFrame.minX, screen.minX + 12)
    }

    func testFontSizeIncreaseDecreaseClampingAndLiveBubbleResize() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let bubble = ReadingBubbleController(defaults: defaults)
        let visibleScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pillAnchor = NSRect(x: 16, y: 840, width: 236, height: 44)
        let state = ClipboardSpeaker.PlaybackState(
            isSpeaking: true,
            isPaused: false,
            currentParagraphIndex: 0,
            paragraphCount: 2,
            currentParagraphText: "Este es un párrafo de prueba suficientemente largo para comprobar cómo el bocadillo crece al aumentar el tamaño de la fuente."
        )

        XCTAssertEqual(bubble.fontSize, ReadingBubbleController.defaultFontSize)
        XCTAssertEqual(bubble.decreaseFontButton.attributedTitle.string, "A-")
        XCTAssertEqual(bubble.increaseFontButton.attributedTitle.string, "A+")
        XCTAssertTrue(bubble.decreaseFontButton.isEnabled)
        XCTAssertTrue(bubble.increaseFontButton.isEnabled)

        bubble.update(playbackState: state, anchorFrame: pillAnchor, visibleScreenFrame: visibleScreen)
        let initialFrame = bubble.panel.frame

        // Increase via button click (A+)
        bubble.increaseFontButton.performClick(nil)
        XCTAssertEqual(bubble.fontSize, ReadingBubbleController.defaultFontSize + ReadingBubbleController.fontSizeStep)
        XCTAssertGreaterThan(bubble.panel.frame.width, initialFrame.width)
        XCTAssertFalse(bubble.panel.canBecomeKey)
        XCTAssertFalse(bubble.panel.canBecomeMain)

        // Increase repeatedly until max clamp (28pt)
        for _ in 0..<20 {
            bubble.increaseFontSize()
        }
        XCTAssertEqual(bubble.fontSize, ReadingBubbleController.maxFontSize)
        XCTAssertFalse(bubble.canIncreaseFontSize)
        XCTAssertFalse(bubble.increaseFontButton.isEnabled)
        XCTAssertTrue(bubble.decreaseFontButton.isEnabled)
        XCTAssertGreaterThan(bubble.panel.frame.height, initialFrame.height)

        // Decrease via button click (A-)
        bubble.decreaseFontButton.performClick(nil)
        XCTAssertEqual(bubble.fontSize, ReadingBubbleController.maxFontSize - ReadingBubbleController.fontSizeStep)
        XCTAssertTrue(bubble.increaseFontButton.isEnabled)

        // Decrease repeatedly until min clamp (13pt)
        for _ in 0..<20 {
            bubble.decreaseFontSize()
        }
        XCTAssertEqual(bubble.fontSize, ReadingBubbleController.minFontSize)
        XCTAssertFalse(bubble.canDecreaseFontSize)
        XCTAssertFalse(bubble.decreaseFontButton.isEnabled)
        XCTAssertTrue(bubble.increaseFontButton.isEnabled)
    }

    func testFontSizePersistsAcrossControllerInstancesAndClampsOutOfRangeValues() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = ReadingBubbleController(defaults: defaults)
        first.setFontSize(21)
        XCTAssertEqual(first.fontSize, 21)

        let restored = ReadingBubbleController(defaults: defaults)
        XCTAssertEqual(restored.fontSize, 21)

        // Out-of-range stored values must be safely clamped on restore
        defaults.set(99.0, forKey: ReadingBubbleController.fontSizeDefaultsKey)
        let clampedHigh = ReadingBubbleController(defaults: defaults)
        XCTAssertEqual(clampedHigh.fontSize, ReadingBubbleController.maxFontSize)

        defaults.set(5.0, forKey: ReadingBubbleController.fontSizeDefaultsKey)
        let clampedLow = ReadingBubbleController(defaults: defaults)
        XCTAssertEqual(clampedLow.fontSize, ReadingBubbleController.minFontSize)
    }
}

private final class BubbleTestClipboardProvider: ClipboardTextProvider {
    var text: String?

    init(text: String?) {
        self.text = text
    }

    func plainText() -> String? {
        text
    }
}

private final class BubbleTestSynthesizer: SpeechSynthesizing {
    var onDidFinish: (() -> Void)?
    private var paused = false

    func speak(_ text: String, language: String, rate: Float, voiceIdentifier: String?) -> Bool {
        paused = false
        return true
    }

    func pause() -> Bool {
        guard !paused else { return false }
        paused = true
        return true
    }

    func resume() -> Bool {
        guard paused else { return false }
        paused = false
        return true
    }

    func stop() {
        paused = false
    }

    func availableSpanishVoices() -> [SpeechVoiceOption] {
        []
    }

    func simulateFinish() {
        onDidFinish?()
    }
}
