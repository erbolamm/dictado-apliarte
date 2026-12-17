import AppKit

/// Persistent macOS top menu bar item (NSStatusItem) reflecting DictadoApliArte's live state.
public final class StatusBarController: NSObject, NSMenuDelegate {
    public enum VisualState: Equatable {
        case idle
        case recording
        case processing
        case speaking

        public var symbolName: String {
            switch self {
            case .idle: return "mic.fill"
            case .recording: return "waveform"
            case .processing: return "ellipsis.circle"
            case .speaking: return "speaker.wave.2.fill"
            }
        }

        public var accessibilityDescription: String {
            switch self {
            case .idle: return "Dictado ApliArte"
            case .recording: return "Dictado ApliArte grabando"
            case .processing: return "Dictado ApliArte transcribiendo"
            case .speaking: return "Dictado ApliArte leyendo portapapeles"
            }
        }

        public var toolTip: String {
            switch self {
            case .idle: return "Dictado ApliArte — Listo"
            case .recording: return "Dictado ApliArte — Escuchando…"
            case .processing: return "Dictado ApliArte — Transcribiendo…"
            case .speaking: return "Dictado ApliArte — Leyendo portapapeles…"
            }
        }

        public static func resolve(isRecording: Bool, isProcessing: Bool, isSpeaking: Bool) -> VisualState {
            if isRecording { return .recording }
            if isProcessing { return .processing }
            if isSpeaking { return .speaking }
            return .idle
        }
    }

    private let statusItem: NSStatusItem
    private let menu = NSMenu(title: "Dictado ApliArte")
    private let menuProvider: () -> NSMenu
    public private(set) var currentState: VisualState = .idle

    public init(statusBar: NSStatusBar = .system, menuProvider: @escaping () -> NSMenu) {
        self.statusItem = statusBar.statusItem(withLength: NSStatusItem.variableLength)
        self.menuProvider = menuProvider
        super.init()

        self.statusItem.isVisible = true
        self.menu.delegate = self
        self.statusItem.menu = self.menu
        applyVisualState(.idle)
    }

    public func updateState(isRecording: Bool, isProcessing: Bool, isSpeaking: Bool) {
        let next = VisualState.resolve(isRecording: isRecording, isProcessing: isProcessing, isSpeaking: isSpeaking)
        guard next != currentState else { return }
        applyVisualState(next)
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let fresh = menuProvider()
        for item in fresh.items {
            fresh.removeItem(item)
            menu.addItem(item)
        }
    }

    private func applyVisualState(_ state: VisualState) {
        currentState = state
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: state.symbolName, accessibilityDescription: state.accessibilityDescription)
        image?.isTemplate = true
        button.image = image
        button.toolTip = state.toolTip
        button.setAccessibilityLabel(state.accessibilityDescription)
    }
}
