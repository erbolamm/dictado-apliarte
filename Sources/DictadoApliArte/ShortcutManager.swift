import AppKit

/// Definición y persistencia de combinaciones de teclas para activar el dictado.
public enum ShortcutConfig: Codable, Equatable {
    case holdControlSpace
    case doubleTapControl
    case doubleTapOption
    case doubleTapCommand
    case keyCombination(keyCode: UInt16, modifierFlags: UInt, name: String)

    public var displayName: String {
        switch self {
        case .holdControlSpace:
            return "⌃ Espacio"
        case .doubleTapControl:
            return "2× Ctrl Izq"
        case .doubleTapOption:
            return "2× ⌥ Opt"
        case .doubleTapCommand:
            return "2× ⌘ Cmd"
        case .keyCombination(_, _, let name):
            return name
        }
    }

    public var isPushToTalk: Bool {
        switch self {
        case .holdControlSpace:
            return true
        default:
            return false
        }
    }
}

/// Gestor de atajos globales y captura interactiva de teclado.
public final class ShortcutManager {
    public static let shared = ShortcutManager()

    public private(set) var activeShortcut: ShortcutConfig
    public var onStartPushToTalk: (() -> Void)?
    public var onStopPushToTalk: (() -> Void)?
    public var onShortcutTriggered: (() -> Void)?
    public var onReadClipboardTriggered: (() -> Void)?
    public var onStopToggleRecording: (() -> Void)?
    public var onRecordingStateChanged: ((Bool) -> Void)?
    public var onCancelRequested: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    public private(set) var isRecording = false
    public private(set) var isPushToTalkActive = false

    private var lastModifierPress: (key: UInt16, time: TimeInterval)?
    private var pendingTripleTap: (key: UInt16, time: TimeInterval)?
    private var pressedModifierKeys = Set<UInt16>()
    private var toggleStartedAt: TimeInterval?
    private let doubleTapThreshold: TimeInterval = 0.40
    private let tripleTapThreshold: TimeInterval = 0.40
    private let startDebounce: TimeInterval = 0.25
    private let defaults: UserDefaults
    private let now: () -> TimeInterval
    private let userDefaultsKey = "DictadoApliArte.ShortcutConfig"

    public convenience init() {
        self.init(defaults: .standard, monitorEvents: true, now: { ProcessInfo.processInfo.systemUptime })
    }

    init(defaults: UserDefaults, monitorEvents: Bool, now: @escaping () -> TimeInterval) {
        self.defaults = defaults
        self.now = now
        if let data = defaults.data(forKey: userDefaultsKey),
           let saved = try? JSONDecoder().decode(ShortcutConfig.self, from: data) {
            activeShortcut = saved
        } else {
            activeShortcut = .doubleTapCommand
        }
        if monitorEvents { startMonitoring() }
    }

    func dictationRecordingChanged(_ recording: Bool) {
        lastModifierPress = nil
        if recording {
            toggleStartedAt = isPushToTalkActive ? nil : now()
        } else {
            toggleStartedAt = nil
            isPushToTalkActive = false
            pendingTripleTap = nil
        }
    }

    deinit {
        stopMonitoring()
    }

    /// Guarda la configuración de atajo activa.
    public func setShortcut(_ shortcut: ShortcutConfig) {
        self.activeShortcut = shortcut
        lastModifierPress = nil
        pendingTripleTap = nil
        if let encoded = try? JSONEncoder().encode(shortcut) {
            defaults.set(encoded, forKey: userDefaultsKey)
        }
    }

