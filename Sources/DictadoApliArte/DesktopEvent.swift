import Foundation

/// Evento de permisos que el receptor local puede leer como JSON.
public struct DesktopEvent: Codable, Equatable {
    public let nodo: String
    public let modulo: String
    public let tipo: String
    public let nivel: String
    public let mensaje: String
    public let timestamp: String
    public let detalles: [String: String]?

    public init(
        nodo: String = "mac",
        modulo: String = "dictado-apliarte",
        tipo: String,
        nivel: String = "aviso",
        mensaje: String,
        timestamp: Date = Date(),
        detalles: [String: String]? = nil
    ) {
        self.nodo = nodo
        self.modulo = modulo
        self.tipo = tipo
        self.nivel = nivel
        self.mensaje = mensaje

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.timestamp = formatter.string(from: timestamp)
        self.detalles = detalles
    }
}
