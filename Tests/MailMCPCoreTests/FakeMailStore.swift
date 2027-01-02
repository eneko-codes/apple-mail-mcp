import Foundation

@testable import MailMCPCore

final class FakeMailStore: MailStore, @unchecked Sendable {
    var state: MailAvailability
    var accountList: [AccountInfo]
    var mailboxList: [MailboxInfo]
    var messages: [MessageDetail]
    var generated: [MailboxInfo: GeneratedMailbox] = [:]
    var outgoing: [OutgoingMessage]
    var objects: [MailObject: [String: PropertyValue]] = [:]
    var lists: [String: [[String: PropertyValue]]] = [:]
    var selection: [MessageSummary] = []
    var viewerSelection: [MessageSummary] = []
    var keepsWrites = true
    var keepsDeletes = true
    var readBackIsEmpty = false
    var applicationState: [String: PropertyValue] { objects[.application] ?? [:] }
    private(set) var written: [(object: MailObject, values: [String: PropertyValue])] = []
    private(set) var created: [(kind: ObjectKind, properties: [String: PropertyValue], container: MailObject?)] = []
    private(set) var deletedObjects: [MailObject] = []
    private(set) var savedAttachments: [(object: MailObject, path: String)] = []
    private(set) var attached: [(paths: [String], id: Int)] = []
    private(set) var saved: [Int] = []

    private(set) var sent: [Int] = []
    private(set) var moved: [(ids: [EmailID], account: String, mailbox: String)] = []
    private(set) var duplicated: [(ids: [EmailID], account: String, mailbox: String)] = []
    private(set) var deleted: [[EmailID]] = []
    private(set) var composed: [(command: ComposeCommand, id: EmailID, openingWindow: Bool)] = []
    private(set) var drafts: [OutgoingDraft] = []
    private(set) var updates: [(id: Int, update: OutgoingUpdate)] = []
    private(set) var checks: [String?] = []
    private(set) var synchronized: [String] = []
    private(set) var imported: [String] = []
    private(set) var mailtos: [String] = []
    var delay: Duration?
    var sendError: (any Error)?
    var beforeSend: ((FakeMailStore) -> Void)?
    var landsAttachments = true
    var duringSave: ((String) -> Void)?
    var saveError: (any Error)?
    private(set) var mailRequests = 0

    private(set) var searchTimeLimits: [Duration] = []
    var costPerRead: Duration = .zero
    private(set) var datesRead: [Int] = []
    private(set) var fieldsRead: [Int] = []

    init(
        state: MailAvailability = .ready,
        accounts: [AccountInfo] = Fixtures.accounts,
        mailboxes: [MailboxInfo] = Fixtures.mailboxes,
        messages: [MessageDetail] = Fixtures.messages,
        outgoing: [OutgoingMessage] = Fixtures.outgoing,
        application: [String: PropertyValue] = Fixtures.application
    ) {
        self.state = state
        self.accountList = accounts
        self.mailboxList = mailboxes
        self.messages = messages
        self.outgoing = outgoing
        self.objects[.application] = application
        for message in messages {
            objects[.message(message.id)] = [
                "read status": .boolean(message.isRead), "flagged status": .boolean(false), "flag index": .integer(-1),
                "junk mail status": .boolean(false), "background color": .choice("none"), "message size": .integer(1234),
                "source": .text("Invented raw source of \(message.subject)."), "all headers": .text("Invented: header"),
            ]
        }
        for message in outgoing { objects[.outgoingMessage(message.id)] = [:] }
        for account in accounts { objects[.account(account.name)] = ["account type": .choice("imap"), "name": .text(account.name)] }
    }

    func availability() -> MailAvailability { state }

    func values(of object: MailObject, _ specs: [PropertySpec]) async throws -> [String: PropertyValue]? {
        mailRequests += 1
        guard let held = objects[object] else { return nil }
        return held.filter { entry in specs.contains { $0.name == entry.key } }
    }

    func setValues(_ values: [String: PropertyValue], of object: MailObject) async throws -> [String: PropertyValue]? {
        mailRequests += 1
        guard objects[object] != nil else { return nil }
        written.append((object, values))
        guard keepsWrites else { return objects[object]?.filter { values.keys.contains($0.key) } }
        var held = objects[object] ?? [:]
        for (name, value) in values { held[name] = value }
        if case .text(let renamed)? = values["name"] {
            objects[object] = nil
            switch object {
            case .rule: objects[.rule(renamed)] = held
            case .signature: objects[.signature(renamed)] = held
            case .account: objects[.account(renamed)] = held
            case .mailbox(let account, _): objects[.mailbox(account: account, name: renamed)] = held
            default: objects[object] = held
            }
        } else {
            objects[object] = held
        }
        return readBackIsEmpty ? [:] : held.filter { values.keys.contains($0.key) }
    }

