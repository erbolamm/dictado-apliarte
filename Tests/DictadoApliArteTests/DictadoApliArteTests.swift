import XCTest
@testable import DictadoApliArte

final class DictadoApliArteTests: XCTestCase {
    func testFloatingPanelProperties() {
        let rect = NSRect(x: 100, y: 100, width: 140, height: 44)
        let panel = FloatingPanel(contentRect: rect)

        // Comprobar invariantes de no robo de foco
        XCTAssertFalse(panel.canBecomeKey, "El panel no debe robar el foco clave (canBecomeKey)")
        XCTAssertFalse(panel.canBecomeMain, "El panel no debe convertirse en ventana principal (canBecomeMain)")
        XCTAssertTrue(panel.isFloatingPanel, "Debe ser panel flotante")

        // Comprobar expansión y contracción de dimensiones
        panel.setExpanded(true, animated: false)
        XCTAssertEqual(panel.frame.width, 236, "El ancho debe expandirse a 236 px al grabar")

        panel.setExpanded(false, animated: false)
        XCTAssertEqual(panel.frame.width, 136, "El ancho debe contraerse a 136 px en reposo")
    }

    func testDesktopEventSerialization() throws {
        let event = DesktopEvent(
            nodo: "mac",
            modulo: "dictado-apliarte",
            tipo: "permisos_incompletos",
            nivel: "aviso",
            mensaje: "Prueba de evento de centinela",
            detalles: ["origen": "test"]
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(event)

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(DesktopEvent.self, from: data)

        XCTAssertEqual(decoded.nodo, "mac")
        XCTAssertEqual(decoded.modulo, "dictado-apliarte")
        XCTAssertEqual(decoded.tipo, "permisos_incompletos")
        XCTAssertEqual(decoded.nivel, "aviso")
        XCTAssertEqual(decoded.mensaje, "Prueba de evento de centinela")
        XCTAssertEqual(decoded.detalles?["origen"], "test")
    }

    func testSentinelEvaluationStructure() {
        let sentinel = SentinelManager()
        let permissions = sentinel.evaluatePermissionsOnEvent()
        // Debe devolver tupla booleana sin excepciones
        XCTAssertNotNil(permissions.accessibility)
        XCTAssertNotNil(permissions.microphone)
        XCTAssertNotNil(permissions.speech)
    }

    func testShortcutConfigDefaultsAndSerialization() throws {
        let pttConfig = ShortcutConfig.holdControlSpace
        XCTAssertEqual(pttConfig.displayName, "⌃ Espacio")
        XCTAssertTrue(pttConfig.isPushToTalk)

        let controlConfig = ShortcutConfig.doubleTapControl
        XCTAssertEqual(controlConfig.displayName, "2× Ctrl Izq")
        XCTAssertFalse(controlConfig.isPushToTalk)

        let optConfig = ShortcutConfig.doubleTapOption
        XCTAssertEqual(optConfig.displayName, "2× ⌥ Opt")

        let cmdConfig = ShortcutConfig.doubleTapCommand
        XCTAssertEqual(cmdConfig.displayName, "2× ⌘ Cmd")

        let customConfig = ShortcutConfig.keyCombination(keyCode: 49, modifierFlags: 0, name: "⌥ Espacio")
        XCTAssertEqual(customConfig.displayName, "⌥ Espacio")

        let encoder = JSONEncoder()
        let data = try encoder.encode(pttConfig)
        let decoded = try JSONDecoder().decode(ShortcutConfig.self, from: data)
        XCTAssertEqual(decoded, pttConfig)
    }

    func testShortcutManagerRecordingState() {
        let manager = ShortcutManager.shared
        XCTAssertFalse(manager.isRecording)

        manager.startRecording()
        XCTAssertTrue(manager.isRecording)

        manager.cancelRecording()
        XCTAssertFalse(manager.isRecording)
    }

    func testDictationEngineInitializationAndLocale() {
        let engine = DictationEngine()
        let key = "DictadoApliArte.LocaleIdentifier"
        let previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        XCTAssertFalse(engine.isRecording, "El motor no debe iniciar grabando")
        engine.cancelRecording()
        XCTAssertFalse(engine.isRecording, "El motor debe permanecer inactivo tras cancelar")

        engine.setLocale("es-ES")
        XCTAssertEqual(engine.currentLocaleIdentifier, "es-ES")

        engine.setLocale("en-US")
        XCTAssertEqual(engine.currentLocaleIdentifier, "en-US")
    }

    func testPermissionPromptInfoPropertiesAndSignature() {
        let prompt = PermissionPromptInfo(
            appName: "SecurityAgent",
            bundleIdentifier: "com.apple.SecurityAgent",
            windowTitle: "Acceso a la accesibilidad",
            messageText: "DictadoApliArte quiere controlar este ordenador",
            buttonTitles: ["Abrir Ajustes del Sistema", "Denegar"]
        )

        XCTAssertEqual(prompt.appName, "SecurityAgent")
        XCTAssertEqual(prompt.bundleIdentifier, "com.apple.SecurityAgent")
        XCTAssertEqual(prompt.windowTitle, "Acceso a la accesibilidad")
        XCTAssertEqual(prompt.messageText, "DictadoApliArte quiere controlar este ordenador")
        XCTAssertEqual(prompt.buttonTitles.count, 2)
        XCTAssertTrue(prompt.buttonTitles.contains("Denegar"))
        XCTAssertTrue(prompt.signature.contains("SecurityAgent"))
        XCTAssertTrue(prompt.signature.contains("Acceso a la accesibilidad"))
    }

    func testSystemPermissionWatcherConfiguration() {
        let watcher = SystemPermissionWatcher.shared
        XCTAssertTrue(watcher.systemAgentBundleIDs.contains("com.apple.SecurityAgent"))
        XCTAssertTrue(watcher.systemAgentBundleIDs.contains("com.apple.CoreAuthUI"))

        // Verificar patrones en español e inglés
        XCTAssertTrue(watcher.permissionPatterns.contains("quiere acceder"))
        XCTAssertTrue(watcher.permissionPatterns.contains("would like to access"))
        XCTAssertTrue(watcher.permissionPatterns.contains("funciones de accesibilidad"))

        // Comprobar inicio y parada limpia sin fugas de temporizador
        watcher.startMonitoring(interval: 10.0)
        XCTAssertTrue(watcher.isMonitoring)

        watcher.stopMonitoring()
        XCTAssertFalse(watcher.isMonitoring)
    }

    func testStatusBarVisualStatePriorityAndSymbols() {
        XCTAssertEqual(
            StatusBarController.VisualState.resolve(isRecording: false, isProcessing: false, isSpeaking: false),
            .idle
        )
        XCTAssertEqual(
            StatusBarController.VisualState.resolve(isRecording: false, isProcessing: false, isSpeaking: true),
            .speaking
        )
        XCTAssertEqual(
            StatusBarController.VisualState.resolve(isRecording: false, isProcessing: true, isSpeaking: true),
            .processing
        )
        XCTAssertEqual(
            StatusBarController.VisualState.resolve(isRecording: true, isProcessing: true, isSpeaking: true),
            .recording
        )
        XCTAssertEqual(StatusBarController.VisualState.idle.symbolName, "mic.fill")
        XCTAssertEqual(StatusBarController.VisualState.recording.symbolName, "waveform")
        XCTAssertEqual(StatusBarController.VisualState.speaking.symbolName, "speaker.wave.2.fill")
    }

    func testCompactPillHasNoIdleShortcutLabelAndMenuBarIncludesAllRequiredControls() {
        let controller = PillViewController()
        controller.loadView()

        let stack = controller.view.subviews.compactMap { $0 as? NSStackView }.first
        XCTAssertNotNil(stack)
        let visibleIdleViews = stack?.arrangedSubviews.filter { !$0.isHidden } ?? []
        XCTAssertEqual(visibleIdleViews.count, 5, "Idle pill must show only [dot, mic, speaker, speed, gear]")
        let visibleTextOnlyButtons = visibleIdleViews
            .compactMap { $0 as? NSButton }
            .filter { $0.image == nil }
            .map(\.title)
        XCTAssertEqual(visibleTextOnlyButtons, [ClipboardSpeaker.shared.speed.label])

        var isPillVisible = true
        controller.isPillVisibleProvider = { isPillVisible }

        let visibleMenu = controller.makeSettingsMenu(includePillToggle: true)
        let visibleTitles = visibleMenu.items.map(\.title)
        XCTAssertEqual(visibleTitles.first, "Ocultar pastilla flotante")
        XCTAssertTrue(visibleTitles.contains("Leer portapapeles"))
        XCTAssertTrue(visibleTitles.contains("Velocidad de lectura"))
        XCTAssertTrue(visibleTitles.contains("Voz de lectura (español)"))
        XCTAssertTrue(visibleTitles.contains("Sonidos de dictado"))
        XCTAssertTrue(visibleTitles.contains("Abrir al iniciar sesión"))
        XCTAssertTrue(visibleTitles.contains("Salir de Dictado ApliArte"))
        XCTAssertTrue(visibleTitles.contains { $0.hasPrefix("MODO DE ACTIVACIÓN (") })

        let speedSubmenu = visibleMenu.items.first { $0.title == "Velocidad de lectura" }?.submenu
        XCTAssertEqual(speedSubmenu?.items.count, 3)

        let voiceSubmenu = visibleMenu.items.first { $0.title == "Voz de lectura (español)" }?.submenu
        XCTAssertEqual(voiceSubmenu?.items.first?.title, "Automática")

        isPillVisible = false
        let hiddenMenu = controller.makeSettingsMenu(includePillToggle: true)
        XCTAssertEqual(hiddenMenu.items.first?.title, "Mostrar pastilla flotante")
    }

}
