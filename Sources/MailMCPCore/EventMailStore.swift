import Foundation

public enum ObjectKind: Sendable {
    case account, smtpServer, mailbox, rule, ruleCondition, signature, messageViewer, attachment
}

public struct ObjectPage: Sendable, Equatable {
    public let total: Int
    public let rows: [[String: PropertyValue]]

    public init(total: Int, rows: [[String: PropertyValue]]) {
        self.total = total
        self.rows = rows
    }
}

extension Properties {

    static func specs(for object: MailObject) -> [PropertySpec] {
        switch object {
        case .application: return application
        case .account: return everyAccountProperty
        case .smtpServer: return smtpServer
        case .mailbox: return mailbox
        case .message: return messageFacts + [messageSource, messageHeaders]
        case .rule: return rule
        case .ruleCondition: return ruleCondition
        case .signature: return signature
        case .messageViewer: return messageViewer
        case .attachment: return attachment
        case .outgoingMessage: return [outgoingSignature]
        }
    }
}

struct ObjectMissing: Error {
    let reason: ToolError

    var detail: String {
        switch reason {
        case .notInMail(let detail, _): return detail
        case .storeFailure(let detail): return detail
        default: return reason.message
        }
    }
}

final class AttachmentLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [Int: Int] = [:]

    func expect(_ id: Int, _ count: Int) {
        lock.lock()
        held[id] = count
        lock.unlock()
    }

    func expected(_ id: Int) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return held[id]
    }
}

public struct EventMailStore: MailStore {
    let session: MailSession
    let ledger = AttachmentLedger()
    let settleLimit: Duration
    let settlePoll: Duration

    public init(
        connection: any MailConnection = SystemMailConnection(),
        eventTimeout: Duration = Configuration.eventTimeLimit,
        settleLimit: Duration = Configuration.settleLimit,
        settlePoll: Duration = Configuration.settlePoll
    ) {
        session = MailSession(connection: connection, eventTimeout: eventTimeout)
        self.settleLimit = settleLimit
        self.settlePoll = settlePoll
    }

    public func availability() -> MailAvailability {
        session.connection.availability()
    }

