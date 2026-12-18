import Foundation

extension EventMailStore {

    public func accounts() async throws -> [AccountInfo] {
        try await perform(writes: false) {
            let names = try await session.column(MailTerms.accountName, of: .application.every(MailTerms.account))
            var result: [AccountInfo] = []
            for (position, nameReply) in names.enumerated() {
                let name = try Reading(MailTerms.accountName).text(nameReply)
                guard !name.isEmpty else { throw ToolError.emptyIdentifier(what: "account name") }
                let reply = try await session.read(
                    MailTerms.accountEmailAddresses, of: .application.element(MailTerms.account, position + 1))
                result.append(AccountInfo(name: name, addresses: try addresses(reply)))
            }
            return result
        }
    }

    func addresses(_ reply: EventValue) throws -> [String] {
        let reading = Reading(MailTerms.accountEmailAddresses)
        switch reply {
        case .missing: return []
        case .list(let items): return try items.map { try reading.text($0) }
        default: throw reading.unexpected(reply)
        }
    }

    public func mailboxes(account: String?) async throws -> [MailboxInfo] {
        try await perform(writes: false) {
            var owners: [(name: String, specifier: Specifier)] = []
            if let account {
                owners = [(account, try await locateAccount(account))]
            } else {
                let names = try await session.column(MailTerms.accountName, of: .application.every(MailTerms.account))
                for (position, nameReply) in names.enumerated() {
                    let name = try Reading(MailTerms.accountName).text(nameReply)
                    guard !name.isEmpty else { throw ToolError.emptyIdentifier(what: "account name") }
                    owners.append((name, .application.element(MailTerms.account, position + 1)))
                }
            }
            var result: [MailboxInfo] = []
            for owner in owners {
                let every = owner.specifier.every(MailTerms.mailbox)
                let names = try await session.column(MailTerms.mailboxName, of: every)
                let unread = try await session.column(MailTerms.mailboxUnreadCount, of: every)
                guard names.count == unread.count else {
                    throw ToolError.unexpectedReply(
                        property: "unread count", found: "\(unread.count) values for \(names.count) mailboxes")
                }
                for (nameReply, unreadReply) in zip(names, unread) {
                    let name = try Reading(MailTerms.mailboxName).text(nameReply)
                    guard !name.isEmpty else { throw ToolError.emptyIdentifier(what: "mailbox name") }
                    result.append(
                        MailboxInfo(
                            account: owner.name, name: name,
                            unreadCount: try Reading(MailTerms.mailboxUnreadCount).integer(unreadReply)))
                }
            }
            return result
        }
    }

    static func matching(_ query: MessageQuery, in mailbox: Specifier) -> Specifier {
        var terms: [Test] = []
        if let subject = query.subject {
            terms.append(.compare(property: MailTerms.messageSubject.code, comparison: .contains, value: .text(subject)))
        }
        if let sender = query.sender {
            terms.append(.compare(property: MailTerms.messageSender.code, comparison: .contains, value: .text(sender)))
        }
        if let from = query.from {
            terms.append(
                .compare(property: MailTerms.messageDateReceived.code, comparison: .atLeast, value: .date(from)))
        }
        if let to = query.to {
            terms.append(.compare(property: MailTerms.messageDateReceived.code, comparison: .atMost, value: .date(to)))
        }
        if let read = query.readStatus {
            terms.append(.equals(property: MailTerms.messageReadStatus.code, value: .boolean(read)))
        }
        guard !terms.isEmpty else { return mailbox.every(MailTerms.message) }
        return mailbox.whose(MailTerms.message, terms.count == 1 ? terms[0] : .allOf(terms))
    }

    static func message(at position: Int, of matching: Specifier) -> Specifier {
        if case .element(_, .all, let mailbox) = matching { return mailbox.element(MailTerms.message, position + 1) }
        return matching.element(MailTerms.message, position + 1)
    }

    func messageAtPosition(_ position: Int, of matching: Specifier) async throws -> Specifier {
        let found = try await shrinking(matching, position) {
            try session.specifiers(of: try await session.get(Self.message(at: position, of: matching))).first
        }
        guard let found else {
            try await ensureStillThere(matching, position, EventFailure.noSuchObject)
            throw ToolError.unexpectedReply(property: "message \(position + 1)", found: "no object")
        }
        return found
    }

    func shrinking<Value>(_ matching: Specifier, _ position: Int, _ read: () async throws -> Value) async throws
        -> Value
    {
        do {
            return try await read()
        } catch let failure as EventFailure where failure.isLookupMiss {
            try await ensureStillThere(matching, position, failure.number)
            throw failure
        } catch ToolError.readFailed(let property, let number, let detail)
            where number == EventFailure.noSuchObject || number == EventFailure.invalidIndex
        {
            try await ensureStillThere(matching, position, number)
            throw ToolError.readFailed(property: property, number: number, detail: detail)
        }
    }

