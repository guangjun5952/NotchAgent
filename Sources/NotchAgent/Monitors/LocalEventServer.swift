import Foundation
import Network

struct IncomingHookEvent: Decodable {
    let agent: String?
    let event: String?
    let sessionId: String?
    let cwd: String?
    let project: String?
    let toolName: String?
    let step: String?
    let message: String?
    let progress: Double?
    let terminal: String?
    let pid: Int32?

    enum CodingKeys: String, CodingKey {
        case agent, event, cwd, project, step, message, progress, terminal, pid
        case sessionId = "session_id"
        case toolName = "tool_name"
    }
}

final class LocalEventServer {
    static let defaultPort: UInt16 = 47891

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.guangjun.notchagent.http", qos: .utility)
    private let onEvent: (IncomingHookEvent) -> Void

    init(onEvent: @escaping (IncomingHookEvent) -> Void) {
        self.onEvent = onEvent
    }

    func start() {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let port = NWEndpoint.Port(rawValue: Self.defaultPort) else { return }
            let listener = try NWListener(using: params, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            listener.stateUpdateHandler = { state in
                if case .failed(let err) = state {
                    NSLog("[NotchAgent] LocalEventServer failed: \(err.localizedDescription)")
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("[NotchAgent] Failed to start LocalEventServer: \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveFullRequest(connection: connection, buffer: Data())
    }

    private func receiveFullRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            let headerDelimiter = Data("\r\n\r\n".utf8)
            if let range = accumulated.range(of: headerDelimiter) {
                let headerData = accumulated[..<range.lowerBound]
                let bodyData = accumulated[range.upperBound...]
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let expectedLength = self.parseContentLength(headerStr)

                if bodyData.count >= expectedLength || isComplete || error != nil {
                    self.processHTTPRequest(header: headerStr, body: Data(bodyData), connection: connection)
                    return
                }
            } else if isComplete || error != nil {
                connection.cancel()
                return
            }

            self.receiveFullRequest(connection: connection, buffer: accumulated)
        }
    }

    private func parseContentLength(_ header: String) -> Int {
        for line in header.split(separator: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                return Int(val) ?? 0
            }
        }
        return 0
    }

    private func processHTTPRequest(header: String, body: Data, connection: NWConnection) {
        let firstLine = header.split(separator: "\r\n").first ?? ""
        if firstLine.hasPrefix("GET /health") {
            sendResponse(connection: connection, status: "200 OK", body: "{\"ok\":true}")
            return
        }

        if firstLine.hasPrefix("POST /event"), !body.isEmpty {
            if let decoded = try? JSONDecoder().decode(IncomingHookEvent.self, from: body) {
                onEvent(decoded)
                sendResponse(connection: connection, status: "200 OK", body: "{\"received\":true}")
                return
            }
        }

        sendResponse(connection: connection, status: "400 Bad Request", body: "{\"error\":\"invalid payload\"}")
    }

    private func sendResponse(connection: NWConnection, status: String, body: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
