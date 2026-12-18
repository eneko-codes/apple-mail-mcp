import Foundation

extension EventMailStore {

    func decode(_ reply: EventValue, _ spec: PropertySpec) async throws -> PropertyValue {
        let reading = Reading(spec)
        switch spec.kind {
        case .boolean:
            if reply.isMissing { return .missing }
            return .boolean(try reading.boolean(reply))
        case .integer:
            if reply.isMissing { return .missing }
            return .integer(try reading.integer(reply))
        case .real:
            if reply.isMissing { return .missing }
            guard let number = reply.realValue else { throw reading.unexpected(reply) }
            return .real(number)
        case .text:
            if reply.isMissing { return .missing }
            return .text(try reading.text(reply))
        case .textList:
            if reply.isMissing { return .missing }
            guard let items = reply.listValue else { throw reading.unexpected(reply) }
            return .textList(try items.map { item in
                guard case .text(let text) = item else { throw reading.unexpected(item) }
                return text
            })
        case .file:
            switch reply {
            case .missing: return .missing
            case .file(let path): return .path(path)
            default: throw reading.unexpected(reply)
            }
        case .choice(let enumeration):
            switch reply {
            case .missing: return .missing
            case .enumerated(let code), .type(let code): return .choice(enumeration.name(of: code.description))
            default: throw reading.unexpected(reply)
            }
        case .choices(let enumeration):
            if reply.isMissing { return .missing }
            guard let items = reply.listValue else { throw reading.unexpected(reply) }
            return .choices(try items.map { item in
                switch item {
                case .enumerated(let code), .type(let code): return enumeration.name(of: code.description)
                default: throw reading.unexpected(item)
                }
            })
        case .mailbox:
            switch reply {
            case .missing: return .missing
            case .specifier(let reference): return try await mailboxReference(reference)
            default: throw reading.unexpected(reply)
            }
        case .named(let kind):
            switch reply {
            case .missing: return .missing
            case .specifier(let reference): return .named(try await referenceName(reference, what: kind))
            default: throw reading.unexpected(reply)
            }
        }
    }

    func referenceName(_ reference: Specifier, what: String) async throws -> String {
        let reply = try await session.read("name of a \(what)", MailTerms.mailboxName.code, of: reference)
        guard case .text(let name) = reply, !name.isEmpty else {
            throw ToolError.emptyIdentifier(what: "name of a \(what)")
        }
        return name
    }

    func mailboxReference(_ reference: Specifier) async throws -> PropertyValue {
        let name = try await referenceName(reference, what: "mailbox")
        let owner = try await session.read("account of a mailbox", MailTerms.mailboxAccount.code, of: reference)
        switch owner {
        case .specifier(let account):
            let reply = try await session.read("name of the account of a mailbox", MailTerms.accountName.code, of: account)
            guard case .text(let accountName) = reply, !accountName.isEmpty else {
                throw ToolError.emptyIdentifier(what: "name of the account of a mailbox")
            }
            return .mailbox(account: accountName, name: name)
        case .missing:
            return .mailbox(account: "", name: name)
        default:
            throw ToolError.unexpectedReply(property: "account of a mailbox", found: owner.typeName)
        }
    }

    func readAll(_ specs: [PropertySpec], of target: Specifier) async throws -> [String: PropertyValue] {
        var values: [String: PropertyValue] = [:]
        for spec in specs {
            do {
                let reply = try await session.read(spec.name, Code(spec.code), of: target)
                values[spec.name] = try await decode(reply, spec)
            } catch ToolError.readFailed(_, let number, _) {
                values[spec.name] = .unread(number)
            }
        }
        return values
    }

