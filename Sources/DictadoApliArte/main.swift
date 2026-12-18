import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var floatingPanel: FloatingPanel?
    private var pillController: PillViewController?
    private var readingBubbleController: ReadingBubbleController?
    private var statusBarController: StatusBarController?
    private var panelObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screenRect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pillWidth: CGFloat = 136
        let pillHeight: CGFloat = 44
        let padding: CGFloat = 16

        // Posicionar en la esquina superior izquierda
        let initialRect = NSRect(
            x: screenRect.minX + padding,
            y: screenRect.maxY - pillHeight - padding,
            width: pillWidth,
            height: pillHeight
        )

        let panel = FloatingPanel(contentRect: initialRect)
        let controller = PillViewController()
        let readingBubble = ReadingBubbleController()
        panel.contentViewController = controller

        let engine = DictationEngine.shared
        let shortcuts = ShortcutManager.shared
        let speaker = ClipboardSpeaker.shared
        var targetPID: pid_t?

        let statusBar = StatusBarController { [weak controller] in
            controller?.makeSettingsMenu(includePillToggle: true) ?? NSMenu(title: "Dictado ApliArte")
        }
        let refreshStatusBar: () -> Void = { [weak statusBar] in
            statusBar?.updateState(
                isRecording: engine.isRecording,
                isProcessing: engine.isProcessing,
                isSpeaking: speaker.isSpeaking
            )
        }

        controller.isPillVisibleProvider = { [weak panel] in
            panel?.isVisible ?? false
        }
        controller.onTogglePillVisibility = { [weak panel] in
            guard let panel else { return }
            if panel.isVisible {
                panel.orderOut(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }
        let startDictation: () -> Void = {
            guard !engine.isRecording, !engine.isProcessing else { return }
            let wasSpeaking = speaker.isSpeaking
            if wasSpeaking { speaker.stop() }
            let soundLead: TimeInterval = SoundFeedback.shared.isEnabled ? 0.10 : 0
            SoundFeedback.shared.playStart()
            let settleDelay = max(wasSpeaking ? 0.15 : 0, soundLead)
            engine.startRecording(after: settleDelay)
        }

        controller.onMicTapped = {
            if engine.isRecording {
                engine.stopRecording()
            } else {
                startDictation()
            }
        }
        let triggerClipboardRead: () -> Void = { [weak controller] in
            if let notice = speaker.toggle() {
                controller?.showTransientNotice(notice.message, title: notice.title)
            }
        }

        controller.onSpeakerTapped = triggerClipboardRead
        controller.onStopReadingTapped = {
            speaker.stop()
        }
        controller.onPauseResumeTapped = {
            speaker.togglePause()
        }
        controller.onPreviousParagraphTapped = {
            speaker.previousParagraph()
        }
        controller.onNextParagraphTapped = {
            speaker.nextParagraph()
        }
        controller.onSpeedTapped = {
            speaker.cycleSpeed()
        }
        speaker.onPlaybackStateChanged = { [weak controller, weak panel, weak readingBubble] state in
            controller?.setPlaybackState(state)
            panel?.setExpanded(engine.isRecording || state.isSpeaking, animated: true)
            if let panel {
                let visibleFrame = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                readingBubble?.update(
                    playbackState: state,
                    anchorFrame: panel.frame,
                    visibleScreenFrame: visibleFrame
                )
            }
            refreshStatusBar()
        }
        speaker.onSpeedChanged = { [weak controller] speed in
            controller?.setSpeed(speed)
        }

        let repositionBubble: (Notification) -> Void = { [weak panel, weak readingBubble] _ in
            guard let panel else { return }
            let visibleFrame = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            readingBubble?.reposition(anchorFrame: panel.frame, visibleScreenFrame: visibleFrame)
        }
        panelObservers = [
            NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification,
                object: panel,
                queue: .main,
                using: repositionBubble
            ),
            NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: panel,
                queue: .main,
                using: repositionBubble
            )
        ]
        shortcuts.onStartPushToTalk = {
            startDictation()
        }
        shortcuts.onStopPushToTalk = { engine.stopRecording() }
        shortcuts.onShortcutTriggered = {
            startDictation()
        }
        shortcuts.onReadClipboardTriggered = triggerClipboardRead
        shortcuts.onStopToggleRecording = { engine.stopRecording() }
        shortcuts.onCancelRequested = { engine.cancelRecording() }

        engine.onRecordingStateChanged = { [weak controller, weak panel] isRecording in
            shortcuts.dictationRecordingChanged(isRecording)
            if isRecording {
                speaker.stop()
                targetPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            } else {
                // Allow Bluetooth A2DP output to settle after AVAudioEngine stops so the cue is audible.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    SoundFeedback.shared.playStop()
                }
            }
            controller?.setRecordingState(isRecording: isRecording)
            panel?.setExpanded(isRecording || speaker.isSpeaking, animated: true)
            refreshStatusBar()
        }
        engine.onAudioLevelChanged = { [weak controller] in controller?.updateAudioLevel($0) }
        engine.onProcessingStateChanged = { [weak controller] processing in
            controller?.setProcessing(processing)
            refreshStatusBar()
        }
        engine.onError = { [weak controller] error in
            controller?.showDictationError(error.localizedDescription,
                                          title: (error as? LocalDictationError)?.statusTitle ?? "Error al dictar")
        }
        engine.onTextRecognized = { [weak controller] text in
            guard let targetPID, NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else {
                controller?.showDictationError("La aplicación activa cambió. No se insertó el texto.")
                return
            }
            TextInjector.shared.inject(text: text, into: targetPID) { [weak controller] in
                controller?.showDictationError("No se pudo pegar el texto. Comprueba el foco, el portapapeles y el permiso de Accesibilidad.")
            }
        }

        panel.orderFrontRegardless()
        self.floatingPanel = panel
        self.pillController = controller
        self.readingBubbleController = readingBubble
        self.statusBarController = statusBar

        // Solicitar autorizaciones del sistema proactivamente si están pendientes
        DictationEngine.shared.requestPermissionsIfNeeded()
        _ = SentinelManager.shared.checkAccessibilityPermission(prompt: true)

        // Centinela Pasivo de Permisos de macOS: detección de diálogos de sistema sin interacción automática
        SystemPermissionWatcher.shared.onPromptDetected = { prompt in
            Task {
                let settings = AssistantAlertSettings.shared
                let delivered = await SentinelManager.shared.reportPermissionDialog(prompt)
                if settings.isEnabled && !delivered {
                    NSLog("[DictadoApliArte] No se pudo enviar el aviso al webhook local.")
                }
            }
        }
        let updatePermissionWatcher: (Bool) -> Void = { enabled in
            if enabled {
                SystemPermissionWatcher.shared.startMonitoring()
            } else {
                SystemPermissionWatcher.shared.stopMonitoring()
            }
        }
        controller.onAssistantAlertsChanged = updatePermissionWatcher
        updatePermissionWatcher(AssistantAlertSettings.shared.isEnabled)

        NSLog("[DictadoApliArte] Pastilla flotante iniciada en la esquina superior izquierda con atajo activo: \(ShortcutManager.shared.activeShortcut.displayName)")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // Aplicación accesorio sin icono en el Dock
app.run()