    func ensureStillThere(_ matching: Specifier, _ position: Int, _ number: Int) async throws {
        let remaining = try await session.countMatching(matching)
        if position >= remaining { throw MessagePaging.MailboxShrank() }
    }

    func summaryFields(of reference: Specifier) async throws -> MessagePaging.Fields {
        let identifier = try Reading(MailTerms.messageID).integer(try await session.read(MailTerms.messageID, of: reference))
        guard identifier > 0 else { throw ToolError.emptyIdentifier(what: "message id") }
        return MessagePaging.Fields(
            id: identifier,
            subject: try Reading(MailTerms.messageSubject).text(try await session.read(MailTerms.messageSubject, of: reference)),
            sender: try Reading(MailTerms.messageSender).text(try await session.read(MailTerms.messageSender, of: reference)),
            isRead: try Reading(MailTerms.messageReadStatus).boolean(
                try await session.read(MailTerms.messageReadStatus, of: reference)),
            dateReceived: try Reading(MailTerms.messageDateReceived).date(
                try await session.read(MailTerms.messageDateReceived, of: reference)))
    }

    public func search(_ query: MessageQuery, offset: Int, limit: Int, timeLimit: Duration) async throws
        -> MessagePage
    {
        let deadline = ContinuousClock.now + timeLimit
        return try await perform(writes: false) {
            let mailbox = try await locateMailbox(account: query.account, name: query.mailbox)
            let matching = Self.matching(query, in: mailbox)
            let count = try await session.countMatching(matching)
            let opened = MessagePaging.OpenedMailbox(
                count: count,
                dateReceived: { position in
                    let reference = try await messageAtPosition(position, of: matching)
                    return try await shrinking(matching, position) {
                        try Reading(MailTerms.messageDateReceived).date(
                            try await session.read(MailTerms.messageDateReceived, of: reference))
                    }
                },
                fields: { position in
                    let reference = try await messageAtPosition(position, of: matching)
                    return try await shrinking(matching, position) { try await summaryFields(of: reference) }
                })
            return try await MessagePaging.page(
                of: opened, account: query.account, name: query.mailbox, offset: offset, limit: limit,
                isPastDeadline: { ContinuousClock.now >= deadline })
        }
    }

    func recipients(_ kind: Code, of message: Specifier) async throws -> [String] {
        let every = message.every(kind)
        let addresses = try await session.column(MailTerms.recipientAddress, of: every)
        let names = try await session.column(MailTerms.recipientName, of: every)
        guard addresses.count == names.count else {
            throw ToolError.unexpectedReply(
                property: "name of a recipient", found: "\(names.count) values for \(addresses.count) recipients")
        }
        return try zip(addresses, names).map { addressReply, nameReply in
            let address = try Reading(MailTerms.recipientAddress).text(addressReply)
            guard !address.isEmpty else { throw ToolError.emptyIdentifier(what: "recipient address") }
            let name = try Reading(MailTerms.recipientName).text(nameReply)
            return name.isEmpty ? address : "\(name) <\(address)>"
        }
    }

    public func fetch(id: EmailID) async throws -> MessageDetail? {
        try await perform(writes: false) {
            guard let message = try await resolved(.message(id)) else { return nil }
            var unreadable: [String: Int] = [:]
            func tolerant<Value>(_ name: String, _ fallback: Value, _ read: () async throws -> Value) async throws -> Value {
                do {
                    return try await read()
                } catch ToolError.readFailed(_, let number, _) {
                    unreadable[name] = number
                    return fallback
                }
            }
            func text(_ term: PropertyTerm) async throws -> String {
                try await tolerant(term.name, "") {
                    try Reading(term).text(try await session.read(term, of: message))
                }
            }
            func moment(_ term: PropertyTerm) async throws -> Date {
                try await tolerant(term.name, .distantPast) {
                    try Reading(term).date(try await session.read(term, of: message))
                }
            }
            let subject = try await text(MailTerms.messageSubject)
            let sender = try await text(MailTerms.messageSender)
            let to = try await tolerant("to recipients", []) { try await recipients(MailTerms.toRecipient, of: message) }
            let cc = try await tolerant("cc recipients", []) { try await recipients(MailTerms.ccRecipient, of: message) }
            let replyTo = try await text(MailTerms.messageReplyTo)
            let rfcIdentifier = try await text(MailTerms.messageRFCIdentifier)
            let sent = try await moment(MailTerms.messageDateSent)
            let received = try await moment(MailTerms.messageDateReceived)
            let isRead = try await tolerant(MailTerms.messageReadStatus.name, false) {
                try Reading(MailTerms.messageReadStatus).boolean(try await session.read(MailTerms.messageReadStatus, of: message))
            }
            let body = try await text(MailTerms.messageContent)
            return MessageDetail(
                id: id, subject: subject.isEmpty ? "(no subject)" : subject, sender: sender, recipients: to,
                ccRecipients: cc, replyTo: replyTo.isEmpty ? nil : replyTo, dateSent: sent, dateReceived: received,
                isRead: isRead, mailbox: id.mailbox, account: id.account,
                rfcMessageID: rfcIdentifier.isEmpty ? nil : rfcIdentifier, body: body, unreadable: unreadable)
        }
    }

