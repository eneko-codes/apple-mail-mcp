import Foundation

extension EventMailStore {

    func outgoing(_ reference: Specifier, includeContent: Bool) async throws -> OutgoingMessage {
        let identifier = try Reading(MailTerms.outgoingID).integer(try await session.read(MailTerms.outgoingID, of: reference))
        let sender = try Reading(MailTerms.outgoingSender).text(try await session.read(MailTerms.outgoingSender, of: reference))
        let subject = try Reading(MailTerms.outgoingSubject).text(try await session.read(MailTerms.outgoingSubject, of: reference))
        let visible = try Reading(MailTerms.outgoingVisible).boolean(
            try await session.read(MailTerms.outgoingVisible, of: reference))
        let to = try await recipients(MailTerms.toRecipient, of: reference)
        let cc = try await recipients(MailTerms.ccRecipient, of: reference)
        let bcc = try await recipients(MailTerms.bccRecipient, of: reference)
        var content: String?
        if includeContent {
            content = try Reading(MailTerms.outgoingContent).text(
                try await session.read(MailTerms.outgoingContent, of: reference))
        }
        return OutgoingMessage(
            id: identifier, sender: sender, subject: subject, visible: visible, to: to, cc: cc, bcc: bcc,
            content: content)
    }

    public func outgoingMessages() async throws -> OutgoingListing {
        try await perform(writes: false) {
            let references = try session.specifiers(of: try await session.get(.application.every(MailTerms.outgoingMessage)))
            var result: [OutgoingMessage] = []
            var unreadable = 0
            var firstProblem: String?
            for reference in references {
                do {
                    result.append(try await outgoing(reference, includeContent: false))
                } catch let problem as ToolError where problem.isOneRowUnreadable {
                    unreadable += 1
                    firstProblem = firstProblem ?? problem.brief
                }
            }
            return OutgoingListing(rows: result, unreadable: unreadable, firstProblem: firstProblem)
        }
    }

    public func outgoingMessage(id: Int) async throws -> OutgoingMessage? {
        try await perform(writes: false) {
            guard let reference = try await locateOutgoing(id) else { return nil }
            return try await outgoing(reference, includeContent: true)
        }
    }

    func addRecipients(_ addresses: [String], field: RecipientField, to message: Specifier) async throws {
        let kind = MailTerms.recipientKind(for: field)
        for address in addresses {
            try await session.send(
                MailTerms.Commands.make.event(
                    [
                        ("new", .type(kind)),
                        ("at", .insertion(position: MailTerms.endOfContainer, of: message.every(kind))),
                        ("with properties", .record([RecordField(MailTerms.recipientAddress.code, .text(address))])),
                    ], subject: message))
        }
    }

    func settledOutgoing(
        _ reference: Specifier, includeContent: Bool, until expected: (OutgoingMessage) -> Bool
    ) async throws -> (message: OutgoingMessage, settled: Bool) {
        var latest: OutgoingMessage?
        let agreed = try await settled {
            let read = try await outgoing(reference, includeContent: includeContent)
            latest = read
            return expected(read)
        }
        guard let latest else { throw ToolError.unexpectedReply(property: "outgoing message", found: "no reading") }
        return (latest, agreed)
    }

