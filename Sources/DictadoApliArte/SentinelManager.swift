import Foundation
import AVFoundation
import Speech
import ApplicationServices

/// Centinela ligero por eventos para vigilar permisos de accesibilidad, micrófono y reconocimiento de voz sin consumo de batería.
public final class SentinelManager {
    public static let shared = SentinelManager()

    private let alertClient: AssistantAlertClient
    private let settings: AssistantAlertSettings

    public convenience init() {
        self.init(alertClient: AssistantAlertClient(), settings: .shared)
    }

    init(alertClient: AssistantAlertClient, settings: AssistantAlertSettings) {
        self.alertClient = alertClient
        self.settings = settings
    }

    /// Comprueba si el permiso de accesibilidad para inyectar texto está concedido,
    /// con opción de disparar el diálogo oficial del sistema operativo.
    public func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    /// Comprueba si el permiso de micrófono está concedido.
    public func checkMicrophonePermission() -> Bool {
        return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Comprueba si el permiso de reconocimiento de voz está concedido.
    public func checkSpeechRecognitionPermission() -> Bool {
        return SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// Valida los permisos de forma pasiva en eventos clave (arranque, despertar, toque).
    public func evaluatePermissionsOnEvent(prompt: Bool = false) -> (accessibility: Bool, microphone: Bool, speech: Bool) {
        return (
            checkAccessibilityPermission(prompt: prompt),
            checkMicrophonePermission(),
            checkSpeechRecognitionPermission()
        )
    }

    /// Notifica el diálogo detectado sin realizar ninguna acción sobre él.
    @discardableResult
    public func reportPermissionDialog(_ prompt: PermissionPromptInfo) async -> Bool {
        guard settings.isEnabled, let endpoint = settings.endpoint else { return false }

        let buttons = prompt.buttonTitles.isEmpty ? "" : " [Opciones en pantalla: \(prompt.buttonTitles.joined(separator: ", "))]"
        let message = "Diálogo de permisos detectado en macOS (\(prompt.appName)): «\(prompt.messageText)»\(buttons). Revisa la solicitud en el Mac, en persona o mediante escritorio remoto, antes de autorizarla."

        let event = DesktopEvent(
            tipo: "solicitud_permiso_sistema",
            nivel: "alerta",
            mensaje: message,
            detalles: [
                "aplicacion": prompt.appName,
                "bundle_id": prompt.bundleIdentifier ?? "desconocido",
                "titulo": prompt.windowTitle,
                "mensaje": prompt.messageText,
                "botones": prompt.buttonTitles.joined(separator: ", ")
            ]
        )
        return await alertClient.send(event, to: endpoint)
    }
}