    func setList(_ kind: ObjectKind, in container: MailObject?, _ rows: [[String: PropertyValue]]) {
        lists["\(kind)|\(String(describing: container))"] = rows
    }

    func list(_ kind: ObjectKind, in container: MailObject?, _ specs: [PropertySpec], offset: Int, limit: Int)
        async throws -> ObjectPage
    {
        mailRequests += 1
        let rows = lists["\(kind)|\(String(describing: container))"] ?? []
        return ObjectPage(total: rows.count, rows: Array(rows.dropFirst(offset).prefix(limit)))
    }

    func createObject(_ kind: ObjectKind, properties: [String: PropertyValue], in container: MailObject?)
        async throws -> MailObject
    {
        mailRequests += 1
        if kind == .ruleCondition, failingCreates.contains("condition") { throw ToolError.storeFailure("Invented failure.") }
        created.append((kind, properties, container))
        let name: String
        if case .text(let text)? = properties["name"] { name = text } else { name = "" }
        switch kind {
        case .rule: objects[.rule(name)] = properties; return .rule(name)
        case .signature: objects[.signature(name)] = properties; return .signature(name)
        case .mailbox:
            var account = ""
            if case .account(let owner)? = container { account = owner }
            objects[.mailbox(account: account, name: name)] = properties
            return .mailbox(account: account, name: name)
        default:
            return container ?? .application
        }
    }

    func deleteObject(_ object: MailObject) async throws {
        mailRequests += 1
        if !keepsDeletes { throw ToolError.storeFailure("Invented failure.") }
        deletedObjects.append(object)
        if case .ruleCondition(let rule, let index) = object {
            let key = "\(ObjectKind.ruleCondition)|\(String(describing: MailObject.rule(rule) as MailObject?))"
            if var rows = lists[key], index >= 1, index <= rows.count {
                rows.remove(at: index - 1)
                lists[key] = rows
            }
        }
        objects[object] = nil
    }

    func messages(of object: MailObject, property: String, offset: Int, limit: Int) async throws -> MessageListing {
        mailRequests += 1
        let all = object == .application ? selection : viewerSelection
        return MessageListing(total: all.count, rows: Array(all.dropFirst(offset).prefix(limit)))
    }

    func saveAttachment(_ object: MailObject, toPath path: String) async throws {
        mailRequests += 1
        savedAttachments.append((object, path))
        if let saveError { throw saveError }
        duringSave?(path)
        if landsAttachments { FileManager.default.createFile(atPath: path, contents: Data("invented attachment".utf8)) }
    }

    func attachmentCount(ofOutgoingMessage id: Int) async throws -> Int {
        mailRequests += 1
        return attached.filter { $0.id == id }.flatMap(\.paths).count
    }

    var failingCreates: Set<String> = []

    func setAttached(_ paths: [String], to id: Int) { attached.append((paths, id)) }

    func saveOutgoingMessage(id: Int) async throws {
        mailRequests += 1
        saved.append(id)
    }

    func addAttachments(paths: [String], toOutgoingMessage id: Int) async throws {
        mailRequests += 1
        attached.append((paths, id))
    }

    func accounts() async throws -> [AccountInfo] {
        mailRequests += 1
        return accountList
    }

    func mailboxes(account: String?) async throws -> [MailboxInfo] {
        mailRequests += 1
        if let account {
            guard accountList.contains(where: { $0.name == account }) else {
                throw ToolError.storeFailure("No account named '\(account)'.")
            }
            return mailboxList.filter { $0.account == account }
        }
        return mailboxList
    }

