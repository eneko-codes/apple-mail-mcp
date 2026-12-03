import Foundation

@testable import MailMCPCore

/// In-memory `MailStore` for the tests.
///
/// Every fixture here is invented and every address uses the reserved `.invalid` TLD,
/// which can never resolve — so even a bug that reached the network could not deliver
/// anything. The test suite must never reach a real mailbox: see the hard rule in
/// CLAUDE.md.
final class FakeMailStore: MailStore, @unchecked Sendable {
    var state: MailAvailability
    var accountList: [AccountInfo]
    var messages: [MessageDetail]
    /// Mailboxes made up on the fly from an index, so that one can hold far more messages
    /// than a test could build. They take the place of `messages` for their target.
    var generated: [MailScan.Target: GeneratedMailbox] = [:]
    /// Everything `send` was asked to deliver. A test asserting this is empty is
    /// asserting that nothing left the machine.
    private(set) var sent: [OutgoingDraft] = []
    /// When set, `fetch` and `send` take this long, as Mail does when it is not answering.
    var delay: Duration?
    /// When set, `send` fails with this instead of sending.
    var sendError: (any Error)?
    /// How many calls asked Mail for accounts, messages or a send: each would be an Apple
    /// event against the real store.
    private(set) var mailRequests = 0

    /// What each search was given to stop at, so a test can hold them to `Configuration`.
    private(set) var searchLimits: [(scanCeiling: Int, timeLimit: Duration)] = []
    /// A clock that moves only when a search reads: every count, date and set of fields
    /// costs this much. With the default of zero a search never runs out of time.
    var costPerRead: Duration = .zero
    /// The reads of the last search, in order, as the real store would send them.
    private(set) var counted: [MailScan.Target] = []
    private(set) var datesRead: [(target: MailScan.Target, index: Int)] = []
    private(set) var fieldsRead: [(target: MailScan.Target, index: Int)] = []

    init(
        state: MailAvailability = .ready,
        accounts: [AccountInfo] = Fixtures.accounts,
        messages: [MessageDetail] = Fixtures.messages
    ) {
        self.state = state
        self.accountList = accounts
        self.messages = messages
    }

    func availability() -> MailAvailability { state }

    func accounts() async throws -> [AccountInfo] {
        mailRequests += 1
        return accountList
    }

    /// Runs the real policy, `MailScan`, over the invented mailboxes: the ceiling, the time
    /// limit, the order and the matching a test sees are the ones the server ships.
    func search(
        query: String?, account: String?, mailbox: String?, from: Date?, to: Date?,
        unreadOnly: Bool, scanCeiling: Int, timeLimit: Duration
    ) async throws -> MessageScan {
        mailRequests += 1
        searchLimits.append((scanCeiling, timeLimit))
        counted = []
        datesRead = []
        fieldsRead = []
        var elapsed = Duration.zero
        let names = accountList.map { MailScan.Account(name: $0.name, mailboxes: $0.mailboxes.map(\.name)) }
        return try MailScan.run(
            accounts: names, query: query, account: account, mailbox: mailbox,
            scanCeiling: scanCeiling, isPastDeadline: { elapsed >= timeLimit }
        ) { target in
            elapsed += costPerRead
            counted.append(target)
            if let box = generated[target] {
                precondition(from == nil && to == nil && !unreadOnly, "a generated mailbox takes no bounds")
                return MailScan.OpenedMailbox(
                    count: box.count,
                    dateReceived: { index in
                        elapsed += self.costPerRead
                        self.datesRead.append((target, index))
                        return try box.dateReceived(index)
                    },
                    fields: { index in
                        elapsed += self.costPerRead
                        self.fieldsRead.append((target, index))
                        return try box.fields(index)
                    })
            }
            // The bounds are applied by Mail itself, before anything is counted.
            let held = messages.filter { message in
                message.account == target.account && message.mailbox == target.mailbox
                    && message.dateReceived >= (from ?? .distantPast)
                    && message.dateReceived <= (to ?? .distantFuture)
                    && !(unreadOnly && message.isRead)
            }
            return MailScan.OpenedMailbox(
                count: held.count,
                dateReceived: { index in
                    elapsed += self.costPerRead
                    self.datesRead.append((target, index))
                    return held[index].dateReceived
                },
                fields: { index in
                    elapsed += self.costPerRead
                    self.fieldsRead.append((target, index))
                    let message = held[index]
                    return MailScan.Fields(
                        id: message.id.messageID, subject: message.subject, sender: message.sender,
                        isRead: message.isRead)
                })
        }
    }

