import Foundation
import Network

struct IncomingHookEvent: Decodable {
    let agent: String?
    let event: String?
    let sessionId: String?
    let cwd: String?
    let project: String?
    let toolName: String?
    let toolInputSummary: String?
    let step: String?
    let message: String?
    let replySummary: String?
    let filesSummary: String?
    let mediaPaths: [String]?
    let progress: Double?
    let terminal: String?
    let pid: Int32?
    let waitingKind: String?
    let choiceQuestion: String?
    let choiceOptions: [String]?

    enum CodingKeys: String, CodingKey {
        case agent, event, cwd, project, step, message, progress, terminal, pid
        case sessionId = "session_id"
        case toolName = "tool_name"
        case toolInputSummary = "tool_input_summary"
        case replySummary = "reply_summary"
        case filesSummary = "files_summary"
        case mediaPaths = "media_paths"
        case waitingKind = "waiting_kind"
        case choiceQuestion = "choice_question"
        case choiceOptions = "choice_options"
    }

    init(
        agent: String?,
        event: String?,
        sessionId: String?,
        cwd: String?,
        project: String?,
        toolName: String?,
        step: String?,
        message: String?,
        replySummary: String?,
        filesSummary: String?,
        mediaPaths: [String]?,
        progress: Double?,
        terminal: String?,
        pid: Int32?,
        toolInputSummary: String? = nil,
        waitingKind: String? = nil,
        choiceQuestion: String? = nil,
        choiceOptions: [String]? = nil
    ) {
        self.agent = agent
        self.event = event
        self.sessionId = sessionId
        self.cwd = cwd
        self.project = project
        self.toolName = toolName
        self.toolInputSummary = toolInputSummary
        self.step = step
        self.message = message
        self.replySummary = replySummary
        self.filesSummary = filesSummary
        self.mediaPaths = mediaPaths
        self.progress = progress
        self.terminal = terminal
        self.pid = pid
        self.waitingKind = waitingKind
        self.choiceQuestion = choiceQuestion
        self.choiceOptions = choiceOptions
    }
}

final class LocalEventServer {
    static let defaultPort: UInt16 = 47891

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.guangjun.notchagent.http", qos: .utility)
    private let onEvent: (IncomingHookEvent) -> Void
    private let onApprovalWait: (String, IncomingHookEvent) -> Void

    private struct PendingApproval {
        let connection: NWConnection
        let timeoutWorkItem: DispatchWorkItem
        let sessionKey: String?
    }

    private var pendingApprovals: [String: PendingApproval] = [:]

    init(
        onEvent: @escaping (IncomingHookEvent) -> Void,
        onApprovalWait: @escaping (String, IncomingHookEvent) -> Void = { _, _ in }
    ) {
        self.onEvent = onEvent
        self.onApprovalWait = onApprovalWait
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
        queue.async { [weak self] in
            guard let self else { return }
            for (_, pending) in self.pendingApprovals {
                pending.timeoutWorkItem.cancel()
                self.sendResponse(connection: pending.connection, status: "200 OK", body: "{\"decision\":\"cancelled\"}")
            }
            self.pendingApprovals.removeAll()
        }
        listener?.cancel()
        listener = nil
    }

    /// Resolves a blocking `/approval/wait` HTTP hook request from Feishu card button or swipe-reply.
    func resolveApproval(
        id: String,
        behavior: String,
        message: String? = nil,
        selectedChoice: String? = nil,
        completion: (@Sendable (Bool) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self, let pending = self.pendingApprovals.removeValue(forKey: id) else {
                completion?(false)
                return
            }
            pending.timeoutWorkItem.cancel()
            var obj: [String: Any] = ["decision": behavior]
            if let message, !message.isEmpty { obj["message"] = message }
            if let selectedChoice, !selectedChoice.isEmpty { obj["selected_choice"] = selectedChoice }
            let body: String
            if let d = try? JSONSerialization.data(withJSONObject: obj),
               let s = String(data: d, encoding: .utf8) {
                body = s
            } else {
                body = "{\"decision\":\"\(behavior)\"}"
            }
            self.sendResponse(connection: pending.connection, status: "200 OK", body: body)
            completion?(true)
        }
    }

    /// Cancels any pending remote approval for a session when the user already resolved it directly on Mac.
    func cancelPendingApprovals(forSessionKey sessionKey: String) {
        queue.async { [weak self] in
            guard let self else { return }
            let matchingIds = self.pendingApprovals
                .filter { $0.value.sessionKey == sessionKey }
                .map(\.key)
            for id in matchingIds {
                if let pending = self.pendingApprovals.removeValue(forKey: id) {
                    pending.timeoutWorkItem.cancel()
                    self.sendResponse(connection: pending.connection, status: "200 OK", body: "{\"decision\":\"resolved_locally\"}")
                }
            }
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveFullRequest(connection: connection, buffer: Data())
    }

    private func receiveFullRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 131072) { [weak self] data, _, isComplete, error in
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

        if firstLine.hasPrefix("POST /approval/wait"), !body.isEmpty {
            if let decoded = try? JSONDecoder().decode(IncomingHookEvent.self, from: body) {
                let approvalId = "apr-\(UUID().uuidString.prefix(8).lowercased())"
                let timeoutItem = DispatchWorkItem { [weak self] in
                    guard let self, let pending = self.pendingApprovals.removeValue(forKey: approvalId) else { return }
                    self.sendResponse(connection: pending.connection, status: "200 OK", body: "{\"decision\":\"timeout\"}")
                }
                pendingApprovals[approvalId] = PendingApproval(
                    connection: connection,
                    timeoutWorkItem: timeoutItem,
                    sessionKey: decoded.sessionId
                )
                queue.asyncAfter(deadline: .now() + 160, execute: timeoutItem)
                onApprovalWait(approvalId, decoded)
                return
            }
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
