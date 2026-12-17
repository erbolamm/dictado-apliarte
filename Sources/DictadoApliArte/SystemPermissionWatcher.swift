import AppKit
import ApplicationServices
import Foundation

/// Información estructurada de un diálogo de permisos detectado en macOS.
public struct PermissionPromptInfo: Equatable {
    public let appName: String
    public let bundleIdentifier: String?
    public let windowTitle: String
    public let messageText: String
    public let buttonTitles: [String]
    public let timestamp: Date

    public init(
        appName: String,
        bundleIdentifier: String? = nil,
        windowTitle: String,
        messageText: String,
        buttonTitles: [String] = [],
        timestamp: Date = Date()
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
        self.messageText = messageText
        self.buttonTitles = buttonTitles
        self.timestamp = timestamp
    }

    public var signature: String {
        return "\(appName)|\(bundleIdentifier ?? "")|\(windowTitle)|\(messageText)"
    }
}

/// Centinela pasivo de diálogos de permisos del sistema macOS (TCC, SecurityAgent, carpetas protegidas).
///
/// Regla de seguridad:
/// El centinela es estrictamente observacional. Solo realiza lecturas pasivas mediante AXUIElementCopyAttributeValue.
/// NUNCA debe pulsar botones (Permitir/Denegar) ni ejecutar acciones automáticas en pantalla.
public final class SystemPermissionWatcher {
    public static let shared = SystemPermissionWatcher()

    public var onPromptDetected: ((PermissionPromptInfo) -> Void)?
    public private(set) var isMonitoring: Bool = false

    private var pollTimer: Timer?
    private var lastReportedSignature: String?
    private var lastReportedTime: Date = .distantPast
    private let alertDebounceInterval: TimeInterval = 180.0 // 3 minutos para el mismo diálogo abierto

    // Identificadores de agentes del sistema conocidos que muestran solicitudes de permisos
    public let systemAgentBundleIDs: Set<String> = [
        "com.apple.SecurityAgent",
        "com.apple.CoreAuthUI",
        "com.apple.universalaccessd",
        "com.apple.systemuiserver"
    ]

    // Patrones de texto en diálogos de permisos (español e inglés)
    public let permissionPatterns: [String] = [
        "quiere acceder",
        "desea acceder",
        "quiere controlar",
        "solicita acceso",
        "permitir que",
        "funciones de accesibilidad",
        "grabación de pantalla",
        "acceso a la carpeta",
        "desea modificar",
        "would like to access",
        "wants to access",
        "wants to control",
        "requests access",
        "permission",
        "accessibility",
        "screen recording",
        "keystroke receiving"
    ]

    public init() {}

    deinit {
        stopMonitoring()
    }

    /// Inicia la monitorización reactiva y por eventos pasivos.
    public func startMonitoring(interval: TimeInterval = 3.5) {
        guard !isMonitoring else { return }
        isMonitoring = true

        // 1. Suscripción a eventos de activación de aplicaciones en el espacio de trabajo
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleApplicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        // 2. Temporizador pasivo ligero (3.5 segundos con tolerancia para 0% CPU en reposo)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.checkActiveDialogs()
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        self.pollTimer = timer

        NSLog("[DictadoApliArte] SystemPermissionWatcher iniciado (monitorización pasiva de permisos del sistema).")
    }

    /// Detiene la monitorización.
    public func stopMonitoring() {
        guard isMonitoring else { return }
        isMonitoring = false

        NSWorkspace.shared.notificationCenter.removeObserver(self)
        pollTimer?.invalidate()
        pollTimer = nil
        lastReportedSignature = nil

        NSLog("[DictadoApliArte] SystemPermissionWatcher detenido.")
    }

    @objc private func handleApplicationActivated(_ notification: Notification) {
        // Al activarse una app, comprobar si es un SecurityAgent o similar
        checkActiveDialogs()
    }