    func summary(of reference: Specifier) async throws -> MessageSummary {
        let fields = try await summaryFields(of: reference)
        let mailbox = try await session.read(MailTerms.messageMailbox, of: reference)
        guard case .specifier(let box) = mailbox else {
            throw ToolError.emptyIdentifier(what: "mailbox name of a message")
        }
        guard case .mailbox(let account, let name) = try await mailboxReference(box), !name.isEmpty else {
            throw ToolError.emptyIdentifier(what: "mailbox name of a message")
        }
        guard !account.isEmpty else { throw ToolError.emptyIdentifier(what: "account name of a message") }
        return MessageSummary(
            id: EmailID(account: account, mailbox: name, messageID: fields.id),
            subject: fields.subject.isEmpty ? "(no subject)" : fields.subject, sender: fields.sender,
            dateReceived: fields.dateReceived, isRead: fields.isRead, mailbox: name)
    }

    public func messages(of object: MailObject, property: String, offset: Int, limit: Int) async throws
        -> MessageListing
    {
        try await perform(writes: false) {
            let target = try await locate(object)
            let name = MailTerms.propertyTerms.first { $0.code.description == property }?.name ?? property
            let reply = try await session.read(name, Code(property), of: target)
            let references = try session.specifiers(of: reply)
            var rows: [MessageSummary] = []
            var unreadable = 0
            var firstProblem: String?
            for index in offset..<max(offset, min(references.count, offset + limit)) {
                do {
                    rows.append(try await summary(of: references[index]))
                } catch let problem as ToolError where problem.isOneRowUnreadable {
                    unreadable += 1
                    firstProblem = firstProblem ?? problem.brief
                }
            }
            return MessageListing(total: references.count, rows: rows, unreadable: unreadable, firstProblem: firstProblem)
        }
    }

