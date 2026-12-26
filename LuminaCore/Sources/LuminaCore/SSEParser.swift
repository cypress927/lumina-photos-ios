import Foundation

public struct RawSSEEvent: Equatable, Sendable {
    public let event: String
    public let data: String

    public init(event: String, data: String) {
        self.event = event
        self.data = data
    }
}

/// Line-by-line SSE parser that emits complete events on blank line boundaries.
public struct SSELineParser: Sendable {
    private var currentEvent: String = "message"
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(line rawLine: String) -> RawSSEEvent? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

        if line.isEmpty {
            guard !dataLines.isEmpty else {
                currentEvent = "message"
                return nil
            }
            let event = RawSSEEvent(event: currentEvent, data: dataLines.joined(separator: "\n"))
            currentEvent = "message"
            dataLines.removeAll(keepingCapacity: true)
            return event
        }

        if line.hasPrefix(":") {
            // Keep-alive comment (e.g. `: ping`)
            return nil
        }

        if let colonIdx = line.firstIndex(of: ":") {
            let field = String(line[..<colonIdx])
            var value = String(line[line.index(after: colonIdx)...])
            if value.hasPrefix(" ") {
                value.removeFirst()
            }
            switch field {
            case "event":
                currentEvent = value
            case "data":
                dataLines.append(value)
            default:
                break
            }
        }
        return nil
    }

    public static func decodeLuminaEvent(_ raw: RawSSEEvent) -> LuminaServerEvent? {
        guard let data = raw.data.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        switch raw.event {
        case "pipeline":
            if let status = try? decoder.decode(PipelineStatus.self, from: data) {
                return .pipeline(status)
            }
        case "photo_added":
            if let ev = try? decoder.decode(PhotoAddedEvent.self, from: data) {
                return .photoAdded(ev)
            }
        case "backup":
            if let prog = try? decoder.decode(BackupProgress.self, from: data) {
                return .backup(prog)
            }
        default:
            break
        }
        return nil
    }
}
