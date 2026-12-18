import AppKit
import Speech

/// Vista animada de ondas de audio reactivas en tiempo real al compás de la voz.
final class AudioWaveformView: NSView {
    private var barViews: [NSView] = []
    private var barHeightConstraints: [NSLayoutConstraint] = []
    private let barCount = 5

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupBars()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupBars()
    }

    private func setupBars() {
        wantsLayer = true
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 24)
        ])

        for _ in 0..<barCount {
            let bar = NSView()
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 1.5
            bar.layer?.backgroundColor = NSColor(red: 0.98, green: 0.30, blue: 0.38, alpha: 0.95).cgColor
            bar.translatesAutoresizingMaskIntoConstraints = false

            let widthC = bar.widthAnchor.constraint(equalToConstant: 3)
            let heightC = bar.heightAnchor.constraint(equalToConstant: 4)
            NSLayoutConstraint.activate([widthC, heightC])

            stack.addArrangedSubview(bar)
            barViews.append(bar)
            barHeightConstraints.append(heightC)
        }
    }

    func updateLevel(_ level: Float) {
        let multipliers: [CGFloat] = [10.0, 16.0, 22.0, 15.0, 9.0]
        for (i, constraint) in barHeightConstraints.enumerated() {
            let targetHeight = 4.0 + CGFloat(level) * multipliers[i]
            constraint.constant = min(22.0, max(4.0, targetHeight))
        }
    }
}

/// Controlador de la vista de la pastilla flotante con expansión dinámica y visualizador de onda.
public final class PillViewController: NSViewController {
    private let stackView = NSStackView()
    private let micButton = NSButton()
    private let speakerButton = NSButton()
    private let previousParagraphButton = NSButton()
    private let pauseResumeButton = NSButton()
    private let nextParagraphButton = NSButton()
    private let stopReadingButton = NSButton()
    private let speedButton = NSButton()
    private let statusIndicator = NSView()
    private let settingsButton = NSButton()
    private let modelMenu = WhisperModelMenu()
    private lazy var launchAtLogin = LaunchAtLoginManager()
    private var showsLoginNotice = false
    private var playbackState: ClipboardSpeaker.PlaybackState = .idle
    private var isSpeaking: Bool { playbackState.isSpeaking }
    private var transientNoticeWorkItem: DispatchWorkItem?
    private let errorLabel = NSTextField(labelWithString: "")
    private let recordingLabel = NSTextField(labelWithString: "Escuchando…")
    private let waveformView = AudioWaveformView(frame: NSRect(x: 0, y: 0, width: 32, height: 24))

    public var onMicTapped: (() -> Void)?
    public var onSpeakerTapped: (() -> Void)?
    public var onStopReadingTapped: (() -> Void)?
    public var onPauseResumeTapped: (() -> Void)?
    public var onPreviousParagraphTapped: (() -> Void)?
    public var onNextParagraphTapped: (() -> Void)?
    public var onSpeedTapped: (() -> Void)?
    public var onTogglePillVisibility: (() -> Void)?
    public var isPillVisibleProvider: (() -> Bool)?
    var onAssistantAlertsChanged: ((Bool) -> Void)?

    public override func loadView() {
        self.view = NSView(frame: NSRect(x: 0, y: 0, width: 136, height: 44))
        self.view.wantsLayer = true
        self.view.layer?.cornerRadius = 22
        self.view.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.92).cgColor
        self.view.layer?.borderWidth = 1.2
        self.view.layer?.borderColor = NSColor(white: 0.3, alpha: 0.5).cgColor

