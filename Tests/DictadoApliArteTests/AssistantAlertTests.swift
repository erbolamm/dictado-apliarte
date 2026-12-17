import Foundation
import XCTest
@testable import DictadoApliArte

final class AssistantAlertTests: XCTestCase {
    private var temporarySuites: [String] = []

    override func tearDown() {
        TestUserDefaults.cleanUp(suites: &temporarySuites)
        super.tearDown()
    }

    func testFreshSettingsDefaultOffAndToggleGatesEveryNewSend() async throws {
        let defaults = try TestUserDefaults.makeSuite(prefix: "DictadoApliArteTests.AssistantAlert", tracking: &temporarySuites)
        let settings = AssistantAlertSettings(defaults: defaults)
        XCTAssertFalse(settings.isEnabled)
        XCTAssertEqual(settings.endpointText, "")
        XCTAssertNil(settings.endpoint)

        let endpoint = URL(string: "http://127.0.0.1:9876/test/\(UUID().uuidString)")!
        XCTAssertTrue(settings.setEndpoint(endpoint.absoluteString))
        let requests = AlertRequestLog()
        AlertTestProtocol.register(requests, for: endpoint)
        defer { AlertTestProtocol.unregister(endpoint) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AlertTestProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let sentinel = SentinelManager(alertClient: AssistantAlertClient(session: session), settings: settings)
        let prompt = makePrompt()

        let disabled = await sentinel.reportPermissionDialog(prompt)
        XCTAssertFalse(disabled)
        XCTAssertTrue(requests.entries.isEmpty)

        settings.isEnabled = true
        XCTAssertTrue(AssistantAlertSettings(defaults: defaults).isEnabled)
        let enabled = await sentinel.reportPermissionDialog(prompt)
        XCTAssertTrue(enabled)
        let request = try XCTUnwrap(requests.entries.first)
        XCTAssertEqual(requests.entries.count, 1)
        XCTAssertEqual(request.url, endpoint)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.contentType, "application/json")

        let event = try JSONDecoder().decode(DesktopEvent.self, from: request.body)
        XCTAssertEqual(event.tipo, "solicitud_permiso_sistema")
        XCTAssertEqual(event.nivel, "alerta")
        XCTAssertEqual(event.mensaje,
                       "Diálogo de permisos detectado en macOS (Editor): «El editor solicita acceso a la carpeta.» [Opciones en pantalla: Permitir, Denegar]. Revisa la solicitud en el Mac, en persona o mediante escritorio remoto, antes de autorizarla.")
        XCTAssertFalse(event.mensaje.contains("\u{1F4E2}"))
        XCTAssertEqual(event.detalles?["bundle_id"], "org.example.editor")
        XCTAssertEqual(event.detalles?["botones"], "Permitir, Denegar")

        settings.isEnabled = false
        let disabledAgain = await sentinel.reportPermissionDialog(prompt)
        XCTAssertFalse(disabledAgain)
        XCTAssertEqual(requests.entries.count, 1)
    }

    func testEndpointValidationPersistsOnlyLoopbackDestinations() throws {
        let defaults = try TestUserDefaults.makeSuite(prefix: "DictadoApliArteTests.AssistantAlert", tracking: &temporarySuites)
        let settings = AssistantAlertSettings(defaults: defaults)
        for endpoint in ["https://localhost:9443/receive?source=mac", "http://[::1]:9876/notify"] {
            XCTAssertTrue(settings.setEndpoint(endpoint))
            XCTAssertEqual(AssistantAlertSettings(defaults: defaults).endpoint?.absoluteString, endpoint)
        }
        let last = settings.endpoint
        for rejected in [
            "https://example.test/receive", "http://localhost.example.test/receive",
            "http://user@localhost/notify", "http://localhost:65536/notify",
            "http://127.0.0.1/notify#fragment", "file:///tmp/notify", "localhost:9876/notify"
        ] {
            XCTAssertFalse(settings.setEndpoint(rejected), rejected)
            XCTAssertEqual(settings.endpoint, last)
        }
    }

    func testNonSuccessResponseDoesNotCountAsDelivery() async throws {
        let defaults = try TestUserDefaults.makeSuite(prefix: "DictadoApliArteTests.AssistantAlert", tracking: &temporarySuites)
        let settings = AssistantAlertSettings(defaults: defaults)
        let endpoint = URL(string: "http://localhost:9876/test/\(UUID().uuidString)")!
        XCTAssertTrue(settings.setEndpoint(endpoint.absoluteString))
        settings.isEnabled = true
        let requests = AlertRequestLog(status: 503)
        AlertTestProtocol.register(requests, for: endpoint)
        defer { AlertTestProtocol.unregister(endpoint) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AlertTestProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let sentinel = SentinelManager(alertClient: AssistantAlertClient(session: session), settings: settings)
        let result = await sentinel.reportPermissionDialog(makePrompt())
        XCTAssertFalse(result)
        XCTAssertEqual(requests.entries.count, 1)
    }

    private func makePrompt() -> PermissionPromptInfo {
        PermissionPromptInfo(appName: "Editor", bundleIdentifier: "org.example.editor",
                             windowTitle: "Acceso a carpeta",
                             messageText: "El editor solicita acceso a la carpeta.",
                             buttonTitles: ["Permitir", "Denegar"])
    }
}

private final class AlertRequestLog {
    struct Entry {
        let url: URL?
        let method: String?
        let contentType: String?
        let body: Data
    }

    let status: Int
    private let lock = NSLock()
    private var recorded: [Entry] = []

    init(status: Int = 204) { self.status = status }

    var entries: [Entry] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func append(_ entry: Entry) {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(entry)
    }
}

private final class AlertTestProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var recorders: [URL: AlertRequestLog] = [:]

    static func register(_ recorder: AlertRequestLog, for endpoint: URL) {
        lock.lock()
        defer { lock.unlock() }
        recorders[endpoint] = recorder
    }

    static func unregister(_ endpoint: URL) {
        lock.lock()
        defer { lock.unlock() }
        recorders.removeValue(forKey: endpoint)
    }

    private static func recorder(for endpoint: URL) -> AlertRequestLog? {
        lock.lock()
        defer { lock.unlock() }
        return recorders[endpoint]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let recorder = Self.recorder(for: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        recorder.append(.init(url: url, method: request.httpMethod,
                              contentType: request.value(forHTTPHeaderField: "Content-Type"), body: requestBody()))
        let response = HTTPURLResponse(url: url, statusCode: recorder.status,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func requestBody() -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var count = stream.read(&buffer, maxLength: buffer.count)
        while count > 0 {
            body.append(contentsOf: buffer.prefix(count))
            count = stream.read(&buffer, maxLength: buffer.count)
        }
        return body
    }

    override func stopLoading() {}
}