    func eventValue(_ value: PropertyValue, for spec: PropertySpec) async throws -> EventValue {
        switch value {
        case .boolean(let flag): return .boolean(flag)
        case .integer(let number): return .integer(number)
        case .real(let number): return .real(number)
        case .text(let text): return .text(text)
        case .textList(let items): return .list(items.map(EventValue.text))
        case .path(let path): return .file(path)
        case .missing: return .missing
        case .unread: throw ToolError.badArgument(name: spec.argument, reason: "a value that was not read cannot be set")
        case .choice(let name):
            guard case .choice(let enumeration) = spec.kind, let code = enumeration.code(of: name) else {
                throw ToolError.badArgument(name: spec.argument, reason: "'\(ToolStandard.echo(name))' is not one of its values")
            }
            return .enumerated(Code(code))
        case .choices(let names):
            guard case .choices(let enumeration) = spec.kind else {
                throw ToolError.badArgument(name: spec.argument, reason: "it is not a list of choices")
            }
            return .list(
                try names.map { name in
                    guard let code = enumeration.code(of: name) else {
                        throw ToolError.badArgument(name: spec.argument, reason: "'\(ToolStandard.echo(name))' is not one of its values")
                    }
                    return .enumerated(Code(code))
                })
        case .mailbox(let account, let name):
            return .specifier(try await locateMailbox(account: account, name: name))
        case .named(let name):
            guard case .named(let kind) = spec.kind, let code = MailTerms.referenceClasses[kind] else {
                throw ToolError.badArgument(name: spec.argument, reason: "it does not name an object")
            }
            if code == MailTerms.signature {
                return .specifier(try await uniquelyNamed(code, MailTerms.signatureName, name: name, what: "signature"))
            }
            guard let found = try await session.lookup(.application.named(code, name)) else {
                throw ObjectMissing(reason: .storeFailure("Mail holds no \(kind == "smtp" ? "SMTP server" : kind) like that."))
            }
            return .specifier(found)
        }
    }

    static func agrees(asked: PropertyValue?, found: PropertyValue?) -> Bool {
        guard let asked, let found else { return false }
        if case .unread = found { return true }
        switch (asked, found) {
        case (.real(let wanted), .real(let read)): return abs(wanted - read) < 0.01
        case (.integer(let wanted), .real(let read)): return abs(Double(wanted) - read) < 0.01
        case (.real(let wanted), .integer(let read)): return abs(wanted - Double(read)) < 0.01
        default: return asked == found
        }
    }

    public func values(of object: MailObject, _ specs: [PropertySpec]) async throws -> [String: PropertyValue]? {
        try await perform(writes: false) {
            guard let target = try await resolved(object) else { return nil }
            return try await readAll(specs, of: target)
        }
    }

    public func setValues(_ values: [String: PropertyValue], of object: MailObject) async throws
        -> [String: PropertyValue]?
    {
        try await perform(writes: true) {
            let specs = Properties.specs(for: object).filter { values[$0.name] != nil }
            guard let target = try await resolved(object) else { return nil }
            var applied: [String] = []
            for spec in specs {
                guard let wanted = values[spec.name] else { continue }
                let event = try await eventValue(wanted, for: spec)
                do {
                    try await session.set(Code(spec.code), of: target, to: event)
                } catch let failure as EventFailure where !failure.mailIsLost {
                    throw ToolError.propertiesStopped(applied: applied, detail: Self.describe(failure))
                }
                applied.append(spec.name)
            }
            var renamed = object
            if case .text(let name)? = values["name"] {
                switch object {
                case .account: renamed = .account(name)
                case .rule: renamed = .rule(name)
                case .signature: renamed = .signature(name)
                case .mailbox(let account, _): renamed = .mailbox(account: account, name: name)
                default: break
                }
            }
            return try await readBackSettled(values, specs: specs, of: renamed, original: object)
        }
    }

    func readBackSettled(
        _ values: [String: PropertyValue], specs: [PropertySpec], of object: MailObject, original: MailObject
    ) async throws -> [String: PropertyValue]? {
        var latest: [String: PropertyValue] = [:]
        var stale = false
        let agreed = try await settled {
            guard let target = try await resolved(object) else {
                stale = true
                return true
            }
            latest = try await readAll(specs, of: target)
            return specs.allSatisfy { Self.agrees(asked: values[$0.name], found: latest[$0.name]) }
        }
        if stale {
            if case .message = original { return [:] }
            return nil
        }
        if !agreed {
            let first = specs.first { !Self.agrees(asked: values[$0.name], found: latest[$0.name]) }
            throw ToolError.notSettled(property: first?.name ?? "the properties")
        }
        return latest
    }