    func search(_ query: MessageQuery, offset: Int, limit: Int, timeLimit: Duration) async throws -> MessagePage {
        mailRequests += 1
        searchTimeLimits.append(timeLimit)
        datesRead = []
        fieldsRead = []
        guard accountList.contains(where: { $0.name == query.account }) else {
            throw ToolError.storeFailure("No account named '\(query.account)'.")
        }
        guard let info = mailboxList.first(where: { $0.account == query.account && $0.name == query.mailbox })
        else { throw ToolError.storeFailure("No mailbox '\(query.mailbox)' in account '\(query.account)'.") }
        var elapsed = Duration.zero
        let opened: MessagePaging.OpenedMailbox
        if let box = generated[info] {
            opened = MessagePaging.OpenedMailbox(
                count: box.count,
                dateReceived: { index in
                    elapsed += self.costPerRead
                    self.datesRead.append(index)
                    return try box.dateReceived(index)
                },
                fields: { index in
                    elapsed += self.costPerRead
                    self.fieldsRead.append(index)
                    return try box.fields(index)
                })
        } else {
            let held = messages.filter { message in
                message.account == query.account && message.mailbox == query.mailbox
                    && message.dateReceived >= (query.from ?? .distantPast)
                    && message.dateReceived <= (query.to ?? .distantFuture)
                    && (query.subject.map { message.subject.localizedCaseInsensitiveContains($0) } ?? true)
                    && (query.sender.map { message.sender.localizedCaseInsensitiveContains($0) } ?? true)
                    && (query.readStatus.map { message.isRead == $0 } ?? true)
            }
            opened = MessagePaging.OpenedMailbox(
                count: held.count,
                dateReceived: { index in
                    elapsed += self.costPerRead
                    self.datesRead.append(index)
                    return held[index].dateReceived
                },
                fields: { index in
                    elapsed += self.costPerRead
                    self.fieldsRead.append(index)
                    let message = held[index]
                    if self.unreadableIDs.contains(message.id.messageID) {
                        throw ToolError.readFailed(property: "subject", number: -10000, detail: nil)
                    }
                    return MessagePaging.Fields(
                        id: message.id.messageID, subject: message.subject, sender: message.sender,
                        isRead: message.isRead, dateReceived: message.dateReceived)
                })
        }
        return try await MessagePaging.page(
            of: opened, account: query.account, name: query.mailbox, offset: offset, limit: limit,
            isPastDeadline: { elapsed >= timeLimit })
    }

    func fetch(id: EmailID) async throws -> MessageDetail? {
        mailRequests += 1
        if let delay { try? await Task.sleep(for: delay) }
        return messages.first { $0.id == id }
    }

    var readBack: ((Int) -> ReadBack?)?
    var stopsAfter: Int?

    private func stopIfAsked(_ ids: [EmailID]) throws {
        guard let stopsAfter else { return }
        throw ToolError.batchStopped(
            processed: stopsAfter, total: ids.count, detail: "Invented failure.", handled: Array(ids.prefix(stopsAfter)))
    }

    private func outcome(_ ids: [EmailID], removes: Bool, adds: Bool) -> BatchOutcome {
        let known = ids.filter { id in messages.contains { $0.id == id } }
        let back =
            readBack.map { $0(known.count) }
            ?? ReadBack(
                settled: true, removedFromSource: removes ? known.count : nil, addedToDestination: adds ? known.count : nil)
        return BatchOutcome(processed: known.count, missing: ids.filter { !known.contains($0) }, readBack: back)
    }

    func moveMessages(_ ids: [EmailID], toAccount: String, toMailbox: String) async throws -> BatchOutcome {
        mailRequests += 1
        moved.append((ids, toAccount, toMailbox))
        try stopIfAsked(ids)
        return outcome(ids, removes: true, adds: true)
    }

    func duplicateMessages(_ ids: [EmailID], toAccount: String, toMailbox: String) async throws -> BatchOutcome {
        mailRequests += 1
        duplicated.append((ids, toAccount, toMailbox))
        try stopIfAsked(ids)
        return outcome(ids, removes: false, adds: true)
    }

    func deleteMessages(_ ids: [EmailID]) async throws -> BatchOutcome {
        mailRequests += 1
        deleted.append(ids)
        try stopIfAsked(ids)
        return outcome(ids, removes: true, adds: false)
    }

    var unreadableOutgoing = 0
    var unreadableIDs: Set<Int> = []

    func outgoingMessages() async throws -> OutgoingListing {
        mailRequests += 1
        return OutgoingListing(
            rows: outgoing.map { message in
                OutgoingMessage(
                    id: message.id, sender: message.sender, subject: message.subject, visible: message.visible,
                    to: message.to, cc: message.cc, bcc: message.bcc, content: nil)
            }, unreadable: unreadableOutgoing, firstProblem: unreadableOutgoing > 0 ? "subject (error -10000)" : nil)
    }

    private(set) var summarised: [[EmailID]] = []

