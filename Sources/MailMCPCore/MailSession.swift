import Foundation

public struct MailSession: Sendable {
    public let connection: any MailConnection
    public let eventTimeout: Duration

    public init(connection: any MailConnection, eventTimeout: Duration = Configuration.eventTimeLimit) {
        self.connection = connection
        self.eventTimeout = eventTimeout
    }

    enum Outcome: Sendable {
        case value(EventValue)
        case failed(EventFailure)
    }

    func failure(_ failure: EventFailure, writes: Bool) -> ToolError {
        .mailEventFailed(
            number: failure.number, text: failure.message ?? "", timedOut: failure.number == EventFailure.timedOut,
            mayHaveChanged: writes)
    }

    @discardableResult
    func send(_ event: ScriptEvent) async throws -> EventValue {
        try await connection.send(event, timeout: eventTimeout)
    }

    func outcome(of target: Specifier) async throws -> Outcome {
        do {
            return .value(try await get(target))
        } catch let failure as EventFailure where !failure.mailIsLost {
            return .failed(failure)
        }
    }

    func get(_ target: Specifier) async throws -> EventValue {
        try await send(MailTerms.Commands.get.event(direct: .specifier(target)))
    }

    func read(_ name: String, _ code: Code, of target: Specifier) async throws -> EventValue {
        switch try await outcome(of: target.property(code)) {
        case .value(let value): return value
        case .failed(let failure): throw ToolError.readFailed(property: name, number: failure.number, detail: failure.message)
        }
    }

    func read(_ term: PropertyTerm, of target: Specifier) async throws -> EventValue {
        try await read(term.name, term.code, of: target)
    }

    func column(_ term: PropertyTerm, of elements: Specifier) async throws -> [EventValue] {
        let reply = try await read(term, of: elements)
        return reply.listValue ?? (reply.isMissing ? [] : [reply])
    }

    func set(_ code: Code, of target: Specifier, to value: EventValue) async throws {
        try await send(MailTerms.Commands.set.event(direct: .specifier(target.property(code)), [("to", value)]))
    }

    func count(_ kind: Code, of container: Specifier) async throws -> Int {
        let reply = try await send(MailTerms.Commands.count.event(direct: .specifier(container), [("each", .type(kind))]))
        guard let total = reply.integerValue else {
            throw ToolError.unexpectedReply(property: "count", found: reply.typeName)
        }
        return total
    }

    func countMatching(_ elements: Specifier) async throws -> Int {
        do {
            let reply = try await send(MailTerms.Commands.count.event(direct: .specifier(elements)))
            guard let total = reply.integerValue else {
                throw ToolError.unexpectedReply(property: "count", found: reply.typeName)
            }
            return total
        } catch let failure as EventFailure where failure.number == EventFailure.noSuchObject {
            return 0
        }
    }

    func specifiers(of reply: EventValue) throws -> [Specifier] {
        switch reply {
        case .missing: return []
        case .specifier(let found): return [found]
        case .list(let items): return try items.flatMap { try specifiers(of: $0) }
        default: throw ToolError.unexpectedReply(property: "an object reference", found: reply.typeName)
        }
    }

    func resolve(_ kind: Code, in container: Specifier, where test: Test) async throws -> [Specifier] {
        do {
            return try specifiers(of: try await get(container.whose(kind, test)))
        } catch let failure as EventFailure where failure.isLookupMiss {
            return []
        }
    }

    func lookup(_ target: Specifier) async throws -> Specifier? {
        do {
            return try specifiers(of: try await get(target)).first
        } catch let failure as EventFailure where failure.isLookupMiss {
            return nil
        }
    }
}

extension EventValue {

    var typeName: String {
        switch self {
        case .missing: return "a missing value"
        case .boolean: return "a boolean"
        case .integer: return "an integer"
        case .real: return "a real number"
        case .text: return "text"
        case .date: return "a date"
        case .file: return "a file"
        case .type: return "a type"
        case .enumerated: return "an enumerator"
        case .list: return "a list"
        case .record: return "a record"
        case .specifier: return "an object"
        case .insertion: return "a location"
        case .data(let code, let bytes): return "\(bytes.count) bytes of type '\(code)'"
        }
    }
}

struct Reading: Sendable {
    let name: String
    let code: Code

    init(_ name: String, _ code: Code) {
        self.name = name
        self.code = code
    }

    init(_ term: PropertyTerm) {
        self.init(term.name, term.code)
    }

    init(_ spec: PropertySpec) {
        self.init(spec.name, Code(spec.code))
    }

    func unexpected(_ value: EventValue) -> ToolError {
        .unexpectedReply(property: name, found: value.typeName)
    }

    func text(_ value: EventValue) throws -> String {
        switch value {
        case .text(let text): return text
        case .missing: return ""
        default: throw unexpected(value)
        }
    }

    func integer(_ value: EventValue) throws -> Int {
        switch value {
        case .missing: return 0
        default:
            guard let number = value.integerValue else { throw unexpected(value) }
            return number
        }
    }

    func boolean(_ value: EventValue) throws -> Bool {
        switch value {
        case .boolean(let flag): return flag
        case .missing: return false
        default: throw unexpected(value)
        }
    }

    func date(_ value: EventValue) throws -> Date {
        switch value {
        case .date(let moment): return moment
        case .missing: return .distantPast
        default: throw unexpected(value)
        }
    }
}
