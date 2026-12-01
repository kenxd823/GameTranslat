import Foundation
import Network

/// Lightweight loopback HTTP server on 127.0.0.1:49281 inside the Main App.
/// Allows BroadcastExtension to fetch ROI settings and push cropped JPEG frames
/// even when installed with a Free Apple ID (where iOS strips App Group entitlements).
final class LocalIPCServer {
    static let port: UInt16 = 49281

    var onSettingsRequest: (() -> Data)?
    var onStatusChange: ((Bool) -> Void)?
    var onFrameReceived: ((Data, Int, Int, Int) -> Void)?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.gametranslate.localipc", qos: .userInitiated)
    private(set) var isRunning: Bool = false

    func start() {
        if listener != nil { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            guard let nwPort = NWEndpoint.Port(rawValue: Self.port) else { return }

            let newListener = try NWListener(using: params, on: nwPort)
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.isRunning = true
                case .failed, .cancelled:
                    self?.isRunning = false
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            self.isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, accumulated: Data())
    }

    private func receiveRequest(on connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }

            var buffer = accumulated
            if let chunk = data, !chunk.isEmpty {
                buffer.append(chunk)
            }

            // Cap buffer to 2 MB to stay completely safe
            if buffer.count > 2 * 1024 * 1024 {
                self.sendResponse(on: connection, status: "413 Payload Too Large", body: Data())
                return
            }

            if let separatorRange = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: 0..<separatorRange.lowerBound)
                let bodyStart = separatorRange.upperBound
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                let parsed = self.parseHeaders(headerText)

                let availableBody = buffer.count - bodyStart
                if availableBody >= parsed.contentLength || isComplete || error != nil {
                    let endIdx = min(buffer.count, bodyStart + parsed.contentLength)
                    let bodyData = (parsed.contentLength > 0 && endIdx > bodyStart)
                        ? buffer.subdata(in: bodyStart..<endIdx)
                        : Data()
                    self.route(method: parsed.method, path: parsed.path, headers: parsed.headers, body: bodyData, connection: connection)
                    return
                }
            }

            if isComplete || error != nil {
                connection.cancel()
                return
            }

            self.receiveRequest(on: connection, accumulated: buffer)
        }
    }

    private struct ParsedHTTPHeaders {
        let method: String
        let path: String
        let headers: [String: String]
        let contentLength: Int
    }

    private func parseHeaders(_ raw: String) -> ParsedHTTPHeaders {
        let lines = raw.components(separatedBy: "\r\n")
        let requestLineParts = (lines.first ?? "").split(separator: " ")
        let method = requestLineParts.count > 0 ? String(requestLineParts[0]) : "GET"
        let path = requestLineParts.count > 1 ? String(requestLineParts[1]) : "/"

        var map: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                map[key] = value
            }
        }
        let contentLength = Int(map["content-length"] ?? "0") ?? 0
        return ParsedHTTPHeaders(method: method, path: path, headers: map, contentLength: contentLength)
    }

    private func route(
        method: String,
        path: String,
        headers: [String: String],
        body: Data,
        connection: NWConnection
    ) {
        switch (method, path) {
        case ("GET", "/settings"):
            let payload = onSettingsRequest?() ?? Data("{}".utf8)
            sendResponse(on: connection, status: "200 OK", contentType: "application/json", body: payload)

        case ("POST", "/status"):
            let stateText = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let active = (stateText == "started")
            onStatusChange?(active)
            sendResponse(on: connection, status: "200 OK", body: Data("ok".utf8))

        case ("POST", "/frame"):
            let seq = Int(headers["x-seq"] ?? "0") ?? 0
            let width = Int(headers["x-width"] ?? "0") ?? 0
            let height = Int(headers["x-height"] ?? "0") ?? 0
            if !body.isEmpty {
                onFrameReceived?(body, seq, width, height)
            }
            sendResponse(on: connection, status: "200 OK", body: Data("ok".utf8))

        default:
            sendResponse(on: connection, status: "200 OK", body: Data("GameTranslate LocalIPC".utf8))
        }
    }

    private func sendResponse(
        on connection: NWConnection,
        status: String,
        contentType: String = "text/plain",
        body: Data
    ) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