    func perform<Result>(writes: Bool, _ body: () async throws -> Result) async throws -> Result {
        let state = availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }
        do {
            return try await body()
        } catch let failure as EventFailure {
            let now = availability()
            if now.blocksCalls { throw ToolError.notAvailable(now) }
            throw session.failure(failure, writes: writes)
        } catch let missing as ObjectMissing {
            throw missing.reason
        }
    }

    static func describe(_ failure: EventFailure) -> String {
        "error \(failure.number)" + (failure.message.map { ": \($0)" } ?? "")
    }

    func settled(_ condition: () async throws -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + settleLimit
        while true {
            if try await condition() { return true }
            if clock.now >= deadline { return false }
            try await Task.sleep(for: settlePoll)
        }
    }

    func locateAccount(_ name: String) async throws -> Specifier {
        guard let found = try await session.lookup(.application.named(MailTerms.account, name)) else {
            throw ObjectMissing(
                reason: .notInMail(detail: "No account named '\(name)'.", listedBy: ToolCatalog.accountsName))
        }
        return found
    }

    func locateMailbox(account: String, name: String) async throws -> Specifier {
        let owner = try await locateAccount(account)
        let every = owner.every(MailTerms.mailbox)
        for _ in 0..<2 {
            let names = try await session.column(MailTerms.mailboxName, of: every)
            let reading = Reading(MailTerms.mailboxName)
            var positions: [Int] = []
            for (index, reply) in names.enumerated() where !reply.isMissing {
                if try reading.text(reply) == name { positions.append(index + 1) }
            }
            guard !positions.isEmpty else { break }
            var found: [(specifier: Specifier, container: EventValue)] = []
            var moved = false
            for position in positions {
                guard let candidate = try await session.lookup(owner.element(MailTerms.mailbox, position)),
                    let container = try await mailboxContainer(candidate, name: name, account: account)
                else {
                    moved = true
                    break
                }
                found.append((candidate, container))
            }
            if moved { continue }
            if found.count > 1 {
                var containers: [String] = []
                for entry in found { containers.append(try await describeContainer(entry.container)) }
                throw ToolError.ambiguousMailbox(account: account, name: name, containers: containers)
            }
            return found[0].specifier
        }
        throw ObjectMissing(
            reason: .notInMail(
                detail: "No mailbox '\(name)' in account '\(account)'.", listedBy: ToolCatalog.mailboxesName))
    }

    func describeContainer(_ container: EventValue) async throws -> String {
        switch container {
        case .missing: return "one whose container Mail reports as a missing value"
        case .specifier(let parent):
            do {
                let reply = try await session.read(MailTerms.mailboxName, of: parent)
                if case .text(let name) = reply, !name.isEmpty { return "one inside '\(name)'" }
            } catch ToolError.readFailed {
                return "one inside a mailbox whose name could not be read"
            }
            return "one inside an unnamed container"
        default: return "one whose container is \(container.typeName)"
        }
    }

    func mailboxContainer(_ mailbox: Specifier, name: String, account: String) async throws -> EventValue? {
        let own = try await session.read(MailTerms.mailboxName, of: mailbox)
        guard case .text(let found) = own, found == name else { return nil }
        let owner = try await session.read(MailTerms.mailboxAccount, of: mailbox)
        guard case .specifier(let accountSpecifier) = owner else { return nil }
        let accountName = try await session.read(MailTerms.accountName, of: accountSpecifier)
        guard case .text(let foundAccount) = accountName, foundAccount == account else { return nil }
        return try await session.read("container", "mbxc", of: mailbox)
    }

    func confirmMailbox(_ mailbox: Specifier, name: String, account: String) async throws {
        guard try await mailboxContainer(mailbox, name: name, account: account) != nil else {
            throw ObjectMissing(
                reason: .storeFailure(
                    "The mailbox '\(name)' of '\(account)' changed while it was being addressed, so nothing was done. Try again."))
        }
    }

    func locateMessage(_ id: EmailID) async throws -> Specifier? {
        let mailbox = try await locateMailbox(account: id.account, name: id.mailbox)
        return try await message(id.messageID, in: mailbox)
    }

    func message(_ identifier: Int, in mailbox: Specifier) async throws -> Specifier? {
        try await session.resolve(
            MailTerms.message, in: mailbox,
            where: .equals(property: MailTerms.messageID.code, value: .integer(identifier))
        ).first
    }

    func locateOutgoing(_ identifier: Int) async throws -> Specifier? {
        try await session.resolve(
            MailTerms.outgoingMessage, in: .application,
            where: .equals(property: MailTerms.outgoingID.code, value: .integer(identifier))
        ).first
    }

    func uniquelyNamed(_ kind: Code, _ term: PropertyTerm, name: String, what: String) async throws -> Specifier {
        let found = try await session.resolve(kind, in: .application, where: .equals(property: term.code, value: .text(name)))
        switch found.count {
        case 0: throw ObjectMissing(reason: .storeFailure("Mail holds no \(what) like that."))
        case 1: return found[0]
        default: throw ToolError.storeFailure("Mail holds \(found.count) \(what)s with that name.")
        }
    }

    func locate(_ object: MailObject) async throws -> Specifier {
        switch object {
        case .application:
            return .application
        case .account(let name):
            return try await locateAccount(name)
        case .smtpServer(let name):
            guard let found = try await session.lookup(.application.named(MailTerms.smtpServer, name)) else {
                throw ObjectMissing(reason: .storeFailure("Mail holds no SMTP server like that."))
            }
            return found
        case .mailbox(let account, let name):
            return try await locateMailbox(account: account, name: name)
        case .message(let id):
            guard let found = try await locateMessage(id) else {
                throw ObjectMissing(reason: .storeFailure("That mailbox no longer holds a message with that id."))
            }
            return found
        case .rule(let name):
            return try await uniquelyNamed(MailTerms.rule, MailTerms.ruleName, name: name, what: "rule")
        case .signature(let name):
            return try await uniquelyNamed(MailTerms.signature, MailTerms.signatureName, name: name, what: "signature")
        case .ruleCondition(let rule, let index):
            let owner = try await uniquelyNamed(MailTerms.rule, MailTerms.ruleName, name: rule, what: "rule")
            let total = try await session.count(MailTerms.ruleCondition, of: owner)
            guard index >= 1, index <= total else {
                throw ObjectMissing(reason: .storeFailure("Mail holds no rule condition like that."))
            }
            return owner.element(MailTerms.ruleCondition, index)
        case .messageViewer(let identifier):
            let found = try await session.resolve(
                MailTerms.messageViewer, in: .application,
                where: .equals(property: MailTerms.messageViewerID.code, value: .integer(identifier)))
            guard let first = found.first else {
                throw ObjectMissing(reason: .storeFailure("Mail holds no message viewer like that."))
            }
            return first
        case .attachment(let message, let id):
            guard let owner = try await locateMessage(message) else {
                throw ObjectMissing(reason: .storeFailure("That mailbox no longer holds a message with that id."))
            }
            let reading = Reading(MailTerms.mailAttachmentID)
            let identifiers = try await session.column(MailTerms.mailAttachmentID, of: owner.every(MailTerms.mailAttachment))
            for (position, identifier) in identifiers.enumerated() where try reading.text(identifier) == id {
                return owner.element(MailTerms.mailAttachment, position + 1)
            }
            throw ObjectMissing(reason: .storeFailure("Mail holds no attachment like that."))
        case .outgoingMessage(let identifier):
            guard let found = try await locateOutgoing(identifier) else {
                throw ObjectMissing(reason: .outgoingNotFound(id: identifier))
            }
            return found
        }
    }

    func resolved(_ object: MailObject) async throws -> Specifier? {
        do { return try await locate(object) } catch is ObjectMissing { return nil }
    }
}
