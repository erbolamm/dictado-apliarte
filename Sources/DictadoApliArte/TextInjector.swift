import AppKit
import CoreGraphics
import OSLog

/// Pega en la aplicación activa sin cambiar su foco ni reescribir todo el campo.
public final class TextInjector {
    public static let shared = TextInjector()
    private static let logger = Logger(subsystem: "com.apliarte.dictado", category: "injector")
    private var pendingPaste: ClipboardPaste?

    private init() {}

    func inject(text: String, into targetPID: pid_t, onFailure: @escaping () -> Void) {
        guard !text.isEmpty else { return }
        let board = NSPasteboard.general
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard frontPID == targetPID else {
            Self.logger.error("Text injection aborted: frontmost PID \(frontPID ?? -1) != target PID \(targetPID)")
            onFailure()
            return
        }
        guard let events = Self.commandPasteEvents() else {
            Self.logger.error("Text injection failed: unable to create Command+V CGEvent sequence (check Accessibility permission)")
            onFailure()
            return
        }
        guard let paste = ClipboardPaste.write(text, to: board, replacing: pendingPaste) else {
            Self.logger.error("Text injection failed: unable to snapshot/write NSPasteboard")
            onFailure()
            return
        }
        pendingPaste = paste

        // Deja que se complete la pulsación que detuvo el dictado.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [self] in
            guard pendingPaste === paste else { return }
            guard paste.owns(board), NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else {
                Self.logger.error("Text injection aborted before paste: clipboard ownership or frontmost PID changed")
                finish(paste, on: board)
                onFailure()
                return
            }
            events.forEach { $0.post(tap: .cgSessionEventTap) }

            // Algunas aplicaciones leen el portapapeles después de procesar el atajo.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [self] in finish(paste, on: board) }
        }
    }

    private func finish(_ paste: ClipboardPaste, on board: NSPasteboard) {
        guard pendingPaste === paste else { return }
        paste.restore(on: board)
        pendingPaste = nil
    }

    static func commandPasteEvents() -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return nil }
        let sequence: [(CGKeyCode, Bool, CGEventFlags)] = [
            (0x37, true, .maskCommand),
            (0x09, true, .maskCommand),
            (0x09, false, .maskCommand),
            (0x37, false, [])
        ]
        let events = sequence.compactMap { key, down, flags -> CGEvent? in
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { return nil }
            event.flags = flags
            return event
        }
        return events.count == sequence.count ? events : nil
    }
}

struct ClipboardRepresentation: Equatable {
    let type: NSPasteboard.PasteboardType
    let data: Data
}

protocol ClipboardAccess {
    var changeCount: Int { get }
    func clearContents() -> Int
    func snapshot() -> [[ClipboardRepresentation]]?
    func writeText(_ text: String) -> Bool
    func writeSnapshot(_ snapshot: [[ClipboardRepresentation]]) -> Bool
}

extension NSPasteboard: ClipboardAccess {
    func snapshot() -> [[ClipboardRepresentation]]? {
        var items: [[ClipboardRepresentation]] = []
        for item in pasteboardItems ?? [] {
            var representations: [ClipboardRepresentation] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { return nil }
                representations.append(ClipboardRepresentation(type: type, data: data))
            }
            items.append(representations)
        }
        return items
    }

    func writeText(_ text: String) -> Bool { setString(text, forType: .string) }

    func writeSnapshot(_ snapshot: [[ClipboardRepresentation]]) -> Bool {
        let items: [NSPasteboardItem] = snapshot.map { representations in
            let item = NSPasteboardItem()
            for representation in representations {
                item.setData(representation.data, forType: representation.type)
            }
            return item
        }
        return writeObjects(items)
    }
}

/// Los pegados consecutivos conservan la misma copia inicial si no cambió el propietario.
final class ClipboardPaste {
    private let changeCount: Int
    private let previousItems: [[ClipboardRepresentation]]

    private init(changeCount: Int, previousItems: [[ClipboardRepresentation]]) {
        self.changeCount = changeCount
        self.previousItems = previousItems
    }

    static func write(_ text: String, to pasteboard: ClipboardAccess, replacing pending: ClipboardPaste? = nil) -> ClipboardPaste? {
        let before = pasteboard.changeCount
        let saved: [[ClipboardRepresentation]]
        if let pending, pending.changeCount == before {
            saved = pending.previousItems
        } else {
            guard let snapshot = pasteboard.snapshot() else { return nil }
            saved = snapshot
        }

        guard pasteboard.changeCount == before else { return nil }
        let paste = Self(changeCount: pasteboard.clearContents(), previousItems: saved)
        guard paste.owns(pasteboard) else { return nil }
        guard pasteboard.writeText(text) else {
            paste.restore(on: pasteboard)
            return nil
        }
        return paste.owns(pasteboard) ? paste : nil
    }

    func owns(_ pasteboard: ClipboardAccess) -> Bool { pasteboard.changeCount == changeCount }

    @discardableResult
    func restore(on pasteboard: ClipboardAccess) -> Bool {
        guard owns(pasteboard) else { return false }
        let ownedCount = pasteboard.clearContents()
        guard pasteboard.changeCount == ownedCount else { return false }
        return previousItems.isEmpty || pasteboard.writeSnapshot(previousItems)
    }
}