    /// Escanea las aplicaciones activas y ventanas modales en busca de diálogos de permisos del sistema.
    public func checkActiveDialogs() {
        // Comprobar aplicaciones del sistema conocidas que se encuentren en ejecución
        let runningApps = NSWorkspace.shared.runningApplications

        // 1. Prioridad: Procesos del sistema específicos de seguridad (SecurityAgent, etc.)
        for app in runningApps where systemAgentBundleIDs.contains(app.bundleIdentifier ?? "") {
            if let prompt = inspectApplicationForPrompt(app) {
                handleDetectedPrompt(prompt)
                return
            }
        }

        // 2. Inspeccionar la aplicación en primer plano si tiene ventanas modales/hojas de permiso
        if let frontApp = NSWorkspace.shared.frontmostApplication {
            // Ignorar la propia app de Dictado ApliArte
            if frontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
                if let prompt = inspectApplicationForPrompt(frontApp) {
                    handleDetectedPrompt(prompt)
                    return
                }
            }
        }

        // Si no hay ningún diálogo activo, resetear la firma para que el próximo dispare inmediatamente
        lastReportedSignature = nil
    }

    /// Inspecciona pasivamente una aplicación mediante AXUIElement para detectar cuadros de diálogo de permisos.
    public func inspectApplicationForPrompt(_ app: NSRunningApplication) -> PermissionPromptInfo? {
        let pid = app.processIdentifier
        let axApp = AXUIElementCreateApplication(pid)

        var windowsValue: AnyObject?
        let result = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsValue)
        guard result == .success, let windows = windowsValue as? [AXUIElement], !windows.isEmpty else {
            return nil
        }

        let appName = app.localizedName ?? app.bundleIdentifier ?? "Proceso (\(pid))"

        for window in windows {
            var titleValue: AnyObject?
            _ = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue)
            let windowTitle = (titleValue as? String) ?? ""

            // Extraer textos estáticos y botones del árbol de la ventana
            var extractedTexts: [String] = []
            var extractedButtons: [String] = []
            extractUIContent(from: window, texts: &extractedTexts, buttons: &extractedButtons, depth: 0)

            let fullText = ([windowTitle] + extractedTexts).joined(separator: " ")
            let lowerText = fullText.lowercased()

            // Comprobar si el diálogo coincide con patrones de solicitud de permisos
            let isSecurityAgent = systemAgentBundleIDs.contains(app.bundleIdentifier ?? "")
            let matchesPermission = permissionPatterns.contains { lowerText.contains($0) }

            if isSecurityAgent || matchesPermission {
                let description = extractedTexts.isEmpty ? windowTitle : extractedTexts.joined(separator: " - ")
                return PermissionPromptInfo(
                    appName: appName,
                    bundleIdentifier: app.bundleIdentifier,
                    windowTitle: windowTitle.isEmpty ? "Permiso del sistema" : windowTitle,
                    messageText: description.isEmpty ? "Solicitud de autorización en pantalla" : description,
                    buttonTitles: extractedButtons,
                    timestamp: Date()
                )
            }
        }

        return nil
    }

    /// Recorre pasivamente el árbol AX para extraer texto y títulos de botones sin interactuar.
    private func extractUIContent(from element: AXUIElement, texts: inout [String], buttons: inout [String], depth: Int) {
        guard depth < 6 else { return } // Límite de profundidad para evitar ciclos

        var roleValue: AnyObject?
        _ = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue)
        let role = (roleValue as? String) ?? ""

        if role == "AXStaticText" {
            var val: AnyObject?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &val) == .success,
               let str = val as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                texts.append(str.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } else if role == "AXButton" {
            var titleVal: AnyObject?
            if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleVal) == .success,
               let str = titleVal as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                buttons.append(str.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        var childrenValue: AnyObject?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
           let children = childrenValue as? [AXUIElement] {
            for child in children {
                extractUIContent(from: child, texts: &texts, buttons: &buttons, depth: depth + 1)
            }
        }
    }

    private func handleDetectedPrompt(_ prompt: PermissionPromptInfo) {
        let now = Date()
        let sig = prompt.signature

        if sig == lastReportedSignature && now.timeIntervalSince(lastReportedTime) < alertDebounceInterval {
            return // Ignorar repeticiones frecuentes mientras el diálogo siga abierto
        }

        lastReportedSignature = sig
        lastReportedTime = now

        NSLog("[DictadoApliArte] ¡Diálogo de permiso detectado! App: \(prompt.appName), Mensaje: \(prompt.messageText)")
        onPromptDetected?(prompt)
    }
}