    func summaries(of ids: [EmailID]) async throws -> [MessageSummary?] {
        mailRequests += 1
        summarised.append(ids)
        return ids.map { id in
            messages.first { $0.id == id }.map {
                MessageSummary(
                    id: $0.id, subject: $0.subject, sender: $0.sender, dateReceived: $0.dateReceived, isRead: $0.isRead,
                    mailbox: $0.mailbox)
            }
        }
    }

    func outgoingMessage(id: Int) async throws -> OutgoingMessage? {
        mailRequests += 1
        return outgoing.first { $0.id == id }
    }

    func createOutgoingMessage(_ draft: OutgoingDraft) async throws -> OutgoingMessage {
        mailRequests += 1
        drafts.append(draft)
        let message = OutgoingMessage(
            id: 9100 + drafts.count, sender: draft.from ?? "tester@example.invalid", subject: draft.subject,
            visible: draft.visible, to: draft.to, cc: draft.cc, bcc: draft.bcc, content: draft.body)
        outgoing.append(message)
        return message
    }

    func updateOutgoingMessage(id: Int, _ update: OutgoingUpdate) async throws -> OutgoingMessage? {
        mailRequests += 1
        updates.append((id, update))
        guard let index = outgoing.firstIndex(where: { $0.id == id }) else { return nil }
        let old = outgoing[index]
        outgoing[index] = OutgoingMessage(
            id: id, sender: update.from ?? old.sender, subject: update.subject ?? old.subject,
            visible: update.visible ?? old.visible, to: old.to + update.addTo, cc: old.cc + update.addCc,
            bcc: old.bcc + update.addBcc, content: update.content ?? old.content)
        return outgoing[index]
    }

    func compose(_ command: ComposeCommand, from id: EmailID, openingWindow: Bool) async throws -> OutgoingMessage? {
        mailRequests += 1
        composed.append((command, id, openingWindow))
        guard let source = messages.first(where: { $0.id == id }) else { return nil }
        let message = OutgoingMessage(
            id: 9200 + composed.count, sender: "tester@example.invalid", subject: "Re: \(source.subject)",
            visible: openingWindow, to: command == .forward ? [] : [source.sender], cc: [], bcc: [],
            content: "Quoted: \(source.body)")
        outgoing.append(message)
        return message
    }

    func send(outgoingMessageID: Int, expecting: SentReceipt) async throws -> SentReceipt? {
        mailRequests += 1
        if let delay { try? await Task.sleep(for: delay) }
        if let sendError { throw sendError }
        beforeSend?(self)
        guard let message = outgoing.first(where: { $0.id == outgoingMessageID }) else { return nil }
        let receipt = SentReceipt(message, attachmentCount: attached.filter { $0.id == outgoingMessageID }.flatMap(\.paths).count)
        try receipt.ensureUnchanged(since: expecting)
        sent.append(outgoingMessageID)
        outgoing.removeAll { $0.id == outgoingMessageID }
        return receipt
    }

    func checkForNewMail(account: String?) async throws {
        mailRequests += 1
        checks.append(account)
    }

    func synchronize(account: String) async throws {
        mailRequests += 1
        synchronized.append(account)
    }

    func importMailbox(path: String) async throws {
        mailRequests += 1
        imported.append(path)
    }

    func openMailto(_ URL: String) async throws {
        mailRequests += 1
        mailtos.append(URL)
    }
}

final class GeneratedMailbox {
    let count: Int
    let newestFirst: Bool
    let label: String
    let shrinks: (to: Int, afterReads: Int)?
    private var reads = 0

    init(count: Int, newestFirst: Bool, label: String = "Generated", shrinks: (to: Int, afterReads: Int)? = nil) {
        self.count = count
        self.newestFirst = newestFirst
        self.label = label
        self.shrinks = shrinks
    }

    func age(_ index: Int) -> Int { newestFirst ? index : count - 1 - index }

    private func held(_ index: Int) throws {
        reads += 1
        if let shrinks, reads > shrinks.afterReads, index >= shrinks.to { throw MessagePaging.MailboxShrank() }
    }

    func dateReceived(_ index: Int) throws -> Date {
        try held(index)
        return Fixtures.date(2026, 8, 1, 9, 0).addingTimeInterval(-Double(60 * age(index)))
    }