    public func createOutgoingMessage(_ draft: OutgoingDraft) async throws -> OutgoingMessage {
        try await perform(writes: true) {
            let properties: [RecordField] = [
                RecordField(MailTerms.outgoingSubject.code, .text(draft.subject)),
                RecordField(MailTerms.outgoingContent.code, .text(draft.body)),
                RecordField(MailTerms.outgoingVisible.code, .boolean(draft.visible)),
            ]
            let reply = try await session.send(
                MailTerms.Commands.make.event(
                    [("new", .type(MailTerms.outgoingMessage)), ("with properties", .record(properties))],
                    subject: .application))
            guard case .specifier(let reference) = reply else {
                throw ToolError.stoppedAfter(
                    done: "asking Mail to make a message",
                    detail: "Mail did not return the outgoing message, so a draft may exist without its id: list the outgoing messages.")
            }
            let identifier = try Reading(MailTerms.outgoingID).integer(try await session.read(MailTerms.outgoingID, of: reference))
            do {
                if let sender = draft.from, !sender.isEmpty {
                    try await session.set(MailTerms.outgoingSender.code, of: reference, to: .text(sender))
                }
                try await addRecipients(draft.to, field: .to, to: reference)
                try await addRecipients(draft.cc, field: .cc, to: reference)
                try await addRecipients(draft.bcc, field: .bcc, to: reference)
            } catch let failure as EventFailure where !failure.mailIsLost {
                throw ToolError.stoppedAfter(
                    done: "making the draft (outgoing message id \(identifier))", detail: Self.describe(failure))
            }
            let (message, agreed) = try await settledOutgoing(reference, includeContent: true) {
                $0.subject == draft.subject && $0.to.count == draft.to.count && $0.cc.count == draft.cc.count
                    && $0.bcc.count == draft.bcc.count
            }
            guard agreed else {
                throw ToolError.stoppedAfter(
                    done: "making the draft (outgoing message id \(identifier))",
                    detail: "its subject or recipients still read as before after \(Configuration.settleLimit.components.seconds) seconds, so nothing is claimed about its state.")
            }
            return message
        }
    }

    public func updateOutgoingMessage(id: Int, _ update: OutgoingUpdate) async throws -> OutgoingMessage? {
        try await perform(writes: true) {
            guard let reference = try await locateOutgoing(id) else { return nil }
            let before = try await outgoing(reference, includeContent: false)
            if let sender = update.from { try await session.set(MailTerms.outgoingSender.code, of: reference, to: .text(sender)) }
            if let subject = update.subject { try await session.set(MailTerms.outgoingSubject.code, of: reference, to: .text(subject)) }
            if let content = update.content { try await session.set(MailTerms.outgoingContent.code, of: reference, to: .text(content)) }
            if let visible = update.visible { try await session.set(MailTerms.outgoingVisible.code, of: reference, to: .boolean(visible)) }
            try await addRecipients(update.addTo, field: .to, to: reference)
            try await addRecipients(update.addCc, field: .cc, to: reference)
            try await addRecipients(update.addBcc, field: .bcc, to: reference)
            let (message, agreed) = try await settledOutgoing(reference, includeContent: true) { read in
                read.to.count == before.to.count + update.addTo.count
                    && read.cc.count == before.cc.count + update.addCc.count
                    && read.bcc.count == before.bcc.count + update.addBcc.count
                    && (update.subject.map { $0 == read.subject } ?? true)
            }
            guard agreed else {
                throw ToolError.stoppedAfter(
                    done: "updating outgoing message \(id)",
                    detail: "its recipients still read as before after \(Configuration.settleLimit.components.seconds) seconds, so nothing is claimed about its state.")
            }
            return message
        }
    }

    public func compose(_ command: ComposeCommand, from id: EmailID, openingWindow: Bool) async throws
        -> OutgoingMessage?
    {
        try await perform(writes: true) {
            guard let message = try await resolved(.message(id)) else { return nil }
            var fields: [(String, EventValue)] = [("opening window", .boolean(openingWindow))]
            let term: CommandTerm
            switch command {
            case .reply:
                term = MailTerms.Commands.reply
                fields.append(("reply to all", .boolean(false)))
            case .replyToAll:
                term = MailTerms.Commands.reply
                fields.append(("reply to all", .boolean(true)))
            case .forward: term = MailTerms.Commands.forward
            case .redirect: term = MailTerms.Commands.redirect
            }
            let reply = try await session.send(term.event(direct: .specifier(message), fields))
            guard case .specifier(let reference) = reply else {
                throw ToolError.stoppedAfter(
                    done: "asking Mail to compose",
                    detail: "Mail did not return the outgoing message, so a draft may exist: list the outgoing messages.")
            }
            return try await outgoing(reference, includeContent: true)
        }
    }