    func fetch(id: EmailID) async throws -> MessageDetail? {
        mailRequests += 1
        if let delay { try? await Task.sleep(for: delay) }
        return messages.first { $0.id == id }
    }

    func send(_ draft: OutgoingDraft) async throws -> SentReceipt {
        mailRequests += 1
        if let delay { try? await Task.sleep(for: delay) }
        if let sendError { throw sendError }
        sent.append(draft)
        return SentReceipt(
            to: draft.to, cc: draft.cc, bcc: draft.bcc, subject: draft.subject,
            sender: "tester@example.invalid", body: draft.body)
    }
}

/// A mailbox of `count` messages a minute apart, made from the index alone. Message `n`
/// counting from the newest has id `n` and the subject `Generated n`, whichever end of
/// the indexes Mail puts it at.
final class GeneratedMailbox {
    let count: Int
    let newestFirst: Bool
    /// Text in every subject of this mailbox, to tell two of them apart.
    let label: String
    /// How much older than 1 August 2026 09:00 this mailbox's newest message is.
    let secondsOlder: Double
    /// When set, the mailbox holds only `to` messages once `afterReads` reads have been
    /// made, as when messages are moved out of it during a search: a read past it fails.
    let shrinks: (to: Int, afterReads: Int)?
    private var reads = 0

    init(
        count: Int, newestFirst: Bool, label: String = "Generated", secondsOlder: Double = 0,
        shrinks: (to: Int, afterReads: Int)? = nil
    ) {
        self.count = count
        self.newestFirst = newestFirst
        self.label = label
        self.secondsOlder = secondsOlder
        self.shrinks = shrinks
    }

    /// How far from the newest the message at `index` is.
    func age(_ index: Int) -> Int { newestFirst ? index : count - 1 - index }

    private func held(_ index: Int) throws {
        reads += 1
        if let shrinks, reads > shrinks.afterReads, index >= shrinks.to { throw MailScan.MailboxShrank() }
    }

    func dateReceived(_ index: Int) throws -> Date {
        try held(index)
        return Fixtures.date(2026, 8, 1, 9, 0).addingTimeInterval(-secondsOlder - Double(60 * age(index)))
    }

    func fields(_ index: Int) throws -> MailScan.Fields {
        try held(index)
        return MailScan.Fields(
            id: age(index), subject: "\(label) \(age(index)) ", sender: "bulk@fictitious.invalid", isRead: true)
    }
}

/// What a test reads back from one `tools/call`.
struct ToolResult {
    var text: String
    var isError: Bool
}

/// One call through the tool layer, against a fake.
func call(
    _ name: String, _ arguments: [String: Value] = [:], store: FakeMailStore = FakeMailStore(),
    timeout: Duration = Configuration.callTimeLimit
) async -> ToolResult {
    let tools = MailTools(store: store, calendar: Fixtures.calendar, timeout: timeout)
    let result = await tools.handle(.init(name: name, arguments: arguments))
    return ToolResult(text: result.text, isError: result.isError)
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
        AccountInfo(
            name: "Personal", addresses: ["tester@example.invalid"],
            mailboxes: [
                MailboxInfo(name: "INBOX", unreadCount: 2),
                MailboxInfo(name: "Sent", unreadCount: 0),
            ]),
        AccountInfo(
            name: "Work", addresses: ["tester@fictitious.invalid"],
            mailboxes: [MailboxInfo(name: "INBOX", unreadCount: 0)]),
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

    /// More than the fixed scan ceiling, so the truncation policy is reachable from a
    /// test without any flag to turn the ceiling down.
    static var manyMessages: [MessageDetail] {
        (1...(Configuration.scanCeiling + 5)).map {
            message(
                id: 1000 + $0, subject: "Bulk \($0)", sender: "bulk@fictitious.invalid",
                received: date(2026, 8, 1, 9, 0))
        }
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
}
