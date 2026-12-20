import Foundation

extension MailTools {

    static let mailApplication = TouchedObject(name: "Mail")

    func getApplication(_ arguments: Arguments) async throws -> ToolReply {
        let values = try await store.values(of: .application, Properties.application) ?? [:]
        return ToolReply(
            format.properties("Mail application properties", Properties.application, values), objects: [Self.mailApplication])
    }

    static let settingsThatSendCopies = ["always bcc myself", "always cc myself"]

    func updateApplication(_ arguments: Arguments) async throws -> ToolReply {
        let values = try arguments.propertyValues(Properties.application)
        guard !values.isEmpty else { throw ToolError.nothingToChange(tool: ToolCatalog.updateApplicationName) }
        concerning([Self.mailApplication])
        if Self.settingsThatSendCopies.contains(where: { values[$0] == .boolean(true) }) {
            try requireConfirmation(arguments, tool: ToolCatalog.updateApplicationName)
        }
        let current = try await verified(values, of: .application)
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, format.changed("Changed. Mail now holds:", Properties.application, current)),
            objects: [Self.mailApplication])
    }

    func verified(
        _ values: [String: PropertyValue], of object: MailObject, what: String = "object",
        listedBy: String = ToolCatalog.accountsName
    ) async throws -> [String: PropertyValue] {
        guard let current = try await store.setValues(values, of: object) else {
            throw ToolError.notListed(what: what, listedBy: listedBy)
        }
        for (name, wanted) in values {
            if case .unread(let number)? = current[name] { throw ToolError.notReadBack(property: name, number: number) }
            if !Self.same(current[name], wanted) { throw ToolError.writeNotKept(property: name) }
        }
        return current
    }

    static func same(_ read: PropertyValue?, _ wanted: PropertyValue) -> Bool {
        switch (read, wanted) {
        case (.real(let left)?, .real(let right)): return abs(left - right) < 0.0001
        case (.integer(let left)?, .real(let right)), (.real(let right)?, .integer(let left)): return Double(left) == right
        case (.mailbox(_, let left)?, .mailbox(_, let right)): return left == right
        default: return read == wanted
        }
    }

    func accounts(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(
            defaultLimit: Configuration.accountLimit, limits: Configuration.accountLimitRange)
        let everyAccount = try await store.accounts()
        let rows = Self.accountRows(everyAccount)
        var shown: [Format.AccountRow] = []
        let text = ToolStandard.page(
            of: rows, limit: page.limit, offset: page.offset, things: "rows", notices: arguments.notices
        ) {
            shown = $0
            return format.accounts(rows: $0, accountCount: everyAccount.count)
        }
        var names: [String] = []
        for row in shown {
            switch row {
            case .account(let name, _), .addresses(let name, _): if !names.contains(name) { names.append(name) }
            }
        }
        return ToolReply(text, objects: names.map { TouchedObject(name: $0) }, count: everyAccount.count)
    }

    static func accountRows(_ accounts: [AccountInfo]) -> [Format.AccountRow] {
        MessagePaging.listed(accounts, by: \.name).flatMap { account -> [Format.AccountRow] in
            let size = Configuration.addressesPerRow
            let later = stride(from: size, to: account.addresses.count, by: size).map {
                Format.AccountRow.addresses(
                    account: account.name, Array(account.addresses[$0...].prefix(size)))
            }
            return [.account(name: account.name, addresses: Array(account.addresses.prefix(size)))] + later
        }
    }

    static func mailboxObject(account: String, name: String) -> TouchedObject {
        TouchedObject(name: Names.mailbox(account: account, name: name))
    }

    func mailboxes(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.optionalString("account")
        let page = try arguments.page(
            defaultLimit: Configuration.mailboxLimit, limits: Configuration.mailboxLimitRange)
        let every = try await store.mailboxes(account: account)
        let rows = MessagePaging.listed(every, by: \.account).sortedWithinAccounts()
        var shown: [MailboxInfo] = []
        let text = ToolStandard.page(
            of: rows, limit: page.limit, offset: page.offset, things: "rows", notices: arguments.notices
        ) {
            shown = $0
            return format.mailboxes(rows: $0, mailboxCount: rows.count, accountCount: Set(rows.map(\.account)).count)
        }
        return ToolReply(
            text, objects: shown.map { Self.mailboxObject(account: $0.account, name: $0.name) }, count: rows.count)
    }

    func search(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.requiredString("account")
        let mailbox = try arguments.requiredString("mailbox")
        let subject = try arguments.optionalString("subject")
        let sender = try arguments.optionalString("sender")
        let readStatus = try arguments.optionalBool("read_status")
        let from = try arguments.optionalDate("from_date")?.date
        let to = try arguments.optionalDate("to_date").map { parsed in
            endOf(parsed.precision, startingAt: parsed.date)
        }
        if let from, let to, to < from {
            throw ToolError.datesOutOfOrder(
                from: try arguments.optionalString("from_date") ?? "",
                to: try arguments.optionalString("to_date") ?? "")
        }
        let page = try arguments.page(
            defaultLimit: Configuration.searchLimit, limits: Configuration.searchLimitRange)
        concerning([Self.mailboxObject(account: account, name: mailbox)])

        var scope = ["in \(ToolStandard.echo(mailbox)) without its sub-mailboxes", "account \(ToolStandard.echo(account))"]
        if let subject { scope.append("subject '\(ToolStandard.echo(subject))'") }
        if let sender { scope.append("sender '\(ToolStandard.echo(sender))'") }
        if let from { scope.append("from \(format.stamp(from))") }
        if let to { scope.append("to \(format.stamp(to))") }
        if let readStatus { scope.append(readStatus ? "read only" : "unread only") }
        let described = scope.joined(separator: " · ")

        return try await searchPage(
            MessageQuery(
                account: account, mailbox: mailbox, subject: subject, sender: sender, from: from,
                to: to, readStatus: readStatus),
            page: page, described: described, notices: arguments.notices)
    }

    func unreadableNotice(_ count: Int, first: String?, things: String) -> String? {
        guard count > 0 else { return nil }
        return "\(count) of the \(things) in this range could not be read (\(first ?? "a read failed")) and are not shown."
    }

    private func searchPage(
        _ query: MessageQuery, page: (limit: Int, offset: Int), described: String, notices: [String]
    ) async throws -> ToolReply {
        var size = page.limit
        var result = try await store.search(
            query, offset: page.offset, limit: size, timeLimit: Configuration.readTimeLimit)
        var text = ""
        var rows: [MessageSummary] = []
        while true {
            var extra = notices
            switch result.stopped {
            case .timeLimit?:
                extra.append(
                    Notice.partial(
                        after: result.rows.count, things: "messages", narrowBy: "limit, subject, sender, from_date or to_date"))
            case .mailboxChanged?:
                extra.append(
                    Notice.scanStopped(
                        after: result.rows.count, things: "messages", narrowBy: "limit, subject, sender, from_date or to_date"))
            case nil:
                break
            }
            rows = Array(result.rows.prefix(size))
            let everyRowShown = rows.count == result.rows.count
            if everyRowShown,
                let unread = unreadableNotice(result.unreadable, first: result.firstProblem, things: "messages")
            {
                extra.append(unread)
            }
            let covered = rows.count + (everyRowShown ? result.unreadable : 0)
            let position =
                rows.isEmpty && result.stopped != nil
                ? nil
                : Notice.page(offset: page.offset, count: covered, total: result.total, things: "messages")
            text = ToolStandard.withNotices(
                extra + Format.clipNotices(for: rows) + [position].compactMap { $0 },
                format.searchResults(rows: rows, total: result.total, stopped: result.stopped != nil, describing: described))
            guard text.utf16.count > ToolStandard.longestResult, size > 1 else { break }
            size /= 2
            result = MessagePage(
                rows: Array(result.rows.prefix(size)), total: result.total, stopped: result.stopped,
                unreadable: result.unreadable, firstProblem: result.firstProblem)
        }
        return ToolReply(text, objects: rows.map(format.touched), count: rows.count)
    }

    func get(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.messageID("id")
        let window = try arguments.window()
        guard let message = try await store.fetch(id: id) else {
            throw ToolError.notFound(id: id.encoded)
        }
        let state = try await store.values(of: .message(id), Properties.messageFacts) ?? [:]
        let attachments = try await store.list(
            .attachment, in: .message(id), Properties.attachment, offset: 0, limit: 0)
        let text = ToolStandard.fitting(window.maxCharacters) {
            format.detail(
                message, characterOffset: window.characterOffset, maxCharacters: $0,
                notices: arguments.notices, state: state, attachmentCount: attachments.total)
        }
        return ToolReply(text, objects: [format.touched(message)])
    }

    func presentMessages(_ batch: [(id: EmailID, expected: String?)]) async throws -> [MessageSummary?] {
        let present = try await store.summaries(of: batch.map(\.id))
        concerning(present.compactMap { $0 }.map(format.touched))
        var differences: [NameDifference] = []
        for (index, entry) in batch.enumerated() {
            guard let expected = entry.expected, let found = present[index] else { continue }
            if !Names.same(expected, found.subject) {
                differences.append(NameDifference(position: index + 1, expected: expected, present: found.subject))
            }
        }
        guard differences.isEmpty else {
            throw ToolError.namesMismatch(kind: "message", differences: differences, total: batch.count)
        }
        return present
    }

    func running(
        _ work: () async throws -> BatchOutcome, batch: [(id: EmailID, expected: String?)], present: [MessageSummary?]
    ) async throws -> BatchOutcome {
        do {
            return try await work()
        } catch ToolError.batchStopped(let processed, let total, let detail, let handled, _) {
            let names = handled.compactMap { id in
                batch.firstIndex { $0.id == id }.flatMap { present[$0] }.map(format.messageName)
            }
            throw ToolError.batchStopped(
                processed: processed, total: total, detail: detail, handled: handled, handledNames: names)
        }
    }

    func messageReceipt(
        _ outcome: BatchOutcome, did verb: String, batch: [(id: EmailID, expected: String?)],
        present: [MessageSummary?], destination: String?, notices: [String]
    ) -> ToolReply {
        var touched: [MessageSummary] = []
        var notFound: [String] = []
        for (index, entry) in batch.enumerated() {
            if let found = present[index], !outcome.missing.contains(entry.id) {
                touched.append(found)
            } else {
                notFound.append(entry.expected.map { "'\($0)' (id=\(entry.id.encoded))" } ?? "id=\(entry.id.encoded)")
            }
        }
        let text = format.batch(
            outcome, did: verb, requested: batch.count, destination: destination,
            names: touched.map(format.messageName), notFound: notFound)
        return ToolReply(
            ToolStandard.withNotices(notices, text), objects: touched.map(format.touched), count: outcome.processed)
    }

    func move(_ arguments: Arguments) async throws -> ToolReply {
        let batch = try arguments.messageBatch(requiringNames: true)
        let account = try arguments.requiredString("to_account")
        let mailbox = try arguments.requiredString("to_mailbox")
        let destination = PropertyValue.mailbox(account: account, name: mailbox)
        if Self.namesADiscardingMailbox(destination) {
            throw ToolError.discardingDestination(mailbox: Names.mailbox(account: account, name: mailbox))
        }
        let present = try await presentMessages(batch)
        if try await namesTheTrashOrJunkOfMail(destination) {
            throw ToolError.discardingDestination(mailbox: Names.mailbox(account: account, name: mailbox))
        }
        let outcome = try await running(
            { try await store.moveMessages(batch.map(\.id), toAccount: account, toMailbox: mailbox) }, batch: batch,
            present: present)
        return messageReceipt(
            outcome, did: "Moved", batch: batch, present: present,
            destination: Names.mailbox(account: account, name: mailbox), notices: arguments.notices)
    }

    func duplicate(_ arguments: Arguments) async throws -> ToolReply {
        let batch = try arguments.messageBatch(requiringNames: false)
        let account = try arguments.requiredString("to_account")
        let mailbox = try arguments.requiredString("to_mailbox")
        let present = try await presentMessages(batch)
        let outcome = try await running(
            { try await store.duplicateMessages(batch.map(\.id), toAccount: account, toMailbox: mailbox) }, batch: batch,
            present: present)
        return messageReceipt(
            outcome, did: "Copied", batch: batch, present: present,
            destination: Names.mailbox(account: account, name: mailbox), notices: arguments.notices)
    }

    func delete(_ arguments: Arguments) async throws -> ToolReply {
        let batch = try arguments.messageBatch(requiringNames: true)
        try requireConfirmation(arguments, tool: ToolCatalog.deleteName)
        let present = try await presentMessages(batch)
        let outcome = try await running({ try await store.deleteMessages(batch.map(\.id)) }, batch: batch, present: present)
        return messageReceipt(
            outcome, did: "Deleted", batch: batch, present: present, destination: nil, notices: arguments.notices)
    }

    func listOutgoing(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(
            defaultLimit: Configuration.outgoingLimit, limits: Configuration.outgoingLimitRange)
        let listing = try await store.outgoingMessages()
        let every = listing.rows
        var shown: [OutgoingMessage] = []
        var notices = arguments.notices + Format.outgoingClipNotices(for: every)
        if let unread = unreadableNotice(listing.unreadable, first: listing.firstProblem, things: "outgoing messages") {
            notices.append(unread)
        }
        let text = ToolStandard.page(
            of: every, limit: page.limit, offset: page.offset, things: "outgoing messages", notices: notices
        ) {
            shown = $0
            return format.outgoingList(rows: $0, total: every.count)
        }
        return ToolReply(text, objects: shown.map(Format.touched), count: every.count)
    }

    func getOutgoing(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.identifier("id")
        let window = try arguments.window()
        guard let message = try await store.outgoingMessage(id: id) else {
            throw ToolError.outgoingNotFound(id: id)
        }
        concerning([Format.touched(message)])
        let signature = try await store.values(of: .outgoingMessage(id), [Properties.outgoingSignature])?["message signature"]
        let name = signature.flatMap { $0 == .missing ? nil : $0.shown }
        let attached = try await store.attachmentCount(ofOutgoingMessage: id)
        let text = ToolStandard.fitting(window.maxCharacters) {
            format.outgoingDetail(
                message, characterOffset: window.characterOffset, maxCharacters: $0,
                notices: arguments.notices, signature: name, attachmentCount: attached)
        }
        return ToolReply(text, objects: [Format.touched(message)])
    }

    func createOutgoing(_ arguments: Arguments) async throws -> ToolReply {
        let to = try arguments.addresses("to_recipients", required: false)
        let cc = try arguments.addresses("cc_recipients", required: false)
        let bcc = try arguments.addresses("bcc_recipients", required: false)
        let subject = try arguments.requiredString("subject")
        guard let content = try arguments.optionalText("content") else { throw ToolError.missingArgument("content") }
        let requestedSender = try arguments.optionalString("sender")
        let attachments = try access.files(try arguments.stringArray("attachments"))
        let signature = try arguments.optionalString("message_signature")
        let visible = try arguments.bool("visible")
        let saves = try arguments.bool("save")
        let sender = try await resolvedSender(requestedSender)
        try await requireSignature(signature)
        let draft = OutgoingDraft(
            to: to, cc: cc, bcc: bcc, subject: subject, body: content, from: sender,
            visible: visible, save: false)
        let message = try await store.createOutgoingMessage(draft)
        concerning([Format.touched(message)])
        let extra: String
        do {
            extra = try await attach(attachments, signature: signature, to: message.id)
            if saves { try await store.saveOutgoingMessage(id: message.id) }
        } catch {
            throw ToolError.stoppedAfter(
                done: "creating outgoing message \(message.id) (it stays in Mail until it is sent or removed by hand there, and nothing was sent; "
                    + "\(ToolCatalog.getOutgoingName) reads it and \(ToolCatalog.updateOutgoingName) completes it)",
                detail: (error as? ToolError)?.message ?? error.localizedDescription)
        }
        return try await outgoingResult(message, heading: "Created. Nothing was sent. \(Self.draftStays)\(extra)", notices: arguments.notices)
    }

    static let draftStays = "The draft stays in Mail until it is sent or removed by hand in Mail; no tool here can remove it."

    func updateOutgoing(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.identifier("id")
        let requestedSender = try arguments.optionalString("sender")
        let update = OutgoingUpdate(
            from: requestedSender,
            subject: try arguments.optionalString("subject"),
            content: try arguments.optionalText("content"),
            visible: try arguments.optionalBool("visible"),
            addTo: try arguments.addresses("to_recipients", required: false),
            addCc: try arguments.addresses("cc_recipients", required: false),
            addBcc: try arguments.addresses("bcc_recipients", required: false))
        let mode = try arguments.choice("content_mode", from: ["replace", "prepend", "append"])
        if update.content != nil, mode == nil { throw ToolError.missingArgument("content_mode") }
        if update.content == nil, mode != nil {
            throw ToolError.badArgument(name: "content_mode", reason: "it needs 'content'")
        }
        let attachments = try access.files(try arguments.stringArray("attachments"))
        let signature = try arguments.optionalString("message_signature")
        guard !update.isEmpty || !attachments.isEmpty || signature != nil else {
            throw ToolError.nothingToChange(tool: ToolCatalog.updateOutgoingName)
        }
        var change = update
        change.from = try await resolvedSender(requestedSender)
        try await requireSignature(signature)

        if let text = update.content, let mode, mode != "replace" {
            guard let current = try await store.outgoingMessage(id: id) else {
                throw ToolError.outgoingNotFound(id: id)
            }
            change.content = mode == "prepend" ? text + (current.content ?? "") : (current.content ?? "") + text
        }
        guard let message = try await store.updateOutgoingMessage(id: id, change) else {
            throw ToolError.outgoingNotFound(id: id)
        }
        concerning([Format.touched(message)])
        let extra: String
        do {
            extra = try await attach(attachments, signature: signature, to: id)
        } catch {
            throw ToolError.stoppedAfter(
                done: "changing outgoing message \(id) (its text, subject and recipients were changed; nothing was sent)",
                detail: (error as? ToolError)?.message ?? error.localizedDescription)
        }
        let plain = update.content == nil ? "" : " Mail keeps the content as plain text, so a reply's quoted text loses its formatting."
        return try await outgoingResult(message, heading: "Changed. Nothing was sent.\(plain)\(extra)", notices: arguments.notices)
    }

    func compose(_ arguments: Arguments, command: ComposeCommand?) async throws -> ToolReply {
        let id = try arguments.messageID("id")
        let opening = try arguments.bool("opening_window")
        let replyToAll = command == nil ? try arguments.bool("reply_to_all") : false
        let chosen = command ?? (replyToAll ? .replyToAll : .reply)
        let source = try await store.summaries(of: [id]).first ?? nil
        if let source { concerning([format.touched(source)]) }
        guard let message = try await store.compose(chosen, from: id, openingWindow: opening) else {
            throw ToolError.notFound(id: id.encoded)
        }
        let origin = source.map { " from the message \(ToolStandard.echo(format.messageName($0)))" } ?? ""
        var reply = try await outgoingResult(
            message, heading: "Created\(origin). Nothing was sent. \(Self.draftStays)", notices: arguments.notices)
        if let source { reply.objects.insert(format.touched(source), at: 0) }
        return reply
    }

    private func requireSignature(_ name: String?) async throws {
        guard let name else { return }
        guard try await store.values(of: .signature(name), [Properties.signature[0]]) != nil else {
            throw ToolError.notListed(what: "signature", listedBy: ToolCatalog.listSignaturesName)
        }
    }

    private func attach(_ paths: [String], signature: String?, to id: Int) async throws -> String {
        var report = ""
        if !paths.isEmpty {
            try await store.addAttachments(paths: paths, toOutgoingMessage: id)
            report += " \(Format.plural(paths.count, "attachment")) asked for."
        }
        if let signature {
            _ = try await verified(["message signature": .named(signature)], of: .outgoingMessage(id))
        }
        return report
    }

    private func outgoingResult(_ message: OutgoingMessage, heading: String, notices: [String]) async throws -> ToolReply {
        let signature = try await store.values(of: .outgoingMessage(message.id), [Properties.outgoingSignature])?["message signature"]
        let name = signature.flatMap { $0 == .missing ? nil : $0.shown }
        let attached = try await store.attachmentCount(ofOutgoingMessage: message.id)
        let text = ToolStandard.fitting(Configuration.defaultMaxCharacters) {
            format.outgoingDetail(
                message, characterOffset: 0, maxCharacters: $0, notices: notices, heading: heading, signature: name,
                attachmentCount: attached)
        }
        return ToolReply(text, objects: [Format.touched(message)])
    }

    func send(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.identifier("id")
        let expectedName = try arguments.requiredString("expected_name")
        try requireConfirmation(arguments, tool: ToolCatalog.sendName)
        guard let pending = try await store.outgoingMessage(id: id) else {
            throw ToolError.outgoingNotFound(id: id)
        }
        concerning([Format.touched(pending)])
        guard !(pending.to + pending.cc + pending.bcc).isEmpty else { throw ToolError.noRecipients }
        try requireName(expectedName, is: Format.recipientNames(pending), kind: "recipients of the outgoing message")
        let attached = try await store.attachmentCount(ofOutgoingMessage: id)
        let expected = SentReceipt(pending, attachmentCount: attached)
        guard let receipt = try await store.send(outgoingMessageID: id, expecting: expected) else {
            throw ToolError.outgoingNotFound(id: id)
        }
        return ToolReply(
            ToolStandard.withNotices(arguments.notices, format.sent(receipt)), objects: [Format.touched(pending)])
    }

    func check(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.optionalString("account")
        let touched = account.map { [TouchedObject(name: $0)] } ?? [Self.mailApplication]
        concerning(touched)
        try await store.checkForNewMail(account: account)
        return ToolReply(
            "Mail was asked to check for new mail in "
                + (account.map { "account \(ToolStandard.echo($0))" } ?? "every account")
                + ". It does so in the background; nothing was read back.",
            objects: touched)
    }

    func synchronize(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.requiredString("account")
        concerning([TouchedObject(name: account)])
        try await store.synchronize(account: account)
        return ToolReply(
            "Mail was asked to synchronize account \(ToolStandard.echo(account)). It does so in the background; nothing was read back.",
            objects: [TouchedObject(name: account)])
    }

    func importMailbox(_ arguments: Arguments) async throws -> ToolReply {
        let raw = try arguments.requiredString("path")
        guard UserHome.expandingTilde(in: raw).hasPrefix("/") else { throw ToolError.notAbsolutePath(raw) }
        let path = try access.existing(raw, directories: true)
        let touched = TouchedObject(name: URL(fileURLWithPath: path).lastPathComponent, identifier: path)
        concerning([touched])
        try await store.importMailbox(path: path)
        return ToolReply(
            "Mail was asked to import \(ToolStandard.echo(path)). It does so in the background; what it imported was not read back.",
            objects: [touched])
    }

    func mailto(_ arguments: Arguments) async throws -> ToolReply {
        let url = try arguments.requiredString("url")
        guard url.lowercased().hasPrefix("mailto:") else { throw ToolError.notMailtoURL(url) }
        let components = URLComponents(string: url)
        let recipients = (components?.path ?? "").removingPercentEncoding ?? ""
        let subject = components?.queryItems?.first { $0.name.lowercased() == "subject" }?.value
        let touched = TouchedObject(
            name: ToolStandard.echo(Format.oneLine(subject ?? (recipients.isEmpty ? "New message" : recipients))),
            identifier: nil)
        concerning([touched])
        try await store.openMailto(url)
        let described = [recipients.isEmpty ? nil : "to \(ToolStandard.echo(Format.oneLine(recipients)))", subject.map { "with the subject '\(ToolStandard.echo(Format.oneLine($0)))'" }]
            .compactMap { $0 }.joined(separator: " ")
        return ToolReply(
            "Mail was asked to open a new message window\(described.isEmpty ? "" : " " + described). Nothing was sent.",
            objects: [touched])
    }

    func resolvedSender(_ requested: String?) async throws -> String? {
        guard let requested, !requested.isEmpty else { return nil }
        let known = try await store.accounts().flatMap(\.addresses)
        guard
            let match = known.first(where: { $0.caseInsensitiveCompare(requested) == .orderedSame })
        else {
            throw ToolError.unknownSender(requested, known: known)
        }
        return match
    }
}

extension Array where Element == MailboxInfo {
    func sortedWithinAccounts() -> [MailboxInfo] {
        var result: [MailboxInfo] = []
        var start = startIndex
        while start < endIndex {
            var end = start
            while end < endIndex, self[end].account == self[start].account { end += 1 }
            result += MessagePaging.listed(Array(self[start..<end]), by: \.name)
            start = end
        }
        return result
    }
}
