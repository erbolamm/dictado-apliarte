import AppKit
import CoreGraphics
import XCTest
@testable import DictadoApliArte

final class TextInjectorTests: XCTestCase {
    func testRestoresClipboardOnlyWhileStillOwned() throws {
        let board = InMemoryClipboard()
        board.copy("Texto previo")

        let paste = try XCTUnwrap(ClipboardPaste.write("Dictado", to: board))
        XCTAssertEqual(board.string, "Dictado")
        XCTAssertTrue(paste.restore(on: board))
        XCTAssertEqual(board.string, "Texto previo")

        let nextPaste = try XCTUnwrap(ClipboardPaste.write("Otro dictado", to: board))
        board.copy("Copia más reciente")
        XCTAssertFalse(nextPaste.restore(on: board))
        XCTAssertEqual(board.string, "Copia más reciente")
    }

    func testOverlappingPastesRestoreOriginalRepresentationsNotPriorDictation() throws {
        let board = InMemoryClipboard()
        let original = [[ClipboardRepresentation(type: .string, data: Data("Texto previo".utf8)),
                         ClipboardRepresentation(type: .rtf, data: Data("{\\rtf1 Texto previo}".utf8))]]
        XCTAssertTrue(board.writeSnapshot(original))

        let first = try XCTUnwrap(ClipboardPaste.write("Primero", to: board))
        let second = try XCTUnwrap(ClipboardPaste.write("Segundo", to: board, replacing: first))
        XCTAssertFalse(first.restore(on: board))
        XCTAssertTrue(second.restore(on: board))
        XCTAssertEqual(board.snapshot(), original)
    }

    func testRestoresEmptyClipboardWithoutLeavingDictatedText() throws {
        let board = InMemoryClipboard()
        let paste = try XCTUnwrap(ClipboardPaste.write("Dictado", to: board))
        XCTAssertTrue(paste.restore(on: board))
        XCTAssertNil(board.string)
    }

    func testCommandPasteSequenceDoesNotCarryOtherModifiers() throws {
        let events = try XCTUnwrap(TextInjector.commandPasteEvents())
        XCTAssertEqual(events.map { $0.getIntegerValueField(.keyboardEventKeycode) }, [0x37, 0x09, 0x09, 0x37])
        let eventTypes: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .flagsChanged]
        XCTAssertEqual(events.map { $0.type.rawValue }, eventTypes.map(\.rawValue))
        XCTAssertEqual(events.map(\.flags), [.maskCommand, .maskCommand, .maskCommand, []])
    }
}

/// El servicio del portapapeles de la sesión gráfica no es necesario para probar la propiedad.
private final class InMemoryClipboard: ClipboardAccess {
    private(set) var changeCount = 0
    private var contents: [[ClipboardRepresentation]] = []

    var string: String? {
        guard let data = contents.first?.first(where: { $0.type == .string })?.data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func copy(_ text: String) {
        _ = clearContents()
        _ = writeText(text)
    }

    func clearContents() -> Int {
        changeCount += 1
        contents = []
        return changeCount
    }

    func snapshot() -> [[ClipboardRepresentation]]? { contents }

    func writeText(_ text: String) -> Bool {
        writeSnapshot([[ClipboardRepresentation(type: .string, data: Data(text.utf8))]])
    }

    func writeSnapshot(_ snapshot: [[ClipboardRepresentation]]) -> Bool {
        contents = snapshot
        return true
    }
}
