import ServiceManagement

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

struct LaunchAtLoginManager {
    enum Notice: Equatable {
        case approvalRequired
        case serviceUnavailable
        case couldNotEnable
        case couldNotDisable

        var title: String {
            self == .approvalRequired ? "Falta aprobar" : "Error de inicio"
        }

        var message: String {
            switch self {
            case .approvalRequired:
                return "macOS necesita tu aprobación. Ve a Ajustes del Sistema → General → Ítems de inicio y activa Dictado ApliArte."
            case .serviceUnavailable:
                return "macOS no encuentra el ítem de inicio. Abre la aplicación instalada y vuelve a intentarlo."
            case .couldNotEnable:
                return "No se pudo activar la apertura al iniciar sesión. Revisa los Ítems de inicio en Ajustes del Sistema."
            case .couldNotDisable:
                return "No se pudo desactivar la apertura al iniciar sesión. Revisa los Ítems de inicio en Ajustes del Sistema."
            }
        }
    }

    private let service: any LoginItemService

    init(service: any LoginItemService = SMAppService.mainApp) {
        self.service = service
    }

    var isEnabled: Bool { service.status == .enabled }

    func toggle() -> Notice? {
        switch service.status {
        case .enabled:
            do {
                try service.unregister()
                switch service.status {
                case .notRegistered, .notFound: return nil
                default: return .couldNotDisable
                }
            } catch {
                return .couldNotDisable
            }
        case .notRegistered, .notFound:
            do {
                try service.register()
            } catch {
                switch service.status {
                case .requiresApproval: return .approvalRequired
                case .notFound: return .serviceUnavailable
                default: return .couldNotEnable
                }
            }
            switch service.status {
            case .enabled: return nil
            case .requiresApproval: return .approvalRequired
            case .notFound: return .serviceUnavailable
            default: return .couldNotEnable
            }
        case .requiresApproval:
            // macOS ya conoce el ítem; volver a registrarlo no concede la aprobación.
            return .approvalRequired
        @unknown default:
            return .serviceUnavailable
        }
    }
}
