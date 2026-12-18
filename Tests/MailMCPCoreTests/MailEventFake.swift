import Foundation
import Synchronization

@testable import MailMCPCore

func describe(_ value: EventValue) -> String {
    switch value {
    case .text(let text): return "\"\(text)\""
    case .integer(let number): return "\(number)"
    case .real(let number): return "\(number)"
    case .boolean(let flag): return "\(flag)"
    case .enumerated(let code): return "\(code)"
    case .date(let moment): return "date \(Int(moment.timeIntervalSince1970))"
    case .specifier(let specifier): return describe(specifier)
    case .type(let code): return "type \(code)"
    case .file(let path): return "file \(path)"
    case .list(let items): return "{" + items.map(describe).joined(separator: ", ") + "}"
    case .record(let fields): return "{" + fields.map { "\($0.key): \(describe($0.value))" }.joined(separator: ", ") + "}"
    case .insertion(let position, let specifier): return "\(position) of \(describe(specifier))"
    case .missing: return "missing"
    case .data(let code, let bytes): return "\(bytes.count) bytes of \(code)"
    }
}

func describe(_ test: Test) -> String {
    switch test {
    case .compare(let property, let comparison, let value):
        let symbol: String
        switch comparison {
        case .equals: symbol = "="
        case .atLeast: symbol = ">="
        case .atMost: symbol = "<="
        case .contains: symbol = "~"
        }
        return "\(property)\(symbol)\(describe(value))"
    case .allOf(let terms): return terms.map(describe).joined(separator: " and ")
    case .anyOf(let terms): return terms.map(describe).joined(separator: " or ")
    }
}

func describe(_ specifier: Specifier) -> String {
    switch specifier {
    case .application:
        return "app"
    case .property(let code, let container):
        return "\(describe(container)).\(code)"
    case .element(let kind, let selector, let container):
        let chosen: String
        switch selector {
        case .index(let position): chosen = "[\(position)]"
        case .range(let first, let last): chosen = "[\(first):\(last)]"
        case .all: chosen = "[*]"
        case .name(let name): chosen = "[\"\(name)\"]"
        case .identifier(let value): chosen = "[id \(describe(value))]"
        case .test(let test): chosen = "[whose \(describe(test))]"
        case .other(let form): chosen = "[\(form)]"
        }
        return "\(describe(container)).\(kind)\(chosen)"
    }
}

final class FakeMailConnection: MailConnection, @unchecked Sendable {
    typealias Reply = Result<EventValue, EventFailure>

    private let state = Mutex<State>(State())

    struct State {
        var events: [ScriptEvent] = []
        var scripts: [String: [Reply]] = [:]
        var availability = MailAvailability.ready
        var asked: Set<String> = []
    }

    var events: [ScriptEvent] { state.withLock { $0.events } }

    func availability() -> MailAvailability { state.withLock { $0.availability } }

    func setAvailability(_ value: MailAvailability) { state.withLock { $0.availability = value } }

    func answer(_ key: String, _ value: EventValue) { state.withLock { $0.scripts[key] = [.success(value)] } }

    func answers(_ key: String, _ values: [EventValue]) {
        state.withLock { $0.scripts[key] = values.map { .success($0) } }
    }

    func fail(_ key: String, _ failure: EventFailure) { state.withLock { $0.scripts[key] = [.failure(failure)] } }

    func key(_ event: ScriptEvent) -> String {
        let verb: String
        switch "\(event.eventClass)\(event.eventID)" {
        case "coregetd": verb = "get"
        case "corecnte": verb = "count"
        case "coresetd": verb = "set"
        case "corecrel": verb = "make"
        case "coredelo": verb = "delete"
        case "coremove": verb = "move"
        case "coreclon": verb = "duplicate"
        case "emsgsend": verb = "send"
        default: verb = "\(event.eventClass)\(event.eventID)"
        }
        guard let direct = event.directObject else { return verb }
        return "\(verb) \(describe(direct))"
    }

    func send(_ event: ScriptEvent, timeout: Duration) async throws -> EventValue {
        let outcome: Reply = state.withLock { state in
            state.events.append(event)
            let name = key(event)
            if let direct = event.directObject, let refused = Invented.refusal(of: direct, reading: key(event).hasPrefix("get ")) {
                return .failure(refused)
            }
            guard var queue = state.scripts[name], !queue.isEmpty else { return .success(.missing) }
            let next = queue.count > 1 ? queue.removeFirst() : queue[0]
            state.scripts[name] = queue
            return next
        }
        return try outcome.get()
    }

    func sent(_ name: String) -> [ScriptEvent] { events.filter { key($0) == name } }

    func sent(prefix: String) -> [ScriptEvent] { events.filter { key($0).hasPrefix(prefix) } }

    func sentVerbs(_ verbs: Set<String>) -> [ScriptEvent] {
        events.filter { verbs.contains(String(key($0).prefix { $0 != " " })) }
    }
}