        setupUI()
        modelMenu.onStatus = { [weak self] message in
            self?.settingsButton.toolTip = message
        }
    }

    private func setupUI() {
        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 7
        stackView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stackView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stackView.heightAnchor.constraint(equalToConstant: 32)
        ])

        // 1. Indicador de estado (verde = listo, rojo = grabando)
        statusIndicator.wantsLayer = true
        statusIndicator.layer?.cornerRadius = 4
        statusIndicator.layer?.backgroundColor = NSColor.systemGreen.cgColor
        statusIndicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusIndicator.widthAnchor.constraint(equalToConstant: 8),
            statusIndicator.heightAnchor.constraint(equalToConstant: 8)
        ])
        stackView.addArrangedSubview(statusIndicator)

        // 2. Botón de micrófono
        micButton.bezelStyle = .inline
        micButton.isBordered = false
        micButton.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Dictar")
        micButton.target = self
        micButton.action = #selector(micClicked)
        micButton.toolTip = "Iniciar o detener dictado por voz"
        stackView.addArrangedSubview(micButton)

        // 2b. Botón de altavoz (lectura bajo demanda del portapapeles)
        speakerButton.bezelStyle = .inline
        speakerButton.isBordered = false
        speakerButton.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Leer portapapeles")
        speakerButton.contentTintColor = NSColor(white: 0.75, alpha: 1.0)
        speakerButton.target = self
        speakerButton.action = #selector(speakerClicked)
        speakerButton.toolTip = "Leer portapapeles en voz alta"
        stackView.addArrangedSubview(speakerButton)

        // 2b-controles. Controles expandidos de reproducción por párrafos (visibles solo al leer)
        previousParagraphButton.bezelStyle = .inline
        previousParagraphButton.isBordered = false
        previousParagraphButton.image = NSImage(systemSymbolName: "backward.end.fill", accessibilityDescription: "Párrafo anterior")
        previousParagraphButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        previousParagraphButton.target = self
        previousParagraphButton.action = #selector(previousParagraphClicked)
        previousParagraphButton.toolTip = "Párrafo anterior"
        previousParagraphButton.isHidden = true
        stackView.addArrangedSubview(previousParagraphButton)

        pauseResumeButton.bezelStyle = .inline
        pauseResumeButton.isBordered = false
        pauseResumeButton.image = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: "Pausar lectura")
        pauseResumeButton.contentTintColor = NSColor.systemTeal
        pauseResumeButton.target = self
        pauseResumeButton.action = #selector(pauseResumeClicked)
        pauseResumeButton.toolTip = "Pausar lectura"
        pauseResumeButton.isHidden = true
        stackView.addArrangedSubview(pauseResumeButton)

        nextParagraphButton.bezelStyle = .inline
        nextParagraphButton.isBordered = false
        nextParagraphButton.image = NSImage(systemSymbolName: "forward.end.fill", accessibilityDescription: "Párrafo siguiente")
        nextParagraphButton.contentTintColor = NSColor(white: 0.85, alpha: 1.0)
        nextParagraphButton.target = self
        nextParagraphButton.action = #selector(nextParagraphClicked)
        nextParagraphButton.toolTip = "Párrafo siguiente"
        nextParagraphButton.isHidden = true
        stackView.addArrangedSubview(nextParagraphButton)

        stopReadingButton.bezelStyle = .inline
        stopReadingButton.isBordered = false
        stopReadingButton.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Detener lectura")
        stopReadingButton.contentTintColor = NSColor.systemTeal
        stopReadingButton.target = self
        stopReadingButton.action = #selector(stopReadingClicked)
        stopReadingButton.toolTip = "Detener lectura en voz alta"
        stopReadingButton.isHidden = true
        stackView.addArrangedSubview(stopReadingButton)

        // 2c. Botón compacto de velocidad de lectura (1 -> 2 -> 3 -> 1)
        speedButton.bezelStyle = .inline
        speedButton.isBordered = false
        speedButton.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        speedButton.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
        speedButton.target = self
        speedButton.action = #selector(speedClicked)
        speedButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            speedButton.widthAnchor.constraint(equalToConstant: 16),
            speedButton.heightAnchor.constraint(equalToConstant: 18)
        ])
        setSpeed(ClipboardSpeaker.shared.speed)
        stackView.addArrangedSubview(speedButton)

        // 3. Etiqueta de grabación activa (visible solo al grabar)
        recordingLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        recordingLabel.textColor = NSColor(red: 0.98, green: 0.40, blue: 0.45, alpha: 1.0)
        recordingLabel.isHidden = true
        stackView.addArrangedSubview(recordingLabel)

        // 4. Visualizador de ondas sonoras reactivas (visible solo al grabar)
        waveformView.translatesAutoresizingMaskIntoConstraints = false
        waveformView.isHidden = true
        NSLayoutConstraint.activate([
            waveformView.widthAnchor.constraint(equalToConstant: 32),
            waveformView.heightAnchor.constraint(equalToConstant: 24)
        ])
        stackView.addArrangedSubview(waveformView)

        errorLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        errorLabel.textColor = .systemOrange
        errorLabel.isHidden = true
        stackView.addArrangedSubview(errorLabel)

        // 5. Botón de Ajustes (icono de engranaje)
        settingsButton.bezelStyle = .inline
        settingsButton.isBordered = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: "Ajustes")
        settingsButton.contentTintColor = NSColor(white: 0.65, alpha: 1.0)
        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)
        settingsButton.toolTip = "Ajustes de Dictado ApliArte (atajos, idioma y permisos)"
        stackView.addArrangedSubview(settingsButton)

        // Suscripción al estado de grabación del atajo personalizado desde Ajustes
        ShortcutManager.shared.onRecordingStateChanged = { [weak self] isRecording in
            DispatchQueue.main.async {
                guard let self else { return }
                if isRecording {
                    self.showDictationError("Pulsa la nueva combinación de teclas…", title: "Pulsa tecla…")
                } else if !DictationEngine.shared.isRecording {
                    self.setProcessing(DictationEngine.shared.isProcessing)
                }
            }
        }
    }

    @objc private func micClicked() {
        onMicTapped?()
    }

    @objc private func speakerClicked() {
        onSpeakerTapped?()
    }

    @objc private func stopReadingClicked() {
        if let onStopReadingTapped {
            onStopReadingTapped()
        } else {
            onSpeakerTapped?()
        }
    }

    @objc private func pauseResumeClicked() {
        onPauseResumeTapped?()
    }

    @objc private func previousParagraphClicked() {
        onPreviousParagraphTapped?()
    }

    @objc private func nextParagraphClicked() {
        onNextParagraphTapped?()
    }

    @objc private func speedClicked() {
        onSpeedTapped?()
    }

    @objc private func togglePillVisibilityClicked() {
        onTogglePillVisibility?()
    }

    @objc private func selectSpeechSpeed(_ sender: NSMenuItem) {
        guard let speed = ClipboardSpeaker.SpeechSpeed(rawValue: sender.tag) else { return }
        ClipboardSpeaker.shared.setSpeed(speed)
    }

    @objc private func settingsClicked(_ sender: NSButton) {
        let menu = makeSettingsMenu(includePillToggle: false)
        let location = NSPoint(x: 0, y: sender.bounds.height + 4)
        menu.popUp(positioning: nil, at: location, in: sender)
    }

    public func makeSettingsMenu(includePillToggle: Bool = false) -> NSMenu {
        let menu = NSMenu(title: "Ajustes")

        if includePillToggle {
            let isVisible = isPillVisibleProvider?() ?? true
            let toggleTitle = isVisible ? "Ocultar pastilla flotante" : "Mostrar pastilla flotante"
            let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(togglePillVisibilityClicked), keyEquivalent: "")
            toggleItem.target = self
            menu.addItem(toggleItem)
            menu.addItem(NSMenuItem.separator())
        }

        // Lectura en voz alta del portapapeles
        let speakTitle = isSpeaking ? "Detener lectura en voz alta" : "Leer portapapeles"
        let speakItem = NSMenuItem(title: speakTitle, action: #selector(speakerClicked), keyEquivalent: "")
        speakItem.target = self
        menu.addItem(speakItem)

        let speedMenuItem = NSMenuItem(title: "Velocidad de lectura", action: nil, keyEquivalent: "")
        let speedSubmenu = NSMenu(title: "Velocidad de lectura")
        let activeSpeed = ClipboardSpeaker.shared.speed
        for speed in ClipboardSpeaker.SpeechSpeed.allCases {
            let item = NSMenuItem(
                title: "\(speed.label) — \(speed.descriptionText)",
                action: #selector(selectSpeechSpeed(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = speed.rawValue
            item.state = (activeSpeed == speed) ? .on : .off
            speedSubmenu.addItem(item)
        }
        speedMenuItem.submenu = speedSubmenu
        menu.addItem(speedMenuItem)

        let voiceMenuItem = NSMenuItem(title: "Voz de lectura (español)", action: nil, keyEquivalent: "")
        let voiceSubmenu = NSMenu(title: "Voz de lectura (español)")
        let activeVoiceID = ClipboardSpeaker.shared.selectedVoiceIdentifier

        let autoVoiceItem = NSMenuItem(title: "Automática", action: #selector(selectSpeechVoice(_:)), keyEquivalent: "")
        autoVoiceItem.target = self
        autoVoiceItem.representedObject = nil
        autoVoiceItem.state = (activeVoiceID == nil) ? .on : .off
        voiceSubmenu.addItem(autoVoiceItem)

        let spanishVoices = ClipboardSpeaker.shared.availableSpanishVoices()
        if !spanishVoices.isEmpty {
            voiceSubmenu.addItem(NSMenuItem.separator())
            for voice in spanishVoices {
                let item = NSMenuItem(title: voice.displayTitle, action: #selector(selectSpeechVoice(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = voice.identifier
                item.state = (activeVoiceID == voice.identifier) ? .on : .off
                voiceSubmenu.addItem(item)
            }
        }
        voiceMenuItem.submenu = voiceSubmenu
        menu.addItem(voiceMenuItem)
        menu.addItem(NSMenuItem.separator())

        // 1. Título de sección: Modo de activación (atajo actual visible en el menú)
        let activeShortcutName = ShortcutManager.shared.activeShortcut.displayName
        let modeHeader = NSMenuItem(title: "MODO DE ACTIVACIÓN (\(activeShortcutName))", action: nil, keyEquivalent: "")
        modeHeader.isEnabled = false
        menu.addItem(modeHeader)

        let dblCmdItem = NSMenuItem(title: "Doble toque de Comando (predeterminado)", action: #selector(selectDoubleCommand), keyEquivalent: "")
        dblCmdItem.target = self
        dblCmdItem.state = (ShortcutManager.shared.activeShortcut == .doubleTapCommand) ? .on : .off
        menu.addItem(dblCmdItem)

        let dblCtrlItem = NSMenuItem(title: "Doble toque de Control izquierdo", action: #selector(selectDoubleControl), keyEquivalent: "")
        dblCtrlItem.target = self
        dblCtrlItem.state = (ShortcutManager.shared.activeShortcut == .doubleTapControl) ? .on : .off
        menu.addItem(dblCtrlItem)

        let dblOptItem = NSMenuItem(title: "Doble toque de Opción", action: #selector(selectDoubleOption), keyEquivalent: "")
        dblOptItem.target = self
        dblOptItem.state = (ShortcutManager.shared.activeShortcut == .doubleTapOption) ? .on : .off
        menu.addItem(dblOptItem)

        let pttItem = NSMenuItem(title: "Mantener Control + Espacio", action: #selector(selectHoldControlSpace), keyEquivalent: "")
        pttItem.target = self
        pttItem.state = (ShortcutManager.shared.activeShortcut == .holdControlSpace) ? .on : .off
        menu.addItem(pttItem)

        let customItem = NSMenuItem(title: "Grabar nuevo atajo con teclado…", action: #selector(recordCustomShortcut), keyEquivalent: "")
        customItem.target = self
        if case .keyCombination = ShortcutManager.shared.activeShortcut {
            customItem.state = .on
        }
        menu.addItem(customItem)

        menu.addItem(NSMenuItem.separator())

        // 2. Idioma de Dictado
        let langHeader = NSMenuItem(title: "IDIOMA DE DICTADO", action: nil, keyEquivalent: "")
        langHeader.isEnabled = false
        menu.addItem(langHeader)

        let esItem = NSMenuItem(title: "Español (España)", action: #selector(selectSpanish), keyEquivalent: "")
        esItem.target = self
        esItem.state = (DictationEngine.shared.currentLocaleIdentifier == "es-ES") ? .on : .off
        menu.addItem(esItem)

        let enItem = NSMenuItem(title: "English (United States)", action: #selector(selectEnglish), keyEquivalent: "")
        enItem.target = self
        enItem.state = (DictationEngine.shared.currentLocaleIdentifier == "en-US") ? .on : .off
        menu.addItem(enItem)

        menu.addItem(NSMenuItem.separator())

        menu.addItem(modelMenu.makeItem())
        menu.addItem(NSMenuItem.separator())

        // 3. Permisos del Sistema
        let permHeader = NSMenuItem(title: "PERMISOS DEL SISTEMA", action: nil, keyEquivalent: "")
        permHeader.isEnabled = false
        menu.addItem(permHeader)

        let axTrusted = SentinelManager.shared.checkAccessibilityPermission(prompt: false)
        let axTitle = axTrusted ? "Accesibilidad: ✓ Concedido" : "Accesibilidad: ⚠️ Abrir Ajustes…"
        let axItem = NSMenuItem(title: axTitle, action: #selector(openAccessibilitySettings), keyEquivalent: "")
        axItem.target = self
        menu.addItem(axItem)

        let micTrusted = SentinelManager.shared.checkMicrophonePermission()
        let micTitle = micTrusted ? "Micrófono: ✓ Concedido" : "Micrófono: ⚠️ Abrir Ajustes…"
        let micItem = NSMenuItem(title: micTitle, action: #selector(openMicrophoneSettings), keyEquivalent: "")
        micItem.target = self
        menu.addItem(micItem)

        let speechTrusted = SentinelManager.shared.checkSpeechRecognitionPermission()
        let speechTitle = speechTrusted ? "Reconocimiento de voz: ✓ Concedido" : "Reconocimiento de voz: ⚠️ Abrir Ajustes…"
        let speechItem = NSMenuItem(title: speechTitle, action: #selector(openSpeechSettings), keyEquivalent: "")
        speechItem.target = self
        menu.addItem(speechItem)

        menu.addItem(NSMenuItem.separator())

        let assistantAlerts = NSMenuItem(title: "Enviar avisos de permisos a webhook local",
                                         action: #selector(toggleAssistantAlerts), keyEquivalent: "")
        assistantAlerts.target = self
        assistantAlerts.state = AssistantAlertSettings.shared.isEnabled ? .on : .off
        menu.addItem(assistantAlerts)
        let assistantEndpoint = NSMenuItem(title: "Configurar URL del webhook local…",
                                           action: #selector(editAssistantEndpoint), keyEquivalent: "")
        assistantEndpoint.target = self
        menu.addItem(assistantEndpoint)
        menu.addItem(NSMenuItem.separator())

        let soundItem = NSMenuItem(title: "Sonidos de dictado",
                                   action: #selector(toggleDictationSounds(_:)), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = SoundFeedback.shared.isEnabled ? .on : .off
        menu.addItem(soundItem)

        let loginItem = NSMenuItem(title: "Abrir al iniciar sesión",
                                   action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = launchAtLogin.isEnabled ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(NSMenuItem.separator())

        // 4. Salir
        let quitItem = NSMenuItem(title: "Salir de Dictado ApliArte", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func selectHoldControlSpace() {
        ShortcutManager.shared.setShortcut(.holdControlSpace)
    }

    @objc private func selectDoubleControl() {
        ShortcutManager.shared.setShortcut(.doubleTapControl)
    }

    @objc private func selectDoubleOption() {
        ShortcutManager.shared.setShortcut(.doubleTapOption)
    }

    @objc private func selectDoubleCommand() {
        ShortcutManager.shared.setShortcut(.doubleTapCommand)
    }

    @objc private func recordCustomShortcut() {
        ShortcutManager.shared.toggleRecording { _ in }
    }

    @objc private func selectSpanish() {
        DictationEngine.shared.setLocale("es-ES")
    }

    @objc private func selectEnglish() {
        DictationEngine.shared.setLocale("en-US")
    }

    @objc private func openAccessibilitySettings() {
        _ = SentinelManager.shared.checkAccessibilityPermission(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openMicrophoneSettings() {
        DictationEngine.shared.requestPermissionsIfNeeded()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSpeechSettings() {
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition") {
            NSWorkspace.shared.open(url)
        }
    }

    private func setPlaybackControlsHidden(_ hidden: Bool) {
        previousParagraphButton.isHidden = hidden
        pauseResumeButton.isHidden = hidden
        nextParagraphButton.isHidden = hidden
        stopReadingButton.isHidden = hidden
    }

    func setProcessing(_ processing: Bool) {
        transientNoticeWorkItem?.cancel()
        transientNoticeWorkItem = nil
        showsLoginNotice = false
        errorLabel.isHidden = true
        speakerButton.isHidden = isSpeaking
        setPlaybackControlsHidden(!isSpeaking)
        speedButton.isHidden = false
        micButton.isEnabled = !processing
        statusIndicator.layer?.backgroundColor = (processing ? NSColor.systemOrange : (isSpeaking ? (playbackState.isPaused ? .systemYellow : .systemTeal) : .systemGreen)).cgColor
        statusIndicator.toolTip = processing ? "Transcribiendo localmente…" : (isSpeaking ? (playbackState.isPaused ? "Lectura en pausa" : "Leyendo portapapeles en voz alta…") : nil)
        micButton.toolTip = processing ? "Transcribiendo localmente…" : "Iniciar o detener dictado por voz"
    }

    func showDictationError(_ message: String, title: String = "Error al dictar") {
        transientNoticeWorkItem?.cancel()
        transientNoticeWorkItem = nil
        showsLoginNotice = false
        errorLabel.stringValue = title
        errorLabel.toolTip = message
        errorLabel.setAccessibilityLabel(message)
        errorLabel.isHidden = false
        speakerButton.isHidden = true
        setPlaybackControlsHidden(true)
        speedButton.isHidden = true
        statusIndicator.layer?.backgroundColor = NSColor.systemOrange.cgColor
        statusIndicator.toolTip = message
        micButton.toolTip = message
        NSLog("[DictadoApliArte] %@", message)
    }

    func showTransientNotice(_ message: String, title: String, duration: TimeInterval = 2.5) {
        showDictationError(message, title: title)
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !DictationEngine.shared.isRecording else { return }
            self.setProcessing(DictationEngine.shared.isProcessing)
        }
        transientNoticeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    public func setSpeakingState(_ speaking: Bool) {
        if speaking {
            let state = playbackState.isSpeaking
                ? playbackState
                : ClipboardSpeaker.PlaybackState(isSpeaking: true, isPaused: false, currentParagraphIndex: 0, paragraphCount: 1)
            setPlaybackState(state)
        } else {
            setPlaybackState(.idle)
        }
    }

    public func setPlaybackState(_ state: ClipboardSpeaker.PlaybackState) {
        playbackState = state
        if state.isSpeaking {
            transientNoticeWorkItem?.cancel()
            transientNoticeWorkItem = nil
            if !DictationEngine.shared.isRecording {
                errorLabel.isHidden = true
                speakerButton.isHidden = true
                setPlaybackControlsHidden(false)
                speedButton.isHidden = false
            }

            let pauseSymbol = state.isPaused ? "play.fill" : "pause.fill"
            let pauseLabel = state.isPaused ? "Reanudar lectura" : "Pausar lectura"
            pauseResumeButton.image = NSImage(systemSymbolName: pauseSymbol, accessibilityDescription: pauseLabel)
            pauseResumeButton.contentTintColor = NSColor.systemTeal
            pauseResumeButton.toolTip = pauseLabel

            let progressSuffix = state.paragraphCount > 1
                ? " (\(state.currentParagraphIndex + 1)/\(state.paragraphCount))"
                : ""

            previousParagraphButton.isEnabled = state.canGoToPrevious
            previousParagraphButton.contentTintColor = state.canGoToPrevious
                ? NSColor(white: 0.90, alpha: 1.0)
                : NSColor(white: 0.45, alpha: 0.55)
            previousParagraphButton.toolTip = "Párrafo anterior\(progressSuffix)"

            nextParagraphButton.isEnabled = state.canGoToNext
            nextParagraphButton.contentTintColor = state.canGoToNext
                ? NSColor(white: 0.90, alpha: 1.0)
                : NSColor(white: 0.45, alpha: 0.55)
            nextParagraphButton.toolTip = "Párrafo siguiente\(progressSuffix)"

            stopReadingButton.contentTintColor = NSColor.systemTeal
            stopReadingButton.toolTip = "Detener lectura en voz alta"

            if !DictationEngine.shared.isRecording && !DictationEngine.shared.isProcessing {
                statusIndicator.layer?.backgroundColor = (state.isPaused ? NSColor.systemYellow : NSColor.systemTeal).cgColor
                statusIndicator.toolTip = state.isPaused
                    ? "Lectura en pausa\(progressSuffix)"
                    : "Leyendo portapapeles\(progressSuffix)…"
                view.layer?.borderColor = NSColor.systemTeal.withAlphaComponent(0.6).cgColor
            }
        } else {
            setPlaybackControlsHidden(true)
            if !DictationEngine.shared.isRecording && errorLabel.isHidden {
                speakerButton.isHidden = false
                speedButton.isHidden = false
            }
            speakerButton.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Leer portapapeles")
            speakerButton.contentTintColor = NSColor(white: 0.75, alpha: 1.0)
            speakerButton.toolTip = "Leer portapapeles en voz alta"
            if !DictationEngine.shared.isRecording && !DictationEngine.shared.isProcessing && errorLabel.isHidden {
                statusIndicator.layer?.backgroundColor = NSColor.systemGreen.cgColor
                statusIndicator.toolTip = nil
                view.layer?.borderColor = NSColor(white: 0.3, alpha: 0.5).cgColor
            }
        }
    }

    public func setSpeed(_ speed: ClipboardSpeaker.SpeechSpeed) {
        speedButton.title = speed.label
        speedButton.toolTip = "Velocidad de lectura: \(speed.label) (\(speed.descriptionText)). Haz clic para cambiar."
        speedButton.setAccessibilityLabel("Velocidad de lectura \(speed.label), \(speed.descriptionText)")
    }

    @objc private func selectSpeechVoice(_ sender: NSMenuItem) {
        ClipboardSpeaker.shared.setVoiceIdentifier(sender.representedObject as? String)
    }

    @objc private func toggleAssistantAlerts() {
        let settings = AssistantAlertSettings.shared
        settings.isEnabled.toggle()
        onAssistantAlertsChanged?(settings.isEnabled)
    }

    @objc private func editAssistantEndpoint() {
        let settings = AssistantAlertSettings.shared
        let dialog = NSAlert()
        dialog.messageText = "Destino de los avisos de permisos"
        dialog.informativeText = "Introduce la URL completa de un servicio en este Mac."
        let address = NSTextField(string: settings.endpointText)
        address.frame = NSRect(x: 0, y: 0, width: 360, height: 24)
        address.setAccessibilityLabel("URL del webhook local")
        dialog.accessoryView = address
        dialog.addButton(withTitle: "Guardar")
        dialog.addButton(withTitle: "Cancelar").keyEquivalent = "\u{1B}"
        dialog.window.initialFirstResponder = address
        while dialog.runModal() == .alertFirstButtonReturn {
            if settings.setEndpoint(address.stringValue) { return }
            dialog.informativeText = "Usa una URL HTTP o HTTPS de localhost, 127.0.0.1 o [::1], sin credenciales."
        }
    }

    @objc private func toggleDictationSounds(_ sender: NSMenuItem) {
        SoundFeedback.shared.isEnabled.toggle()
        sender.state = SoundFeedback.shared.isEnabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        let notice = launchAtLogin.toggle()
        sender.state = launchAtLogin.isEnabled ? .on : .off
        if let notice {
            showDictationError(notice.message, title: notice.title)
            showsLoginNotice = true
        } else if showsLoginNotice {
            setProcessing(DictationEngine.shared.isProcessing)
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    /// Actualiza el estado visual con morphing, pulsación del indicador y visualizador de onda.
    public func setRecordingState(isRecording: Bool) {
        if isRecording {
            setProcessing(false)
            let hint = ShortcutManager.shared.isPushToTalkActive
                ? "Suelta el atajo para transcribir. Escape cancela."
                : "Pulsa una tecla, como Mayúsculas, para transcribir. Escape cancela."
            statusIndicator.toolTip = hint
            micButton.toolTip = hint
            statusIndicator.layer?.backgroundColor = NSColor.systemRed.cgColor
            speakerButton.isHidden = true
            setPlaybackControlsHidden(true)
            speedButton.isHidden = true
            settingsButton.isHidden = true
            recordingLabel.isHidden = false
            waveformView.isHidden = false

            // Borde con resplandor suave
            view.layer?.borderColor = NSColor(red: 0.98, green: 0.30, blue: 0.38, alpha: 0.75).cgColor

            // Animación de pulso continuo del punto indicador
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.35
            pulse.duration = 0.55
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            statusIndicator.layer?.add(pulse, forKey: "pulse")
        } else {
            statusIndicator.toolTip = nil
            micButton.toolTip = "Iniciar o detener dictado por voz"
            statusIndicator.layer?.backgroundColor = (isSpeaking ? (playbackState.isPaused ? NSColor.systemYellow : NSColor.systemTeal) : NSColor.systemGreen).cgColor
            statusIndicator.layer?.removeAnimation(forKey: "pulse")
            statusIndicator.layer?.opacity = 1.0

            recordingLabel.isHidden = true
            waveformView.isHidden = true
            speakerButton.isHidden = isSpeaking
            setPlaybackControlsHidden(!isSpeaking)
            speedButton.isHidden = false
            settingsButton.isHidden = false

            view.layer?.borderColor = isSpeaking
                ? NSColor.systemTeal.withAlphaComponent(0.6).cgColor
                : NSColor(white: 0.3, alpha: 0.5).cgColor
        }
    }

    /// Recibe la amplitud de voz en vivo desde DictationEngine para mover las barras de onda.
    public func updateAudioLevel(_ level: Float) {
        waveformView.updateLevel(level)
    }
}