    public func saveOutgoingMessage(id: Int) async throws {
        try await perform(writes: true) {
            guard let reference = try await locateOutgoing(id) else { throw ToolError.outgoingNotFound(id: id) }
            try await session.send(MailTerms.Commands.save.event(direct: .specifier(reference)))
        }
    }

    func draftAttachmentCount(of reference: Specifier) async throws -> Int {
        do {
            return try await session.count(MailTerms.attachment, of: reference.property(MailTerms.outgoingContent.code))
        } catch let failure as EventFailure where !failure.mailIsLost {
            throw ToolError.readFailed(property: "count of the attachments of a draft", number: failure.number, detail: failure.message)
        }
    }

    public func attachmentCount(ofOutgoingMessage id: Int) async throws -> Int {
        try await perform(writes: false) {
            guard let reference = try await locateOutgoing(id) else { throw ToolError.outgoingNotFound(id: id) }
            return try await draftAttachmentCount(of: reference)
        }
    }

    public func addAttachments(paths: [String], toOutgoingMessage id: Int) async throws {
        try await perform(writes: true) {
            guard let reference = try await locateOutgoing(id) else { throw ToolError.outgoingNotFound(id: id) }
            let content = reference.property(MailTerms.outgoingContent.code)
            let before = try await draftAttachmentCount(of: reference)
            var added = 0
            for path in paths {
                do {
                    try await session.send(
                        MailTerms.Commands.make.event(
                            [
                                ("new", .type(MailTerms.attachment)),
                                ("at", .insertion(position: MailTerms.endOfContainer, of: content.every(MailTerms.attachment))),
                                ("with properties", .record([RecordField(MailTerms.attachmentFileName.code, .file(path))])),
                            ], subject: reference))
                } catch let failure as EventFailure where !failure.mailIsLost {
                    throw ToolError.stoppedAfter(
                        done: "attaching \(added) of \(paths.count) files", detail: Self.describe(failure))
                }
                let target = before + added + 1
                let grown = try await settled {
                    do { return try await draftAttachmentCount(of: reference) >= target } catch is ToolError { return false }
                }
                guard grown else {
                    throw ToolError.stoppedAfter(
                        done: "asking Mail to attach file \(added + 1) of \(paths.count)",
                        detail: "the count of the draft's attachments did not reach \(target) within \(Configuration.settleLimit.components.seconds) seconds, so it is not known whether it was attached.")
                }
                added += 1
            }
            ledger.expect(id, before + added)
        }
    }

    public func send(outgoingMessageID: Int, expecting: SentReceipt) async throws -> SentReceipt? {
        let prepared: (reference: Specifier, receipt: SentReceipt)? = try await perform(writes: false) {
            guard let reference = try await locateOutgoing(outgoingMessageID) else { return nil }
            let message = try await outgoing(reference, includeContent: true)
            let count = try await draftAttachmentCount(of: reference)
            if let expected = ledger.expected(outgoingMessageID), count < expected {
                throw ToolError.attachmentsMissing(expected: expected, found: count)
            }
            let receipt = SentReceipt(message, attachmentCount: count)
            try receipt.ensureUnchanged(since: expecting)
            return (reference, receipt)
        }
        guard let prepared else { return nil }
        let reply: EventValue
        do {
            reply = try await session.send(MailTerms.Commands.send.event(direct: .specifier(prepared.reference)))
        } catch let failure as EventFailure {
            throw ToolError.sendOutcomeUnknown(tool: ToolCatalog.sendName, detail: Self.describe(failure))
        } catch {
            throw ToolError.sendOutcomeUnknown(tool: ToolCatalog.sendName, detail: "the send event ended unexpectedly")
        }
        guard case .boolean(true) = reply else {
            throw ToolError.sendOutcomeUnknown(
                tool: ToolCatalog.sendName,
                detail: "Mail answered the send command with \(reply.typeName) instead of true.")
        }
        return prepared.receipt
    }
}
