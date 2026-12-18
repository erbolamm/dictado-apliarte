import AppKit
import XCTest
@testable import DictadoApliArte

final class ShortcutInteractionTests: XCTestCase {
    private var temporarySuites: [String] = []

    override func tearDown() {
        TestUserDefaults.cleanUp(suites: &temporarySuites)
        super.tearDown()
    }
    func testFreshDefaultIsDoubleCommandAndSavedChoiceIsPreserved() throws {
        try withDefaults { defaults in
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { 0 })
            XCTAssertEqual(manager.activeShortcut, .doubleTapCommand)
            XCTAssertEqual(manager.activeShortcut.displayName, "2× ⌘ Cmd")
            manager.setShortcut(.holdControlSpace)
            let reloaded = ShortcutManager(defaults: defaults, monitorEvents: false, now: { 0 })
            XCTAssertEqual(reloaded.activeShortcut, .holdControlSpace)
        }
    }

    func testDoubleTapStartsAndOnlyFreshKeyAfterDebounceStops() throws {
        try withDefaults { defaults in
            var time: TimeInterval = 10
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
            var started = 0
            var stopped = 0
            var cancelled = 0
            manager.onShortcutTriggered = { [weak manager] in
                started += 1
                manager?.dictationRecordingChanged(true)
            }
            manager.onStopToggleRecording = { stopped += 1 }
            manager.onCancelRequested = { cancelled += 1 }

            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)
            time = 10.1
            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            XCTAssertEqual(started, 1)

            time = 10.2
            try send(.keyDown, key: 0, to: manager)
            time = 10.5
            try send(.flagsChanged, key: 55, to: manager)
            try send(.keyUp, key: 0, to: manager)
            try send(.keyDown, key: 0, repeated: true, to: manager)
            XCTAssertEqual(stopped, 0)

            try send(.keyDown, key: 11, to: manager)
            try send(.keyDown, key: 0, to: manager)
            XCTAssertEqual(stopped, 1)
            XCTAssertEqual(cancelled, 0)
        }
    }

    func testEscapeCancelsDuringDebounceWithoutTranscribing() throws {
        try withDefaults { defaults in
            var time: TimeInterval = 10
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
            var stopped = 0
            var cancelled = 0
            manager.onStopToggleRecording = { stopped += 1 }
            manager.onCancelRequested = { cancelled += 1 }

            manager.dictationRecordingChanged(true)
            try send(.keyDown, key: 53, repeated: true, to: manager)
            XCTAssertEqual(cancelled, 0)
            try send(.keyDown, key: 53, to: manager)
            time += 1
            try send(.keyDown, key: 0, to: manager)
            XCTAssertEqual(cancelled, 1)
            XCTAssertEqual(stopped, 0)
        }
    }

    func testFreshModifierPressAfterDebounceStopsWithoutPrintingACharacter() throws {
        try withDefaults { defaults in
            var time: TimeInterval = 10
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
            var stopped = 0
            manager.onStopToggleRecording = { stopped += 1 }

            manager.dictationRecordingChanged(true)
            time += 0.3
            try send(.flagsChanged, key: 56, flags: .shift, to: manager)
            try send(.flagsChanged, key: 56, to: manager)
            XCTAssertEqual(stopped, 1)
        }
    }

    func testOptionalHoldModeStillStopsOnRelease() throws {
        try withDefaults { defaults in
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { 10 })
            manager.setShortcut(.holdControlSpace)
            var heldStops = 0
            var toggleStops = 0
            manager.onStartPushToTalk = { [weak manager] in manager?.dictationRecordingChanged(true) }
            manager.onStopPushToTalk = { heldStops += 1 }
            manager.onStopToggleRecording = { toggleStops += 1 }
            try send(.keyDown, key: 49, flags: .control, to: manager)
            XCTAssertTrue(manager.isPushToTalkActive)
            try send(.keyDown, key: 49, flags: .control, repeated: true, to: manager)
            try send(.keyUp, key: 49, flags: .control, to: manager)
            XCTAssertFalse(manager.isPushToTalkActive)
            XCTAssertEqual(heldStops, 1)
            XCTAssertEqual(toggleStops, 0)
        }
    }

    func testTripleTapUpgradesToClipboardReadAcrossAllModifierDoubleTapShortcuts() throws {
        let cases: [(ShortcutConfig, UInt16, NSEvent.ModifierFlags)] = [
            (.doubleTapCommand, 55, .command),
            (.doubleTapControl, 59, .control),
            (.doubleTapOption, 58, .option)
        ]

        for (shortcut, keyCode, flag) in cases {
            try withDefaults { defaults in
                var time: TimeInterval = 10
                let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
                manager.setShortcut(shortcut)

                var started = 0
                var cancelled = 0
                var stopped = 0
                var readClipboard = 0

                manager.onShortcutTriggered = { [weak manager] in
                    started += 1
                    manager?.dictationRecordingChanged(true)
                }
                manager.onCancelRequested = { [weak manager] in
                    cancelled += 1
                    manager?.dictationRecordingChanged(false)
                }
                manager.onStopToggleRecording = { stopped += 1 }
                manager.onReadClipboardTriggered = { readClipboard += 1 }

                try send(.flagsChanged, key: keyCode, flags: flag, to: manager)
                try send(.flagsChanged, key: keyCode, to: manager)

                time = 10.12
                try send(.flagsChanged, key: keyCode, flags: flag, to: manager)
                XCTAssertEqual(started, 1, "Double tap must start dictation immediately for \(shortcut.displayName)")
                XCTAssertEqual(readClipboard, 0)
                try send(.flagsChanged, key: keyCode, to: manager)

                time = 10.26
                try send(.flagsChanged, key: keyCode, flags: flag, to: manager)
                try send(.flagsChanged, key: keyCode, to: manager)

                XCTAssertEqual(cancelled, 1, "Third tap must cancel just-started dictation for \(shortcut.displayName)")
                XCTAssertEqual(readClipboard, 1, "Third tap must trigger clipboard read for \(shortcut.displayName)")
                XCTAssertEqual(stopped, 0)
            }
        }
    }

    func testDelayedThirdTapAfterWindowStopsDictationInsteadOfReadingClipboard() throws {
        try withDefaults { defaults in
            var time: TimeInterval = 10
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
            var started = 0
            var stopped = 0
            var cancelled = 0
            var readClipboard = 0

            manager.onShortcutTriggered = { [weak manager] in
                started += 1
                manager?.dictationRecordingChanged(true)
            }
            manager.onStopToggleRecording = { stopped += 1 }
            manager.onCancelRequested = { cancelled += 1 }
            manager.onReadClipboardTriggered = { readClipboard += 1 }

            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)
            time = 10.10
            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)
            XCTAssertEqual(started, 1)

            time = 10.65
            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)

            XCTAssertEqual(stopped, 1)
            XCTAssertEqual(cancelled, 0)
            XCTAssertEqual(readClipboard, 0)
        }
    }

    func testInterveningKeyBreaksTripleTapSequence() throws {
        try withDefaults { defaults in
            var time: TimeInterval = 10
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
            var started = 0
            var cancelled = 0
            var readClipboard = 0

            manager.onShortcutTriggered = { [weak manager] in
                started += 1
                manager?.dictationRecordingChanged(true)
            }
            manager.onCancelRequested = { cancelled += 1 }
            manager.onReadClipboardTriggered = { readClipboard += 1 }

            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)
            time = 10.10
            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)
            XCTAssertEqual(started, 1)

            time = 10.18
            try send(.keyDown, key: 0, to: manager)
            time = 10.24
            try send(.flagsChanged, key: 55, flags: .command, to: manager)
            try send(.flagsChanged, key: 55, to: manager)

            XCTAssertEqual(cancelled, 0)
            XCTAssertEqual(readClipboard, 0)
        }
    }

    func testHoldControlSpaceDoesNotTriggerTripleTapClipboardRead() throws {
        try withDefaults { defaults in
            var time: TimeInterval = 10
            let manager = ShortcutManager(defaults: defaults, monitorEvents: false, now: { time })
            manager.setShortcut(.holdControlSpace)

            var started = 0
            var readClipboard = 0
            manager.onShortcutTriggered = { started += 1 }
            manager.onReadClipboardTriggered = { readClipboard += 1 }

            for offset in [0.0, 0.1, 0.2] {
                time = 10 + offset
                try send(.flagsChanged, key: 55, flags: .command, to: manager)
                try send(.flagsChanged, key: 55, to: manager)
            }

            XCTAssertEqual(started, 0)
            XCTAssertEqual(readClipboard, 0)
        }
    }

    private func send(_ type: NSEvent.EventType, key: UInt16, flags: NSEvent.ModifierFlags = [],
                      repeated: Bool = false, to manager: ShortcutManager) throws {
        let event: NSEvent?
        if type == .flagsChanged {
            let cgEvent = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true))
            cgEvent.type = .flagsChanged
            cgEvent.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
            event = NSEvent(cgEvent: cgEvent)
        } else {
            event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                    windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                    isARepeat: repeated, keyCode: key)
        }
        manager.handleKeyEvent(try XCTUnwrap(event))
    }

    private func withDefaults(_ run: (UserDefaults) throws -> Void) throws {
        let defaults = try TestUserDefaults.makeSuite(prefix: "DictadoApliArteTests.ShortcutInteraction", tracking: &temporarySuites)
        try run(defaults)
    }
}