    func container(of kind: ObjectKind, _ container: MailObject?) async throws -> (owner: Specifier, element: Code) {
        switch kind {
        case .account: return (.application, MailTerms.account)
        case .smtpServer: return (.application, MailTerms.smtpServer)
        case .rule: return (.application, MailTerms.rule)
        case .signature: return (.application, MailTerms.signature)
        case .messageViewer: return (.application, MailTerms.messageViewer)
        case .ruleCondition:
            guard case .rule(let name)? = container else { throw ToolError.storeFailure("That kind has no list.") }
            return (try await locate(.rule(name)), MailTerms.ruleCondition)
        case .attachment:
            guard case .message(let id)? = container else { throw ToolError.storeFailure("That kind has no list.") }
            return (try await locate(.message(id)), MailTerms.mailAttachment)
        case .mailbox:
            switch container {
            case .account(let name)?: return (try await locateAccount(name), MailTerms.mailbox)
            case .mailbox(let account, let name)?:
                return (try await locateMailbox(account: account, name: name), MailTerms.mailbox)
            default: throw ToolError.storeFailure("That kind has no list.")
            }
        }
    }

    public func list(
        _ kind: ObjectKind, in container: MailObject?, _ specs: [PropertySpec], offset: Int, limit: Int
    ) async throws -> ObjectPage {
        try await perform(writes: false) {
            let (owner, element) = try await self.container(of: kind, container)
            let total = try await session.count(element, of: owner)
            var rows: [[String: PropertyValue]] = []
            for index in offset..<max(offset, min(total, offset + limit)) {
                rows.append(try await readAll(specs, of: owner.element(element, index + 1)))
            }
            return ObjectPage(total: total, rows: rows)
        }
    }

    public func createObject(
        _ kind: ObjectKind, properties: [String: PropertyValue], in container: MailObject?
    ) async throws -> MailObject {
        try await perform(writes: true) {
            guard let classCode = MailTerms.ruleClassesByObjectKind.first(where: { $0.kind == kind })?.code else {
                throw ToolError.storeFailure("Mail did not offer that class.")
            }
            let specs: [PropertySpec]
            switch kind {
            case .rule: specs = Properties.rule
            case .signature: specs = Properties.signature
            case .ruleCondition: specs = Properties.ruleCondition
            default: specs = Properties.mailbox
            }
            let (owner, element) = try await self.container(of: kind, container)
            let direct: Set = ["name", "content", "expression", "header"]
            var fields: [RecordField] = []
            var later: [(PropertySpec, EventValue)] = []
            for spec in specs {
                guard let value = properties[spec.name] else { continue }
                let converted = try await eventValue(value, for: spec)
                if direct.contains(spec.name) {
                    fields.append(RecordField(Code(spec.code), converted))
                } else {
                    later.append((spec, converted))
                }
            }
            var parameters: [(String, EventValue)] = [
                ("new", .type(classCode)),
                ("at", .insertion(position: MailTerms.endOfContainer, of: owner.every(element))),
            ]
            if !fields.isEmpty { parameters.append(("with properties", .record(fields))) }
            let reply = try await session.send(MailTerms.Commands.make.event(parameters, subject: owner))
            guard case .specifier(let created) = reply else {
                throw ToolError.unexpectedReply(property: "the new object", found: reply.typeName)
            }
            for (spec, converted) in later {
                try await session.set(Code(spec.code), of: created, to: converted)
            }
            if kind == .ruleCondition {
                guard case .rule(let rule)? = container else { return .application }
                let total = try await session.count(MailTerms.ruleCondition, of: owner)
                return .ruleCondition(rule: rule, index: total)
            }
            let reply2 = try await session.read("name of the new object", MailTerms.ruleName.code, of: created)
            guard case .text(let name) = reply2, !name.isEmpty else {
                throw ToolError.emptyIdentifier(what: "name of the new object")
            }
            switch kind {
            case .rule: return .rule(name)
            case .signature: return .signature(name)
            default:
                switch container {
                case .account(let account)?, .mailbox(let account, _)?: return .mailbox(account: account, name: name)
                default: return .mailbox(account: "", name: name)
                }
            }
        }
    }

    public func deleteObject(_ object: MailObject) async throws {
        if case .outgoingMessage = object {
            throw ToolError.storeFailure("Mail does not remove an outgoing message: closing and deleting one were measured to leave it in place.")
        }
        try await perform(writes: true) {
            let target = try await locate(object)
            if case .mailbox(let account, let name) = object { try await confirmMailbox(target, name: name, account: account) }
            try await session.send(MailTerms.Commands.delete.event(direct: .specifier(target)))
        }
    }
}