enum Invented {

    static let refusedProperties: [Code: Int] = [
        "ueml": -10000, "bthc": -10000, "saft": -10000, "paus": -10000, "mvsc": -10000, "mvvc": -10000,
        "bmws": -1728, "dmdi": -1728, "dmos": -1728, "dmwm": -1728, "atfn": -1728,
    ]

    static func refusal(of value: EventValue, reading: Bool = true) -> EventFailure? {
        guard case .specifier(var specifier) = value else { return nil }
        if reading, case .property(let code, _) = specifier, let number = refusedProperties[code] {
            return EventFailure(number: number, message: nil)
        }
        while true {
            switch specifier {
            case .application: return nil
            case .property(_, let container):
                if case .property = container { return EventFailure(number: EventFailure.noSuchObject, message: nil) }
                specifier = container
            case .element(_, .index, .element(_, .all, _)):
                return EventFailure(number: EventFailure.noSuchObject, message: nil)
            case .element(_, .range, _):
                return EventFailure(number: -1708, message: nil)
            case .element(let kind, .all, .property) where kind == MailTerms.attachment && reading:
                return EventFailure(number: -10000, message: nil)
            case .element(let kind, .name, _) where kind == MailTerms.mailbox:
                return EventFailure(number: EventFailure.noSuchObject, message: nil)
            case .element(_, _, let container):
                specifier = container
            }
        }
    }

    static let personal = Specifier.application.named(MailTerms.account, "Personal")
    static let boxNames = ["INBOX", "Archive", "Drafts"]

    static func mailbox(_ name: String) -> Specifier {
        personal.element(MailTerms.mailbox, (boxNames.firstIndex(of: name) ?? 0) + 1)
    }

    static let inbox = mailbox("INBOX")

    static func message(_ identifier: Int, in box: Specifier = inbox) -> Specifier {
        box.identified(MailTerms.message, .integer(identifier))
    }

    static func outgoing(_ identifier: Int) -> Specifier {
        .application.identified(MailTerms.outgoingMessage, .integer(identifier))
    }

    static func whoseID(_ kind: Code, _ identifier: Int, in container: Specifier) -> String {
        "get " + describe(container.whose(kind, .equals(property: "ID  ", value: .integer(identifier))))
    }

    static func prepareMailbox(_ connection: FakeMailConnection, account: String = "Personal", name: String = "INBOX") -> Specifier {
        let owner = Specifier.application.named(MailTerms.account, account)
        let box = mailbox(name)
        connection.answer("get " + describe(owner), .specifier(owner))
        connection.answer("get \(describe(owner.every(MailTerms.mailbox))).pnam", .list(boxNames.map(EventValue.text)))
        connection.answer("get " + describe(box), .specifier(box))
        connection.answer("get \(describe(box)).pnam", .text(name))
        connection.answer("get \(describe(box)).mact", .specifier(owner))
        connection.answer("get \(describe(owner)).pnam", .text(account))
        connection.answer("get \(describe(box)).mbxc", .missing)
        return box
    }

    static func prepareMessage(_ connection: FakeMailConnection, id: Int, in box: Specifier) -> Specifier {
        let reference = message(id, in: box)
        connection.answer(whoseID(MailTerms.message, id, in: box), .list([.specifier(reference)]))
        return reference
    }

    static func prepareOutgoing(
        _ connection: FakeMailConnection, id: Int, subject: String = "Invented subject", sender: String = "me@example.invalid",
        to: [String] = ["you@example.invalid"], body: String = "Invented body", attachments: Int = 0
    ) -> Specifier {
        let reference = outgoing(id)
        connection.answer(
            whoseID(MailTerms.outgoingMessage, id, in: .application), .list([.specifier(reference)]))
        let path = describe(reference)
        connection.answer("get \(path).ID  ", .integer(id))
        connection.answer("get \(path).sndr", .text(sender))
        connection.answer("get \(path).subj", .text(subject))
        connection.answer("get \(path).pvis", .boolean(false))
        connection.answer("get \(path).ctnt", .text(body))
        for (kind, addresses) in [
            (MailTerms.toRecipient, to), (MailTerms.ccRecipient, []), (MailTerms.bccRecipient, []),
        ] {
            let every = describe(reference.every(kind))
            connection.answer("get \(every).radd", .list(addresses.map(EventValue.text)))
            connection.answer("get \(every).pnam", .list(addresses.map { _ in EventValue.text("") }))
        }
        let content = reference.property(MailTerms.outgoingContent.code)
        connection.answer("count \(describe(content))", .integer(attachments))
        return reference
    }

    static func store(
        _ connection: FakeMailConnection, settleLimit: Duration = .seconds(3), settlePoll: Duration = .milliseconds(5)
    ) -> EventMailStore {
        EventMailStore(connection: connection, eventTimeout: .seconds(1), settleLimit: settleLimit, settlePoll: settlePoll)
    }
}