    func groupedByMailbox(_ ids: [EmailID]) -> [(key: [String], ids: [EmailID])] {
        var groups: [(key: [String], ids: [EmailID])] = []
        for id in ids {
            let key = [id.account, id.mailbox]
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].ids.append(id)
            } else {
                groups.append((key, [id]))
            }
        }
        return groups
    }

    public func summaries(of ids: [EmailID]) async throws -> [MessageSummary?] {
        try await perform(writes: false) {
            var found: [EmailID: MessageSummary] = [:]
            for group in groupedByMailbox(ids) {
                let source: Specifier
                do {
                    source = try await locateMailbox(account: group.ids[0].account, name: group.ids[0].mailbox)
                } catch is ObjectMissing {
                    continue
                }
                for id in group.ids {
                    guard let message = try await self.message(id.messageID, in: source) else { continue }
                    let fields = try await summaryFields(of: message)
                    found[id] = MessageSummary(
                        id: id, subject: fields.subject.isEmpty ? "(no subject)" : fields.subject, sender: fields.sender,
                        dateReceived: fields.dateReceived, isRead: fields.isRead, mailbox: id.mailbox)
                }
            }
            return ids.map { found[$0] }
        }
    }

    func readBack(
        sources: [(mailbox: Specifier, before: Int?, handled: Int)], destination: (mailbox: Specifier, before: Int?, handled: Int)?,
        removes: Bool
    ) async -> ReadBack? {
        if removes, sources.contains(where: { $0.before == nil }) { return nil }
        if let destination, destination.before == nil { return nil }
        var removed: Int?
        var added: Int?
        func counts() async throws -> Bool {
            var gone = 0
            var complete = true
            if removes {
                for source in sources {
                    guard let before = source.before else { return false }
                    let now = try await session.count(MailTerms.message, of: source.mailbox)
                    gone += before - now
                    complete = complete && before - now >= source.handled
                }
                removed = gone
            }
            if let destination {
                guard let before = destination.before else { return false }
                let now = try await session.count(MailTerms.message, of: destination.mailbox)
                added = now - before
                complete = complete && now - before >= destination.handled
            }
            return complete
        }
        do {
            let agreed = try await settled { try await counts() }
            return ReadBack(settled: agreed, removedFromSource: removed, addedToDestination: added)
        } catch {
            return nil
        }
    }

    func batch(_ ids: [EmailID], command: CommandTerm, destination: (account: String, mailbox: String)?) async throws
        -> BatchOutcome
    {
        try await perform(writes: true) {
            let removes = command.name != MailTerms.Commands.duplicate.name
            var processed = 0
            var missing: [EmailID] = []
            var handledIDs: [EmailID] = []
            var sources: [(mailbox: Specifier, before: Int?, handled: Int)] = []
            var target: (mailbox: Specifier, before: Int?, handled: Int)?
            for group in groupedByMailbox(ids) {
                do {
                    let source = try await locateMailbox(account: group.ids[0].account, name: group.ids[0].mailbox)
                    var destinationMailbox: Specifier?
                    if let destination {
                        destinationMailbox = try await locateMailbox(account: destination.account, name: destination.mailbox)
                    }
                    try await confirmMailbox(source, name: group.ids[0].mailbox, account: group.ids[0].account)
                    if let destination, let destinationMailbox {
                        try await confirmMailbox(destinationMailbox, name: destination.mailbox, account: destination.account)
                    }
                    if let destinationMailbox, target == nil {
                        target = (destinationMailbox, try? await session.count(MailTerms.message, of: destinationMailbox), 0)
                    }
                    let before = try? await session.count(MailTerms.message, of: source)
                    var handled = 0
                    for id in group.ids {
                        guard let message = try await self.message(id.messageID, in: source) else {
                            missing.append(id)
                            continue
                        }
                        let fields: [(String, EventValue)] = destinationMailbox.map { [("to", .specifier($0))] } ?? []
                        try await session.send(command.event(direct: .specifier(message), fields))
                        processed += 1
                        handled += 1
                        handledIDs.append(id)
                    }
                    sources.append((source, before, handled))
                    if let current = target { target = (current.mailbox, current.before, current.handled + handled) }
                } catch let failure as EventFailure where !failure.mailIsLost {
                    throw ToolError.batchStopped(
                        processed: processed, total: ids.count, detail: Self.describe(failure), handled: handledIDs)
                } catch let absent as ObjectMissing {
                    throw ToolError.batchStopped(
                        processed: processed, total: ids.count, detail: absent.detail, handled: handledIDs)
                }
            }
            guard processed > 0 else { return BatchOutcome(processed: 0, missing: missing) }
            let sameMailbox = target.map { destination in sources.contains { $0.mailbox == destination.mailbox } } ?? false
            let back = sameMailbox ? nil : await readBack(sources: sources, destination: target, removes: removes)
            return BatchOutcome(processed: processed, missing: missing, readBack: back)
        }
    }

    public func moveMessages(_ ids: [EmailID], toAccount: String, toMailbox: String) async throws -> BatchOutcome {
        try await batch(ids, command: MailTerms.Commands.move, destination: (toAccount, toMailbox))
    }

    public func duplicateMessages(_ ids: [EmailID], toAccount: String, toMailbox: String) async throws
        -> BatchOutcome
    {
        try await batch(ids, command: MailTerms.Commands.duplicate, destination: (toAccount, toMailbox))
    }

    public func deleteMessages(_ ids: [EmailID]) async throws -> BatchOutcome {
        try await batch(ids, command: MailTerms.Commands.delete, destination: nil)
    }

    public func saveAttachment(_ object: MailObject, toPath path: String) async throws {
        try await perform(writes: true) {
            guard let attachment = try await resolved(object) else { throw ToolError.notFound(id: "attachment") }
            try await session.send(
                MailTerms.Commands.save.event(direct: .specifier(attachment), [("in", .file(path))]))
        }
    }

    public func checkForNewMail(account: String?) async throws {
        try await perform(writes: true) {
            var fields: [(String, EventValue)] = []
            if let account { fields = [("for", .specifier(try await locateAccount(account)))] }
            try await session.send(MailTerms.Commands.checkForNewMail.event(fields))
        }
    }

    public func synchronize(account: String) async throws {
        try await perform(writes: true) {
            let target = try await locateAccount(account)
            try await session.send(MailTerms.Commands.synchronize.event([("with", .specifier(target))]))
        }
    }

    public func importMailbox(path: String) async throws {
        _ = try await perform(writes: true) {
            try await session.send(MailTerms.Commands.importMailMailbox.event([("at", .file(path))]))
        }
    }

    public func openMailto(_ URL: String) async throws {
        _ = try await perform(writes: true) {
            try await session.send(MailTerms.Commands.mailto.event(direct: .text(URL)))
        }
    }
}
