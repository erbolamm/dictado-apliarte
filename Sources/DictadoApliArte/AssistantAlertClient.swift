import Foundation

/// Delivers a permission notification to an explicitly configured local receiver.
struct AssistantAlertClient {
    var session: URLSession = URLSession(configuration: .ephemeral)

    @discardableResult
    func send(_ event: DesktopEvent, to endpoint: URL) async -> Bool {
        guard AssistantAlertSettings.localEndpoint(from: endpoint.absoluteString) != nil else { return false }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 3

        do {
            request.httpBody = try JSONEncoder().encode(event)
            let (_, response) = try await session.data(for: request, delegate: NoAlertRedirects())
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }
}

private final class NoAlertRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