    func fields(_ index: Int) throws -> MessagePaging.Fields {
        try held(index)
        return MessagePaging.Fields(
            id: age(index), subject: "\(label) \(age(index))", sender: "bulk@fictitious.invalid", isRead: true,
            dateReceived: Fixtures.date(2026, 8, 1, 9, 0).addingTimeInterval(-Double(60 * age(index))))
    }
}

struct ToolResult {
    var text: String
    var isError: Bool
    var failure: String?
    var objects: [TouchedObject]
}

func chosen(_ places: URL...) -> ChosenFolders {
    ChosenFolders(paths: places.map { $0.resolvingSymlinksInPath().path }, canWrite: true)
}

func call(
    _ name: String, _ arguments: [String: Value] = [:], store: FakeMailStore = FakeMailStore(),
    timeout: Duration = Configuration.callTimeLimit, folders: ChosenFolders = chosen()
) async -> ToolResult {
    let tools = MailTools(store: store, calendar: Fixtures.calendar, timeout: timeout, folders: folders)
    let result = await tools.handle(.init(name: name, arguments: arguments))
    return ToolResult(text: result.text, isError: result.isError, failure: result.failure, objects: result.objects)
}

enum Fixtures {
    static let timeZone = TimeZone(identifier: "America/New_York")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0)
        -> Date
    {
        calendar.date(
            from: DateComponents(
                timeZone: timeZone, year: year, month: month, day: day, hour: hour, minute: minute)
        )!
    }

    static let accounts: [AccountInfo] = [
        AccountInfo(name: "Personal", addresses: ["tester@example.invalid"]),
        AccountInfo(name: "Work", addresses: ["tester@fictitious.invalid"]),
    ]

    static let mailboxes: [MailboxInfo] = [
        MailboxInfo(account: "Personal", name: "INBOX", unreadCount: 2),
        MailboxInfo(account: "Personal", name: "Sent", unreadCount: 0),
        MailboxInfo(account: "Work", name: "INBOX", unreadCount: 0),
    ]

    static func message(
        account: String = "Personal",
        mailbox: String = "INBOX",
        id: Int,
        subject: String,
        sender: String,
        received: Date,
        isRead: Bool = true,
        recipients: [String] = ["tester@example.invalid"],
        body: String = "Invented body text."
    ) -> MessageDetail {
        MessageDetail(
            id: EmailID(account: account, mailbox: mailbox, messageID: id),
            subject: subject, sender: sender,
            recipients: recipients, ccRecipients: [], replyTo: nil,
            dateSent: received, dateReceived: received, isRead: isRead, mailbox: mailbox,
            account: account, rfcMessageID: "<\(id)@fictitious.invalid>", body: body)
    }

    static let messages: [MessageDetail] = [
        message(
            id: 101, subject: "Invoice for July", sender: "billing@fictitious.invalid",
            received: date(2026, 8, 3, 9, 15), isRead: false,
            body: String(repeating: "Long body. ", count: 200)),
        message(
            id: 102, subject: "Lunch on Friday?", sender: "Aurora <aurora@madeup.invalid>",
            received: date(2026, 8, 7, 13, 0), isRead: false),
        message(
            account: "Work", id: 201, subject: "Quarterly review agenda",
            sender: "basil@fictitious.invalid", received: date(2026, 8, 8, 8, 30)),
    ]

    static let outgoing: [OutgoingMessage] = [
        OutgoingMessage(
            id: 9001, sender: "tester@example.invalid", subject: "Invented draft", visible: false,
            to: ["friend@example.invalid"], cc: [], bcc: [], content: "Invented draft text."),
        OutgoingMessage(
            id: 9002, sender: "tester@fictitious.invalid", subject: "Another draft", visible: true,
            to: ["a@example.invalid", "b@example.invalid"], cc: ["c@example.invalid"],
            bcc: ["d@example.invalid"], content: "Second invented draft."),
    ]

    static let application: [String: PropertyValue] = [
        "application version": .text("1.0"),
        "primary email": .text("tester@example.invalid"),
        "background activity count": .integer(0),
        "fetches automatically": .boolean(true),
        "fetch interval": .integer(-1),
        "always bcc myself": .boolean(false),
        "always cc myself": .boolean(false),
        "message font": .text("Helvetica"),
        "message font size": .real(13),
        "fixed width font size": .real(10),
        "default message format": .choice("plain format"),
        "level one quoting color": .choice("blue"),
        "inbox": .mailbox(account: "Personal", name: "INBOX"),
        "drafts mailbox": .mailbox(account: "Personal", name: "Drafts"),
        "trash mailbox": .missing,
    ]
}