    /// Inicia el monitor global y local de eventos de teclado.
    public func startMonitoring() {
        stopMonitoring()

        let eventMask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] event in
            self?.handleKeyEvent(event)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { [weak self] event in
            self?.handleKeyEvent(event)
            return event
        }
    }

    /// Detiene la monitorización.
    public func stopMonitoring() {
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
            globalMonitor = nil
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }

    /// Inicia o cancela el modo de grabación interactiva al hacer clic en el atajo.
    public func toggleRecording(completion: ((ShortcutConfig) -> Void)? = nil) {
        if isRecording {
            cancelRecording()
        } else {
            startRecording(completion: completion)
        }
    }

    public func startRecording(completion: ((ShortcutConfig) -> Void)? = nil) {
        isRecording = true
        lastModifierPress = nil
        pendingTripleTap = nil
        onRecordingStateChanged?(true)
        self.recordingCompletion = completion
    }

    public func cancelRecording() {
        isRecording = false
        lastModifierPress = nil
        pendingTripleTap = nil
        recordingCompletion = nil
        onRecordingStateChanged?(false)
    }

    private var recordingCompletion: ((ShortcutConfig) -> Void)?

    /// Separa la captura de un atajo del estado de dictado y no reacciona a la repetición.
    public func handleKeyEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.isARepeat { return }
        let modifierPressed = event.type == .flagsChanged && updateModifierState(event)
        if isRecording {
            handleRecordingEvent(event, modifierPressed: modifierPressed)
            return
        }

        // Escape cancela incluso durante el margen que protege el arranque.
        if event.type == .keyDown && event.keyCode == 53 {
            toggleStartedAt = nil
            isPushToTalkActive = false
            lastModifierPress = nil
            pendingTripleTap = nil
            onCancelRequested?()
            return
        }

        // Un tercer toque rápido del mismo modificador convierte el doble toque en lectura del portapapeles
        // sin añadir latencia al dictado normal de dos toques.
        if let pending = pendingTripleTap {
            let withinWindow = now() - pending.time <= tripleTapThreshold
            if modifierPressed && withinWindow && event.keyCode == pending.key {
                pendingTripleTap = nil
                lastModifierPress = nil
                toggleStartedAt = nil
                isPushToTalkActive = false
                onCancelRequested?()
                onReadClipboardTriggered?()
                return
            }
            if event.type == .keyDown || modifierPressed || !withinWindow {
                pendingTripleTap = nil
            }
        }

        if let started = toggleStartedAt {
            guard event.type == .keyDown || modifierPressed, now() - started >= startDebounce else { return }
            toggleStartedAt = nil
            onStopToggleRecording?()
            return
        }

        switch event.type {
        case .keyDown:
            handleKeyDownEvent(event)
        case .keyUp:
            if isPushToTalkActive && event.keyCode == 49 { stopPushToTalk() }
        case .flagsChanged:
            if isPushToTalkActive && !event.modifierFlags.contains(.control) {
                stopPushToTalk()
            } else if modifierPressed {
                handleModifierPress(event)
            }
        default:
            break
        }
    }

    private func handleKeyDownEvent(_ event: NSEvent) {
        lastModifierPress = nil
        pendingTripleTap = nil
        if activeShortcut == .holdControlSpace && event.keyCode == 49 && event.modifierFlags.contains(.control) {
            if !isPushToTalkActive {
                isPushToTalkActive = true
                onStartPushToTalk?()
            }
            return
        }
        if case .keyCombination(let code, let flags, _) = activeShortcut,
           event.keyCode == code, event.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue == flags {
            onShortcutTriggered?()
            return
        }
        if isPushToTalkActive {
            isPushToTalkActive = false
            onCancelRequested?()
        }
    }

    private func stopPushToTalk() {
        isPushToTalkActive = false
        onStopPushToTalk?()
    }

    private func updateModifierState(_ event: NSEvent) -> Bool {
        let flag: NSEvent.ModifierFlags
        switch event.keyCode {
        case 59, 62: flag = .control
        case 58, 61: flag = .option
        case 55, 54: flag = .command
        case 56, 60: flag = .shift
        case 63: flag = .function
        case 57: return true // Bloq Mayús informa del cambio de estado, no de una liberación ordinaria.
        default: return false
        }
        guard event.modifierFlags.contains(flag) else {
            pressedModifierKeys.remove(event.keyCode)
            return false
        }
        // El indicador agregado puede seguir activo si se mantiene el modificador del otro lado.
        if pressedModifierKeys.remove(event.keyCode) != nil { return false }
        pressedModifierKeys.insert(event.keyCode)
        return true
    }

    private func isDoubleTap(_ key: UInt16) -> Bool {
        let time = now()
        if let previous = lastModifierPress, key == previous.key, time - previous.time <= doubleTapThreshold {
            lastModifierPress = nil
            return true
        }
        lastModifierPress = (key, time)
        return false
    }

    private func handleModifierPress(_ event: NSEvent) {
        let key = event.keyCode
        let matches = (activeShortcut == .doubleTapControl && key == 59) ||
                      (activeShortcut == .doubleTapOption && (key == 58 || key == 61)) ||
                      (activeShortcut == .doubleTapCommand && (key == 55 || key == 54))
        if !matches {
            lastModifierPress = nil
        } else if isDoubleTap(key) {
            pendingTripleTap = (key, now())
            onShortcutTriggered?()
        }
    }

    private func handleRecordingEvent(_ event: NSEvent, modifierPressed: Bool) {
        if event.type == .keyDown && event.keyCode == 53 {
            cancelRecording()
            return
        }

        if modifierPressed {
            let newShortcut: ShortcutConfig
            switch event.keyCode {
            case 59: newShortcut = .doubleTapControl
            case 58, 61: newShortcut = .doubleTapOption
            case 55, 54: newShortcut = .doubleTapCommand
            default: lastModifierPress = nil; return
            }
            if isDoubleTap(event.keyCode) { completeShortcutRecording(newShortcut) }
            return
        }

        // Captura de combinación de teclas normal (ej. Opt + Espacio o Ctrl + D)
        if event.type == .keyDown {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            var nameParts: [String] = []
            if modifiers.contains(.control) { nameParts.append("⌃") }
            if modifiers.contains(.option) { nameParts.append("⌥") }
            if modifiers.contains(.shift) { nameParts.append("⇧") }
            if modifiers.contains(.command) { nameParts.append("⌘") }

            let keyStr = keyName(for: event.keyCode)
            nameParts.append(keyStr)
            let fullName = nameParts.joined(separator: " ")

            let newShortcut = ShortcutConfig.keyCombination(
                keyCode: event.keyCode,
                modifierFlags: modifiers.rawValue,
                name: fullName
            )

            completeShortcutRecording(newShortcut)
        }
    }

    private func completeShortcutRecording(_ shortcut: ShortcutConfig) {
        let completion = recordingCompletion
        setShortcut(shortcut)
        cancelRecording()
        completion?(shortcut)
    }

    private func keyName(for keyCode: UInt16) -> String {
        switch keyCode {
        case 49: return "Espacio"
        case 36: return "Intro"
        case 48: return "Tab"
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 11: return "B"
        case 8: return "C"
        case 9: return "V"
        case 14: return "E"
        case 37: return "L"
        case 45: return "N"
        case 31: return "O"
        case 35: return "P"
        case 15: return "R"
        case 17: return "T"
        default: return "Tecla(\(keyCode))"
        }
    }
}
