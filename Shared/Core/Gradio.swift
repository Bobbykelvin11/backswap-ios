import Foundation
// Gradio "call" API helpers (same code as GridSplit AI Expand, verified live).

/// A small JSON value, used to build Gradio requests and read Gradio answers (no Foundation-only types, so it is tested on Linux).
public indirect enum JSONValue: Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public static func parse(_ text: String) -> JSONValue? {
        guard let d = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: d)
    }

    public func encodedString() -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        guard let d = try? e.encode(self), let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public subscript(index: Int) -> JSONValue? {
        if case .array(let a) = self, index >= 0, index < a.count { return a[index] }
        return nil
    }

    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var objectValue: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
}

/// One server-sent event from GET /gradio_api/call/<fn>/<event_id>.
public struct SSEEvent: Equatable {
    public var event: String
    public var data: String
    public init(event: String, data: String) { self.event = event; self.data = data }
}

public enum GradioOutcome: Equatable {
    case complete(JSONValue)
    case error(String)
}

/// Reads the Gradio 4/5/6 "call" stream: lines of "event: X" and "data: Y" (blank lines between events are optional, because
/// line readers often drop them). Events: generating, heartbeat, complete, error.
public struct GradioSSEParser {
    private var event: String = "message"
    private var dataLines: [String] = []
    public private(set) var events: [SSEEvent] = []
    public private(set) var outcome: GradioOutcome?

    public init() {}

    /// Feeds one line (without the newline). Returns the outcome once the stream says complete or error.
    @discardableResult
    public mutating func feed(line raw: String) -> GradioOutcome? {
        let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        if line.isEmpty { flush(); return outcome }
        if line.hasPrefix(":") { return outcome }   // comment / keep-alive
        if line.hasPrefix("event:") {
            flush()
            event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
        } else if line.hasPrefix("data:") {
            var v = String(line.dropFirst(5))
            if v.hasPrefix(" ") { v.removeFirst() }
            dataLines.append(v)
            // Gradio puts each event's data on one line; finish the terminal events right away.
            if event == "complete" || event == "error" { flush() }
        }
        return outcome
    }

    public mutating func finish() -> GradioOutcome? { flush(); return outcome }

    private mutating func flush() {
        guard !dataLines.isEmpty else { return }
        let data = dataLines.joined(separator: "\n")
        dataLines = []
        events.append(SSEEvent(event: event, data: data))
        guard outcome == nil else { return }
        switch event {
        case "complete":
            outcome = .complete(JSONValue.parse(data) ?? .string(data))
        case "error":
            outcome = .error(GradioSSEParser.errorMessage(from: data))
        default:
            break
        }
    }

    /// Gradio sends error data as null, a bare string, or {"error": "...", "title": "..."}.
    public static func errorMessage(from data: String) -> String {
        let t = data.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == "null" { return "The AI Space stopped with an error (it may be busy or restarting)." }
        if let j = JSONValue.parse(t) {
            if let s = j.stringValue { return s }
            if let s = j["error"]?.stringValue { return s }
            if let s = j["message"]?.stringValue { return s }
        }
        return t
    }

    /// Whole-text helper (tests, and servers that close the stream at once).
    public static func parse(_ text: String) -> (events: [SSEEvent], outcome: GradioOutcome?) {
        var p = GradioSSEParser()
        for l in text.components(separatedBy: "\n") { p.feed(line: l) }
        _ = p.finish()
        return (p.events, p.outcome)
    }
}
