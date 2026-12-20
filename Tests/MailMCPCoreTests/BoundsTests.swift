import Foundation
import Testing

@testable import MailMCPCore

@Suite("Bounds")
struct BoundsTests {

    private static func padded(_ index: Int) -> String {
        String(format: "%04d", index)
    }

    private static let account = "Invented Account For Bounds"
    private static let mailbox = "Archive/Invented/Projects/2026/Quarter-3"

    private static func subject(_ index: Int) -> String {
        let start = "Invented subject \(padded(index)) "
        return start + String(repeating: "x", count: Configuration.subjectWidth - start.count)
    }

    private static func sender(_ index: Int) -> String {
        "sender-\(padded(index))-x@fictitious.invalid"
    }

    private static func messages(
        _ count: Int, account: String = account, mailbox: String = mailbox, firstID: Int = 0
    ) -> [MessageDetail] {
        (0..<count).map {
            Fixtures.message(
                account: account, mailbox: mailbox, id: firstID + $0, subject: subject(firstID + $0),
                sender: sender(firstID + $0),
                received: Fixtures.date(2026, 8, 1, 9, 0).addingTimeInterval(Double(-60 * $0)))
        }
    }

    private static func oneMailbox(_ messages: [MessageDetail], name: String = mailbox) -> FakeMailStore {
        FakeMailStore(
            accounts: [AccountInfo(name: account, addresses: ["tester@example.invalid"])],
            mailboxes: [MailboxInfo(account: account, name: name, unreadCount: 0)],
            messages: messages, outgoing: [])
    }

    private static let searchArguments: [String: Value] = ["account": .string(account), "mailbox": .string(mailbox)]

    private func searchCall(_ extra: [String: Value] = [:], store: FakeMailStore) async -> ToolResult {
        await call(ToolCatalog.searchName, Self.searchArguments.merging(extra) { $1 }, store: store)
    }

    private struct Listing: Sendable, CustomTestStringConvertible {
        var tool: String
        var things: String
        var limits: ClosedRange<Int>
        var defaultLimit: Int
        var arguments: [String: Value]
        var store: @Sendable (Int) -> FakeMailStore
        var row: @Sendable (Int) -> String

        var testDescription: String { tool }

        func call(_ count: Int, _ extra: [String: Value] = [:]) async -> ToolResult {
            await MailMCPCoreTests.call(tool, arguments.merging(extra) { $1 }, store: store(count))
        }

        func rows(in text: String, of count: Int) -> [Int] {
            (0..<count).filter { text.contains(row($0)) }
        }
    }

    private static let search = Listing(
        tool: ToolCatalog.searchName, things: "messages", limits: Configuration.searchLimitRange,
        defaultLimit: Configuration.searchLimit, arguments: searchArguments,
        store: { oneMailbox(messages($0)) },
        row: { "Invented subject \(padded($0)) " })

    private static let accounts = Listing(
        tool: ToolCatalog.accountsName, things: "rows",
        limits: Configuration.accountLimitRange, defaultLimit: Configuration.accountLimit, arguments: [:],
        store: { count in
            FakeMailStore(
                accounts: (0..<count).reversed().map {
                    AccountInfo(name: "Invented Account \(padded($0))", addresses: ["tester-\(padded($0))@example.invalid"])
                }, mailboxes: [], messages: [], outgoing: [])
        },
        row: { "Invented Account \(padded($0))  <" })

    private static let mailboxes = Listing(
        tool: ToolCatalog.mailboxesName, things: "rows",
        limits: Configuration.mailboxLimitRange, defaultLimit: Configuration.mailboxLimit, arguments: [:],
        store: { count in
            FakeMailStore(
                accounts: [AccountInfo(name: account, addresses: [])],
                mailboxes: (0..<count).reversed().map {
                    MailboxInfo(account: account, name: "Invented/Projects/2026/Row-\(padded($0))", unreadCount: 12_345)
                }, messages: [], outgoing: [])
        },
        row: { "Row-\(padded($0))  " })

    private static let outgoing = Listing(
        tool: ToolCatalog.listOutgoingName, things: "outgoing messages",
        limits: Configuration.outgoingLimitRange, defaultLimit: Configuration.outgoingLimit, arguments: [:],
        store: { count in
            FakeMailStore(
                outgoing: (0..<count).map {
                    OutgoingMessage(
                        id: 5000 + $0, sender: "tester@example.invalid", subject: "Invented draft \(padded($0))",
                        visible: false, to: ["a@example.invalid"], cc: [], bcc: [], content: nil)
                })
        },
        row: { "Invented draft \(padded($0))" })

    private static let attachmentMessage = Fixtures.messages[0]

    private static func objectListing(
        _ tool: String, things: String, kind: ObjectKind, container: MailObject?, arguments: [String: Value] = [:],
        rows: @escaping @Sendable (Int) -> [String: PropertyValue], text: @escaping @Sendable (Int) -> String
    ) -> Listing {
        Listing(
            tool: tool, things: things, limits: Configuration.objectLimitRange, defaultLimit: Configuration.objectLimit,
            arguments: arguments,
            store: { count in
                let store = FakeMailStore()
                store.setList(kind, in: container, (0..<count).map(rows))
                return store
            },
            row: text)
    }

    private static let smtpServers = objectListing(
        ToolCatalog.listSMTPServersName, things: "SMTP servers", kind: .smtpServer, container: nil,
        rows: { ["name": .text("Invented SMTP \(padded($0))"), "server name": .text("smtp.example.invalid"), "port": .integer(587), "user name": .text("user"), "enabled": .boolean(true)] },
        text: { "Invented SMTP \(padded($0))  smtp" })

    private static let rules = objectListing(
        ToolCatalog.listRulesName, things: "rules", kind: .rule, container: nil,
        rows: { ["name": .text("Invented rule \(padded($0))"), "enabled": .boolean(true), "all conditions must be met": .boolean(true)] },
        text: { "Invented rule \(padded($0))  enabled" })

    private static let signatures = objectListing(
        ToolCatalog.listSignaturesName, things: "signatures", kind: .signature, container: nil,
        rows: { ["name": .text("Invented signature \(padded($0))")] }, text: { "Invented signature \(padded($0))" })

    private static let viewers = objectListing(
        ToolCatalog.listViewersName, things: "message viewers", kind: .messageViewer, container: nil,
        rows: { ["id": .integer(5000 + $0), "sort column": .choice("date received column")] }, text: { "id=\(5000 + $0)  " })

    private static let attachments = objectListing(
        ToolCatalog.listAttachmentsName, things: "attachments", kind: .attachment, container: .message(attachmentMessage.id),
        arguments: ["id": .string(attachmentMessage.id.encoded)],
        rows: { ["id": .text("att-\(padded($0))"), "name": .text("file.pdf"), "MIME type": .text("application/pdf"), "file size": .integer(10), "downloaded": .boolean(true)] },
        text: { "id=att-\(padded($0))  " })

    private static let selected = Listing(
        tool: ToolCatalog.listSelectedName, things: "messages", limits: Configuration.searchLimitRange,
        defaultLimit: Configuration.searchLimit, arguments: [:],
        store: { count in
            let store = FakeMailStore()
            store.selection = (0..<count).map {
                MessageSummary(
                    id: EmailID(account: "Personal", mailbox: "INBOX", messageID: $0), subject: "Selected \(padded($0))",
                    sender: "a@fictitious.invalid", dateReceived: Fixtures.date(2026, 8, 1), isRead: true, mailbox: "INBOX")
            }
            return store
        },
        row: { "Selected \(padded($0))" })

    private static let listings = [search, accounts, mailboxes, outgoing, smtpServers, rules, signatures, viewers, attachments, selected]


    @Test("A call with no optional argument returns one default page, announced before the data", arguments: listings)
    private func defaultPage(_ listing: Listing) async {
        let total = listing.defaultLimit + 5
        let result = await listing.call(total)
        #expect(!result.isError)
        #expect(
            result.text.hasPrefix(
                "Showing 1–\(listing.defaultLimit) of \(total) \(listing.things). Pass offset=\(listing.defaultLimit) for the next page.\n\n"))
        #expect(listing.rows(in: result.text, of: total) == Array(0..<listing.defaultLimit))
        #expect(result.text.utf16.count <= ToolStandard.usualPage)
    }

    @Test("A result that holds every row from the start carries no notice", arguments: listings)
    private func wholeListingHasNoNotice(_ listing: Listing) async {
        let result = await listing.call(listing.defaultLimit)
        #expect(listing.rows(in: result.text, of: listing.defaultLimit).count == listing.defaultLimit)
        #expect(!result.text.contains("Showing"))
        #expect(!result.text.contains("is outside"))
        #expect(!result.text.contains("clipped"))
        #expect(!result.text.contains("stopped"))
    }

    @Test("limit at its maximum is used as asked, and a full page of the widest rows fits a result", arguments: listings)
    private func limitAtItsMaximum(_ listing: Listing) async {
        let maximum = listing.limits.upperBound
        let total = maximum + 10
        let result = await listing.call(total, ["limit": .int(maximum)])
        #expect(!result.text.contains("is outside"))
        #expect(
            result.text.hasPrefix(
                "Showing 1–\(maximum) of \(total) \(listing.things). Pass offset=\(maximum) for the next page.\n\n"))
        #expect(listing.rows(in: result.text, of: total) == Array(0..<maximum))
        #expect(result.text.utf16.count <= ToolStandard.longestResult)
    }

    @Test("limit one past either end is moved to the nearest value, and the result says which", arguments: listings)
    private func limitPastItsRange(_ listing: Listing) async {
        let maximum = listing.limits.upperBound
        let total = maximum + 10

        let over = await listing.call(total, ["limit": .int(maximum + 1)])
        #expect(
            over.text.hasPrefix(
                """
                limit=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used.
                Showing 1–\(maximum) of \(total) \(listing.things). Pass offset=\(maximum) for the next page.


                """))
        #expect(listing.rows(in: over.text, of: total) == Array(0..<maximum))

        let under = await listing.call(total, ["limit": .int(0)])
        #expect(under.text.hasPrefix("limit=0 is outside 1–\(maximum); 1 was used.\nShowing 1–1 of \(total) "))
        #expect(listing.rows(in: under.text, of: total) == [0])
    }

    @Test("Each page starts where the last one ended, and the last says that is all", arguments: listings)
    private func pagesChain(_ listing: Listing) async {
        let first = await listing.call(7, ["limit": .int(3)])
        #expect(first.text.hasPrefix("Showing 1–3 of 7 \(listing.things). Pass offset=3 for the next page.\n\n"))
        #expect(listing.rows(in: first.text, of: 7) == [0, 1, 2])

        let second = await listing.call(7, ["limit": .int(3), "offset": .int(3)])
        #expect(second.text.hasPrefix("Showing 4–6 of 7 \(listing.things). Pass offset=6 for the next page.\n\n"))
        #expect(listing.rows(in: second.text, of: 7) == [3, 4, 5])

        let last = await listing.call(7, ["limit": .int(3), "offset": .int(6)])
        #expect(last.text.hasPrefix("Showing 7–7 of 7 \(listing.things). That is all.\n\n"))
        #expect(listing.rows(in: last.text, of: 7) == [6])
    }

    @Test("An offset past the end returns no row and says so; a negative one is moved to zero", arguments: listings)
    private func offsetEdges(_ listing: Listing) async {
        let past = await listing.call(7, ["offset": .int(7)])
        #expect(!past.isError)
        #expect(past.text.hasPrefix("Showing 0 of 7 \(listing.things): offset=7 is past the end. That is all.\n\n"))
        #expect(listing.rows(in: past.text, of: 7).isEmpty)
        #expect(past.text.contains("(nothing at this offset)"))

        let lastRow = await listing.call(7, ["offset": .int(6)])
        #expect(listing.rows(in: lastRow.text, of: 7) == [6])

        let negative = await listing.call(7, ["offset": .int(-1)])
        let range = Configuration.offsetRange
        #expect(negative.text.hasPrefix("offset=-1 is outside \(range.lowerBound)–\(range.upperBound); 0 was used.\n\n"))
        #expect(listing.rows(in: negative.text, of: 7) == Array(0..<7))
    }

    @Test("An empty listing says nothing matched, with no page notice", arguments: listings)
    private func emptyListing(_ listing: Listing) async {
        let none = await listing.call(0)
        #expect(!none.isError)
        #expect(!none.text.contains("(nothing at this offset)"))
        #expect(!none.text.contains("Showing"))
    }

    @Test("A listing states its order")
    func orderIsStated() async {
        #expect(await Self.search.call(1).text.contains("Newest first"))
        #expect(await Self.accounts.call(2).text.contains("ordered by account name"))
        #expect(await Self.mailboxes.call(2).text.contains("ordered by account name, then mailbox name"))
        #expect(await Self.outgoing.call(2).text.contains("in Mail's order"))
    }

    @Test("Accounts and mailboxes are ordered by name whatever order Mail lists them in, and a page that starts inside an account says whose mailboxes it holds")
    func mailboxOrderAndContinuation() async {
        let store = FakeMailStore(
            accounts: [], mailboxes: [
                MailboxInfo(account: "Zeta", name: "Folder 10", unreadCount: 0),
                MailboxInfo(account: "Zeta", name: "folder 2", unreadCount: 3),
                MailboxInfo(account: "alpha", name: "INBOX", unreadCount: 0),
            ], messages: [], outgoing: [])
        let whole = await call(ToolCatalog.mailboxesName, store: store).text
        let positions = ["alpha", "INBOX", "Zeta", "folder 2   3 unread", "Folder 10"]
            .compactMap { whole.range(of: $0)?.lowerBound }
        #expect(positions.count == 5 && positions == positions.sorted())
        #expect(whole.hasPrefix("3 mailboxes in 2 accounts, ordered by"))

        let tail = await call(ToolCatalog.mailboxesName, ["offset": .int(2)], store: store).text
        #expect(tail.hasPrefix("Showing 3–3 of 3 rows. That is all.\n\n"))
        #expect(tail.contains("Zeta\n    Folder 10"))
        #expect(!tail.contains("alpha"))
    }

    @Test("An account with many addresses spreads them over rows of a fixed size, and every address is listed")
    func manyAddressesTakeSeveralRows() async {
        let size = Configuration.addressesPerRow
        let addresses = (0..<(size * 2 + 5)).map { "alias-\(Self.padded($0))@example.invalid" }
        let store = FakeMailStore(
            accounts: [AccountInfo(name: "Personal", addresses: addresses)], mailboxes: [], messages: [], outgoing: [])
        let whole = await call(ToolCatalog.accountsName, store: store).text
        #expect(!whole.contains("Showing"))
        #expect(addresses.allSatisfy { whole.contains($0) })
        #expect(whole.contains("Personal  <alias-0000@example.invalid, "))
        #expect(whole.contains("alias-\(Self.padded(size - 1))@example.invalid>\n  more addresses  <alias-\(Self.padded(size))@example.invalid, "))

        let second = await call(ToolCatalog.accountsName, ["limit": .int(1), "offset": .int(1)], store: store).text
        #expect(second.hasPrefix("Showing 2–2 of 3 rows. Pass offset=2 for the next page.\n\n"))
        #expect(second.contains("Personal (continued)\n  more addresses  <alias-\(Self.padded(size))@example.invalid, "))
        #expect(!second.contains("alias-0000@"))
    }

    @Test("A page of rows too wide to fit holds fewer of them and says where to resume")
    func widePageShrinks() async throws {
        let wide = "Invented/" + String(repeating: "w", count: 600)
        let total = 150
        var offset = 0
        var seen: [Int] = []
        while offset < total {
            let store = Self.oneMailbox(Self.messages(total, mailbox: wide), name: wide)
            let result = await call(
                ToolCatalog.searchName,
                ["account": .string(Self.account), "mailbox": .string(wide), "limit": .int(100), "offset": .int(offset)],
                store: store)
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            let shown = Self.search.rows(in: result.text, of: total)
            let last = try #require(shown.last)
            #expect(shown.first == offset)
            #expect(shown.count < 100)
            let next = last + 1 < total ? "Pass offset=\(last + 1) for the next page." : "That is all."
            #expect(result.text.hasPrefix("Showing \(offset + 1)–\(last + 1) of \(total) messages. \(next)\n\n"))
            seen += shown
            offset = last + 1
        }
        #expect(seen == Array(0..<total))
    }

    @Test("A sender or subject wider than its column is clipped, the result says so before the data, and mail_get_message returns it whole")
    func clippedFieldsAreAnnounced() async {
        let longSubject = "Invented subject " + String(repeating: "s", count: 100) + " END-OF-SUBJECT"
        let longSender = "Invented Sender " + String(repeating: "n", count: 40) + " <tail@fictitious.invalid>"
        let message = Fixtures.message(
            account: Self.account, mailbox: Self.mailbox, id: 1, subject: longSubject, sender: longSender,
            received: Fixtures.date(2026, 8, 1))
        let store = Self.oneMailbox([message])

        let listed = await searchCall(store: store)
        #expect(
            listed.text.hasPrefix(
                """
                Sender is clipped to \(Configuration.senderWidth) characters in each row. Read one in full with mail_get_message.
                Subject is clipped to \(Configuration.subjectWidth) characters in each row. Read one in full with mail_get_message.


                """))
        #expect(!listed.text.contains("END-OF-SUBJECT"))
        #expect(!listed.text.contains("tail@fictitious.invalid"))
        #expect(listed.text.contains(String(longSubject.prefix(Configuration.subjectWidth - 1)) + "…"))

        let read = await call(ToolCatalog.getName, ["id": .string(message.id.encoded)], store: store)
        #expect(read.text.contains(longSubject))
        #expect(read.text.contains(longSender))
    }

    @Test("A page of a mailbox of a million messages costs two date probes and one read per row, newest first")
    func millionNewestFirst() async {
        for newestFirst in [true, false] {
            let store = Self.oneMailbox([])
            store.generated[MailboxInfo(account: Self.account, name: Self.mailbox, unreadCount: 0)] =
                GeneratedMailbox(count: 1_000_000, newestFirst: newestFirst)
            let result = await searchCall(["limit": .int(3), "offset": .int(10)], store: store)
            #expect(result.text.hasPrefix("Showing 11–13 of 1000000 messages. Pass offset=13 for the next page."))
            #expect(result.text.contains("Generated 10") && result.text.contains("Generated 12"))
            #expect(!result.text.contains("Generated 9") && !result.text.contains("Generated 13"))
            #expect(store.datesRead.count == 2)
            #expect(store.fieldsRead.count == 3)
        }
    }

    @Test("A search is given the configured time limit")
    func searchIsGivenTheTimeLimit() async {
        let store = Self.oneMailbox(Self.messages(3))
        _ = await searchCall(store: store)
        #expect(store.searchTimeLimits == [Configuration.readTimeLimit])
    }

    @Test("A page whose clock reaches the time limit holds the rows read, says it is partial, and the next page continues")
    func timeLimitGivesAPartialPage() async {
        let store = Self.oneMailbox([])
        store.generated[MailboxInfo(account: Self.account, name: Self.mailbox, unreadCount: 0)] =
            GeneratedMailbox(count: 100, newestFirst: true)
        store.costPerRead = Configuration.readTimeLimit / 4
        let result = await searchCall(["limit": .int(20)], store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Partial: the time limit was reached after 2 messages."))
        #expect(result.text.contains("Showing 1–2 of 100 messages. Pass offset=2 for the next page."))
        #expect(store.fieldsRead.count == 2)
    }

    @Test("A page that ran out of time before its first row says so and does not claim the offset is past the end")
    func timeLimitBeforeTheFirstRow() async {
        let store = Self.oneMailbox([])
        store.generated[MailboxInfo(account: Self.account, name: Self.mailbox, unreadCount: 0)] =
            GeneratedMailbox(count: 100, newestFirst: true)
        store.costPerRead = Configuration.readTimeLimit
        let result = await searchCall(store: store)
        #expect(result.text.hasPrefix("Partial: the time limit was reached after 0 messages."))
        #expect(!result.text.contains("past the end") && !result.text.contains("That is all"))
        #expect(result.text.contains("(no row was read)"))
    }

    @Test("A mailbox that shrinks while it is read gives a page that says it is not everything")
    func shrunkMailboxGivesAPartialPage() async {
        let store = Self.oneMailbox([])
        store.generated[MailboxInfo(account: Self.account, name: Self.mailbox, unreadCount: 0)] =
            GeneratedMailbox(count: 50, newestFirst: true, shrinks: (to: 5, afterReads: 4))
        let result = await searchCall(["limit": .int(10), "offset": .int(5)], store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("The scan stopped after"))
    }

    @Test("An offset past the end reads no row and probes no date")
    func offsetPastTheEndReadsNothing() async {
        let store = Self.oneMailbox(Self.messages(4))
        let result = await searchCall(["offset": .int(4)], store: store)
        #expect(result.text.contains("(nothing at this offset)"))
        #expect(store.datesRead.isEmpty && store.fieldsRead.isEmpty)
    }


    private static let longBody = (0..<900).map { "Invented line \(padded($0)) of a long body." }.joined(separator: "\n")

    private static func long(body: String = longBody, recipients: [String] = ["tester@example.invalid"]) -> MessageDetail {
        Fixtures.message(
            account: account, mailbox: mailbox, id: 77, subject: "Invented long message",
            sender: "sender@fictitious.invalid", received: Fixtures.date(2026, 8, 1, 9, 0),
            recipients: recipients, body: body)
    }

    private func window(_ text: String) throws -> String {
        let marker = try #require(text.range(of: "characters of subject, headers and body\n\n"))
        return String(text[marker.upperBound...])
    }

    private func read(_ extra: [String: Value] = [:], _ message: MessageDetail = long()) async -> ToolResult {
        await call(
            ToolCatalog.getName, ["id": .string(message.id.encoded)].merging(extra) { _, new in new },
            store: Self.oneMailbox([message]))
    }

    @Test("A long message comes as one default window, announced before the data")
    func defaultWindow() async throws {
        let whole = Format.messageText(Self.long())
        let size = Configuration.defaultMaxCharacters
        #expect(whole.count > size)
        let result = await read()
        #expect(
            result.text.hasPrefix(
                "Message text: characters 1–\(size) of \(whole.count). Pass character_offset=\(size) for the rest.\n\nMessage\n"))
        #expect(try window(result.text) == String(whole.prefix(size)))
        #expect(result.text.contains("\(whole.count) characters of subject"))
    }

    @Test("Windows chain: each starts where the last ended, and together they are the whole text")
    func windowsChain() async throws {
        let whole = Format.messageText(Self.long())
        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await read(["character_offset": .int(offset), "max_characters": .int(7000)])
            let part = try window(result.text)
            let last = offset + part.count
            let next = last < whole.count ? "Pass character_offset=\(last) for the rest." : "That is all."
            #expect(result.text.hasPrefix("Message text: characters \(offset + 1)–\(last) of \(whole.count). \(next)\n\n"))
            #expect(part.count == min(7000, whole.count - offset))
            joined += part
            offset = last
        }
        #expect(joined == whole)
        #expect(joined.hasSuffix("Invented line 0899 of a long body."))
    }

    @Test("max_characters at its maximum is used as asked; one past either end is moved and reported")
    func windowSizeBounds() async throws {
        let message = Self.long(body: String(repeating: Self.longBody + "\n", count: 2))
        let maximum = Configuration.maxCharactersRange.upperBound
        #expect(Format.messageText(message).count > maximum)

        let atMaximum = await read(["max_characters": .int(maximum)], message)
        #expect(!atMaximum.text.contains("is outside"))
        #expect(try window(atMaximum.text).count == maximum)
        #expect(atMaximum.text.utf16.count <= ToolStandard.longestResult)

        let over = await read(["max_characters": .int(maximum + 1)], message)
        #expect(
            over.text.hasPrefix(
                "max_characters=\(maximum + 1) is outside 1–\(maximum); \(maximum) was used.\nMessage text: characters 1–\(maximum) of "))
        #expect(try window(over.text).count == maximum)

        let under = await read(["max_characters": .int(0)], message)
        #expect(under.text.hasPrefix("max_characters=0 is outside 1–\(maximum); 1 was used.\nMessage text: characters 1–1 of "))
        #expect(try window(under.text) == "I")
    }

    @Test("character_offset past the end returns no text and says so; a negative one is moved to zero")
    func windowOffsetEdges() async throws {
        let whole = Format.messageText(Self.long())
        let past = await read(["character_offset": .int(whole.count + 50)])
        #expect(
            past.text.hasPrefix(
                "Message text: characters 0 of \(whole.count): character_offset=\(whole.count + 50) is past the end. That is all.\n\n"))
        #expect(try window(past.text).isEmpty)

        let negative = await read(["character_offset": .int(-3)])
        let range = Configuration.characterOffsetRange
        #expect(
            negative.text.hasPrefix(
                "character_offset=-3 is outside \(range.lowerBound)–\(range.upperBound); 0 was used.\nMessage text: characters 1–"))
    }

    @Test("A window of characters that take several UTF-16 units each still fits a result, and still chains")
    func windowOfWideCharacters() async throws {
        let message = Self.long(body: String(repeating: "👩‍👩‍👧", count: 30_000))
        let whole = Format.messageText(message)
        let maximum = Configuration.maxCharactersRange.upperBound
        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await read(["character_offset": .int(offset), "max_characters": .int(maximum)], message)
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            let part = try window(result.text)
            #expect(!part.isEmpty)
            let last = offset + part.count
            #expect(result.text.hasPrefix("Message text: characters \(offset + 1)–\(last) of \(whole.count). "))
            joined += part
            offset = last
        }
        #expect(joined == whole)
    }

    @Test("A message sent to thousands of people is bounded like any other, and every recipient can be reached")
    func manyRecipientsAreWindowed() async throws {
        let recipients = (0..<3000).map { "Invented Person \(Self.padded($0)) <person-\(Self.padded($0))@fictitious.invalid>" }
        let message = Self.long(body: "Short body.", recipients: recipients)
        let whole = Format.messageText(message)

        let first = await read([:], message)
        #expect(first.text.utf16.count <= ToolStandard.usualPage + 1000)
        #expect(first.text.hasPrefix("Message text: characters 1–\(Configuration.defaultMaxCharacters) of \(whole.count). "))

        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await read(
                ["character_offset": .int(offset), "max_characters": .int(Configuration.maxCharactersRange.upperBound)], message)
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            joined += try window(result.text)
            offset = joined.count
        }
        #expect(joined == whole)
        #expect(joined.contains("person-2999@fictitious.invalid"))
        #expect(joined.hasSuffix("Short body."))
    }


    @Test("A wrong type is refused with the form expected")
    func wrongTypesAreRefused() async {
        let id = Fixtures.messages[0].id.encoded
        let where_: [String: Value] = ["account": "Personal", "mailbox": "INBOX"]
        let cases: [(tool: String, arguments: [String: Value], expected: String)] = [
            (ToolCatalog.searchName, where_.merging(["limit": "ten"]) { $1 }, "Argument 'limit' is not valid: a whole number was expected"),
            (ToolCatalog.searchName, where_.merging(["limit": 2.5]) { $1 }, "Argument 'limit' is not valid: a whole number was expected"),
            (ToolCatalog.searchName, where_.merging(["offset": true]) { $1 }, "Argument 'offset' is not valid: a whole number was expected"),
            (ToolCatalog.searchName, where_.merging(["subject": 5]) { $1 }, "Argument 'subject' is not valid: text was expected"),
            (ToolCatalog.searchName, ["account": "Personal", "mailbox": ["INBOX"]], "Argument 'mailbox' is not valid: text was expected"),
            (ToolCatalog.searchName, where_.merging(["read_status": "yes"]) { $1 }, "Argument 'read_status' is not valid: true or false was expected"),
            (ToolCatalog.searchName, where_.merging(["from_date": 20260812]) { $1 }, "Argument 'from_date' is not valid: text was expected"),
            (ToolCatalog.accountsName, ["limit": [1]], "Argument 'limit' is not valid"),
            (ToolCatalog.getName, ["id": 12], "Argument 'id' is not valid: text was expected"),
            (ToolCatalog.getName, ["id": .string(id), "max_characters": "all"], "Argument 'max_characters' is not valid"),
            (ToolCatalog.getName, ["id": .string(id), "character_offset": 1.5], "Argument 'character_offset' is not valid"),
            (ToolCatalog.sendName, ["id": 9001, "confirm": "true"], "true or false was expected"),
            (ToolCatalog.sendName, ["id": "9001", "confirm": true], "Argument 'id' is not valid: a whole number from 0 to"),
            (ToolCatalog.deleteName, ["ids": "x", "confirm": true], "is not a message id"),
            (ToolCatalog.moveName, ["ids": 7, "to_account": "Work", "to_mailbox": "INBOX"], "a list of text was expected"),
            (ToolCatalog.createOutgoingName, ["subject": 7, "content": "Text"], "Argument 'subject' is not valid: text was expected"),
            (ToolCatalog.createOutgoingName, ["subject": "s", "content": "Text", "to_recipients": 7], "a list of text was expected"),
            (ToolCatalog.updateApplicationName, ["always_bcc_myself": "yes"], "true or false was expected"),
        ]
        for (tool, arguments, expected) in cases {
            let store = FakeMailStore()
            let result = await call(tool, arguments, store: store)
            #expect(result.isError, "\(tool) \(arguments)")
            #expect(result.text.contains(expected), "\(tool) \(arguments): \(result.text)")
            #expect(store.sent.isEmpty && store.deleted.isEmpty && store.moved.isEmpty && store.drafts.isEmpty)
        }
    }

    @Test("One recipient that is not text refuses the message instead of being dropped")
    func mixedRecipientListIsRefused() async {
        let store = FakeMailStore()
        let result = await call(
            ToolCatalog.createOutgoingName,
            ["to_recipients": ["someone@example.invalid", 7], "subject": "Hello", "content": "Text"], store: store)
        #expect(result.isError && result.text.contains("a list of text was expected"))
        #expect(store.drafts.isEmpty)
    }

    @Test("A whole number sent as 20.0 is taken as 20, and a null as not given")
    func lenientForms() async {
        let result = await Self.search.call(30, ["limit": 20.0, "offset": .null, "subject": .null, "read_status": .null])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Showing 1–20 of 30 messages."))
    }

    @Test("A message id that does not decode is refused, never read as another one")
    func identifiersAreRefused() async {
        for id in ["101", "INBOX-101", String(repeating: "A", count: 5000)] {
            let result = await call(ToolCatalog.getName, ["id": .string(id)])
            #expect(result.isError && result.text.contains("is not a message id from this server"), "\(id.prefix(20))")
        }
        let missing = await call(ToolCatalog.getName)
        #expect(missing.isError && missing.text == "Missing required argument 'id'.")
    }

    private func date(_ text: String) throws -> (date: Date, precision: Calendar.Component)? {
        try Arguments(["d": .string(text)], calendar: Fixtures.calendar).optionalDate("d")
    }

    private func inbox(_ extra: [String: Value] = [:], store: FakeMailStore = FakeMailStore()) async -> ToolResult {
        await call(ToolCatalog.searchName, ["account": "Personal", "mailbox": "INBOX"].merging(extra) { $1 }, store: store)
    }

    @Test("The three forms of a date are read as written, with any offset honoured")
    func dateForms() throws {
        #expect(try date("2026-08-12")?.date == Fixtures.date(2026, 8, 12))
        #expect(try date("2026-08-12")?.precision == .day)
        #expect(try date("2026-08-12T09:30")?.date == Fixtures.date(2026, 8, 12, 9, 30))
        #expect(try date("2026-08-12T09:30:15")?.date == Fixtures.date(2026, 8, 12, 9, 30).addingTimeInterval(15))
        #expect(try date("2026-08-12T09:30")?.precision == .minute)
        #expect(try date("2026-08-12T09:30:15")?.precision == .second)
        #expect(try date("2026-08-12T09:30:00-04:00")?.date == Fixtures.date(2026, 8, 12, 9, 30))
        #expect(try date("2026-08-12T13:30:00Z")?.date == Fixtures.date(2026, 8, 12, 9, 30))
        #expect(try date("2026-08-12T15:30:00+02:00")?.date == Fixtures.date(2026, 8, 12, 9, 30))
    }

    @Test("A date that does not exist, or is not in one of the three forms, is refused with the forms")
    func impossibleDatesAreRefused() async {
        let refused = [
            "2026-02-30", "2026-13-01", "2026-00-10", "2026-04-31", "2025-02-29", "2026-08-12T24:00",
            "2026-08-12T09:60", "2026-02-30T09:00:00+02:00", "2026-08-12T09:00:00+25:00",
            "2026-03-08T02:30",
            "last Tuesday", "12/08/2026", "2026-8-12", "2026-08-12 09:00", "2026-08-12T09", "20260812",
            "2026-08-12T09:00:00+0200", "-026-08-12",
        ]
        for text in refused {
            let result = await inbox(["from_date": .string(text)])
            #expect(result.isError, "\(text)")
            #expect(result.text.contains("Use 2026-08-12, 2026-08-12T09:00 or 2026-08-12T09:00:00+02:00."), "\(text)")
        }
        let leapDay = await inbox(["from_date": "2024-02-29"])
        #expect(!leapDay.isError)
    }

    @Test("from_date and to_date are both inclusive, and a bare day takes in all of that day")
    func dateRangeIsInclusive() async {
        let oneDay = await inbox(["from_date": "2026-08-07", "to_date": "2026-08-07"])
        #expect(oneDay.text.contains("Lunch on Friday?"))
        #expect(!oneDay.text.contains("Invoice for July"))

        let exact = await inbox(["from_date": "2026-08-03T09:15", "to_date": "2026-08-07T13:00"])
        #expect(exact.text.contains("Invoice for July") && exact.text.contains("Lunch on Friday?"))

        let fromAlone = await inbox(["from_date": "2026-08-07"])
        #expect(fromAlone.text.contains("Lunch on Friday?") && !fromAlone.text.contains("Invoice for July"))
        let toAlone = await inbox(["to_date": "2026-08-03"])
        #expect(toAlone.text.contains("Invoice for July") && !toAlone.text.contains("Lunch on Friday?"))
    }

    @Test("A to_date with a time takes in the whole minute or second it names, and no more")
    func toDateCoversItsPrecision() async {
        let late = Fixtures.date(2026, 8, 7, 13, 0).addingTimeInterval(30.5)
        let store = FakeMailStore(
            messages: [Fixtures.message(id: 1, subject: "Half past the minute", sender: "a@fictitious.invalid", received: late)])
        #expect(await inbox(["to_date": "2026-08-07T13:00"], store: store).text.contains("Half past the minute"))
        #expect(await inbox(["to_date": "2026-08-07T13:00:30"], store: store).text.contains("Half past the minute"))
        #expect(!(await inbox(["to_date": "2026-08-07T13:00:29"], store: store).text.contains("Half past the minute")))
        #expect(!(await inbox(["to_date": "2026-08-07T12:59"], store: store).text.contains("Half past the minute")))
    }

    @Test("A range that ends before it starts is refused with what to pass")
    func backwardsRangeIsRefused() async {
        let result = await inbox(["from_date": "2026-08-07", "to_date": "2026-08-06"])
        #expect(result.isError)
        #expect(result.text.hasPrefix("to_date (2026-08-06) is before from_date (2026-08-07)."))
        let sameMoment = await inbox(["from_date": "2026-08-07T13:00", "to_date": "2026-08-07T13:00"])
        #expect(!sameMoment.isError && sameMoment.text.contains("Lunch on Friday?"))
    }

    @Test("An error repeats at most a short piece of what the caller sent")
    func errorsClipWhatTheyEcho() async {
        let long = String(repeating: "n", count: 5000)
        let clipped = String(repeating: "n", count: ToolStandard.echoWidth) + "…"
        let cases: [(tool: String, arguments: [String: Value])] = [
            (long, [:]),
            (ToolCatalog.getName, ["id": .string(long)]),
            (ToolCatalog.getName, ["id": .string(EmailID(account: long, mailbox: "INBOX", messageID: 1).encoded)]),
            (ToolCatalog.searchName, ["account": "Personal", "mailbox": "INBOX", "from_date": .string(long)]),
            (ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "to_recipients": .array([.string(long)])]),
            (ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "sender": .string(long + "@example.invalid")]),
            (ToolCatalog.importName, ["path": .string(long)]),
            (ToolCatalog.mailtoName, ["url": .string(long)]),
        ]
        for (tool, arguments) in cases {
            let result = await call(tool, arguments)
            #expect(result.isError, "\(tool.prefix(20))")
            #expect(result.text.count < 700, "\(tool.prefix(20)): \(result.text.count)")
            #expect(!result.text.contains(String(repeating: "n", count: ToolStandard.echoWidth + 1)), "\(tool.prefix(20))")
        }
        let unknown = await call(long)
        #expect(unknown.text == "'\(clipped)' is not a tool of this server.")
    }

    @Test("A search echoes a long filter only in part")
    func scopeIsClipped() async {
        let long = String(repeating: "q", count: 5000)
        let result = await inbox(["subject": .string(long), "sender": .string(long)])
        #expect(!result.isError)
        #expect(result.text.count < 500)
    }

    @Test("An error lists a few of Mail's own addresses and counts the rest")
    func candidatesAreCut() async {
        let addresses = (0..<40).map { "tester-\(Self.padded($0))@example.invalid" }
        let store = FakeMailStore(accounts: [AccountInfo(name: "Personal", addresses: addresses)], mailboxes: [], messages: [])
        let result = await call(
            ToolCatalog.createOutgoingName,
            ["sender": "someone.else@example.invalid", "subject": "Hello", "content": "Text"], store: store)
        #expect(result.isError && store.drafts.isEmpty)
        let shown = Configuration.candidateCount
        #expect(result.text.contains("tester-\(Self.padded(shown - 1))@example.invalid, and \(40 - shown) more"))
        #expect(!result.text.contains("tester-\(Self.padded(shown))@example.invalid"))
        #expect(result.text.contains("mail_list_accounts"))
    }

    @Test("Every error this server words is far inside the longest error")
    func errorsAreShort() {
        let long = String(repeating: "n", count: 50_000)
        let states: [MailAvailability] = [.notInstalled, .notRunning, .automationDenied, .consentNotGranted]
        let errors: [ToolError] =
            states.map { .notAvailable($0) } + [
                .missingArgument("id"), .badArgument(name: "limit", reason: "a whole number was expected"),
                .badDate(argument: "from_date", value: long), .datesOutOfOrder(from: long, to: long),
                .badIdentifier(long), .notFound(id: long), .noRecipients, .invalidAddress(long),
                .unknownSender(long, known: Array(repeating: long, count: 100)),
                .confirmationRequired(tool: ToolCatalog.sendName), .confirmationRequired(tool: ToolCatalog.deleteName),
                .unknownTool(long), .unknownArgument(name: long, tool: ToolCatalog.searchName, taken: ["limit", "offset"]),
                .timedOut(tool: ToolCatalog.sendName, readOnly: false, seconds: 120),
                .timedOut(tool: ToolCatalog.moveName, readOnly: false, seconds: 120),
                .timedOut(tool: ToolCatalog.searchName, readOnly: true, seconds: 120), .storeFailure(long), .propertiesStopped(applied: ["fetch interval", "message font"], detail: long), .notInMail(detail: long, listedBy: ToolCatalog.accountsName),
                .sendOutcomeUnknown(tool: ToolCatalog.sendName, detail: long),
                .outgoingNotFound(id: 5), .tooManyIdentifiers(count: 500, limit: 100),
                .nothingToChange(tool: ToolCatalog.updateOutgoingName), .writeNotKept(property: long),
                .batchStopped(processed: 1, total: 2, detail: long), .notMailtoURL(long), .notAbsolutePath(long),
                .readFailed(property: long, number: -1728, detail: long), .unexpectedReply(property: long, found: long),
                .notSettled(property: long), .notReadBack(property: long, number: -10000),
                .attachmentsMissing(expected: 3, found: 1),
                .ambiguousMailbox(account: long, name: long, containers: Array(repeating: long, count: 50)),
                .mailEventFailed(number: -1712, text: long, timedOut: true, mayHaveChanged: false),
                .mailEventFailed(number: -10000, text: long, timedOut: false, mayHaveChanged: true),
            ]
        for error in errors {
            #expect(error.message.utf16.count <= ToolStandard.longestError / 5, "\(Diagnostics.kind(of: error))")
        }
        #expect(ToolError.storeFailure(long).message.count < Configuration.failureDetailWidth + 40)
    }

    @Test("The time a search may read and the deadline of a call are within the standard's time limit")
    func deadlineIsWithinTheTimeLimit() {
        #expect(Configuration.callTimeLimit <= ToolStandard.timeLimit)
        #expect(Configuration.readTimeLimit < Configuration.callTimeLimit)
        #expect(Configuration.eventTimeLimit < Configuration.callTimeLimit)
        #expect(Configuration.settleLimit < Configuration.eventTimeLimit)
    }

    @Test("A read that Mail never answers is abandoned at the deadline with an error that says how to ask for less")
    func stuckReadIsAbandoned() async {
        let store = FakeMailStore()
        store.delay = .seconds(30)
        let started = ContinuousClock.now
        let result = await call(
            ToolCatalog.getName, ["id": .string(Fixtures.messages[0].id.encoded)], store: store,
            timeout: .milliseconds(100))
        #expect(ContinuousClock.now - started < .seconds(10))
        #expect(result.isError)
        #expect(result.text.contains("was abandoned"))
        #expect(result.text.contains("mail_status"))
    }

    @Test("A receipt shows the start of a long body and subject and says, before the data, how long each was")
    func receiptMarksWhatItCut() async {
        let body = String(repeating: "Invented sentence. ", count: 300).trimmingCharacters(in: .whitespaces)
        let subject = String(repeating: "s", count: 900)
        let store = FakeMailStore(
            outgoing: [
                OutgoingMessage(
                    id: 1, sender: "tester@example.invalid", subject: subject, visible: false,
                    to: ["someone@example.invalid"], cc: [], bcc: [], content: body)
            ])
        let result = await call(ToolCatalog.sendName, ["id": 1, "expected_name": "someone@example.invalid", "confirm": true], store: store)
        let width = Configuration.receiptBodyWidth
        #expect(
            result.text.hasPrefix(
                """
                Sent. This cannot be recalled.
                subject: the first \(Configuration.receiptSubjectWidth) of 900 characters are shown. All of it was sent.
                body: the first \(width) of \(body.count) characters are shown. All of it was sent.

                  from
                """))
        #expect(result.text.hasSuffix("\n\n" + String(body.prefix(width))))
        #expect(result.text.utf16.count < 2000)
    }

    @Test("A receipt lists the first addresses of a long list, counts all of them, and stays bounded")
    func receiptCutsLongLists() async {
        let many = (0..<400).map { "person-\(Self.padded($0))@fictitious.invalid" }
        let longName = String(repeating: "N", count: 300) + " <named@fictitious.invalid>"
        let store = FakeMailStore(
            outgoing: [
                OutgoingMessage(
                    id: 1, sender: "tester@example.invalid", subject: "Hello", visible: false,
                    to: ["someone@example.invalid"], cc: [longName], bcc: many, content: "Text")
            ])
        let expected = Format.recipientNames(store.outgoing[0])
        let result = await call(ToolCatalog.sendName, ["id": 1, "expected_name": .string(expected), "confirm": true], store: store)
        let shown = Configuration.receiptAddressCount
        #expect(!result.isError)
        #expect(
            result.text.hasPrefix(
                """
                Sent. This cannot be recalled.
                bcc: the first \(shown) of 400 addresses are shown. The message went to all 400.
                Addresses longer than \(ToolStandard.echoWidth) characters are shortened here. Each was used whole.


                """))
        #expect(result.text.contains("person-\(Self.padded(shown - 1))@fictitious.invalid"))
        #expect(!result.text.contains("person-\(Self.padded(shown))@fictitious.invalid"))
        #expect(result.text.utf16.count < ToolStandard.usualPage)
    }

    @Test("An outgoing message sent to thousands of people is bounded, and every recipient can be reached")
    func outgoingManyRecipients() async throws {
        let recipients = (0..<3000).map { "person-\(Self.padded($0))@fictitious.invalid" }
        let store = FakeMailStore(
            outgoing: [
                OutgoingMessage(
                    id: 1, sender: "tester@example.invalid", subject: "Many", visible: false, to: recipients, cc: [], bcc: [],
                    content: "Short body.")
            ])
        let whole = Format.outgoingText(store.outgoing[0])
        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await call(
                ToolCatalog.getOutgoingName,
                ["id": 1, "character_offset": .int(offset), "max_characters": .int(Configuration.maxCharactersRange.upperBound)],
                store: store)
            #expect(result.text.utf16.count <= ToolStandard.longestResult)
            let marker = try #require(result.text.range(of: "characters of subject, recipients and content\n\n"))
            joined += String(result.text[marker.upperBound...])
            offset = joined.count
        }
        #expect(joined == whole && joined.contains("person-2999@fictitious.invalid"))
    }

    @Test("A sender or subject wider than its column in the outgoing list is clipped and announced")
    func outgoingListClips() async {
        let store = FakeMailStore(
            outgoing: [
                OutgoingMessage(
                    id: 1, sender: "tester@example.invalid", subject: String(repeating: "s", count: 200) + " END", visible: false,
                    to: [], cc: [], bcc: [], content: nil)
            ])
        let result = await call(ToolCatalog.listOutgoingName, store: store)
        #expect(result.text.hasPrefix("Subject is clipped to \(Configuration.subjectWidth) characters in each row. Read one in full with mail_get_outgoing_message."))
        #expect(!result.text.contains("END"))
    }

    @Test("An outgoing id outside its range is refused with the range")
    func outgoingIdentifierRange() async {
        let result = await call(ToolCatalog.getOutgoingName, ["id": .int(Configuration.outgoingIdentifierRange.upperBound + 1)])
        #expect(result.isError && result.text.contains("from 0 to 2147483647"))
    }

    @Test("A window on an outgoing message chains like one on a received message")
    func outgoingWindowChains() async throws {
        let content = (0..<900).map { "Invented line \(Self.padded($0)) of a long body." }.joined(separator: "\n")
        let store = FakeMailStore(
            outgoing: [
                OutgoingMessage(
                    id: 1, sender: "tester@example.invalid", subject: "Long", visible: false, to: [], cc: [], bcc: [],
                    content: content)
            ])
        let whole = Format.outgoingText(store.outgoing[0])
        var offset = 0
        var joined = ""
        while offset < whole.count {
            let result = await call(
                ToolCatalog.getOutgoingName, ["id": 1, "character_offset": .int(offset), "max_characters": 7000], store: store)
            let marker = try #require(result.text.range(of: "characters of subject, recipients and content\n\n"))
            let part = String(result.text[marker.upperBound...])
            let last = offset + part.count
            let next = last < whole.count ? "Pass character_offset=\(last) for the rest." : "That is all."
            #expect(result.text.hasPrefix("Outgoing message text: characters \(offset + 1)–\(last) of \(whole.count). \(next)\n\n"))
            joined += part
            offset = last
        }
        #expect(joined == whole)
    }

    @Test("The source of a message and a signature's content are windows that chain")
    func sourceAndSignatureChain() async throws {
        let body = (0..<900).map { "Invented line \(Self.padded($0)) of a long text." }.joined(separator: "\n")
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.objects[.message(message.id)] = ["source": .text(body), "all headers": .text(body)]
        store.objects[.signature("Long")] = ["name": .text("Long"), "content": .text(body)]
        for (tool, arguments, label) in [
            (ToolCatalog.getMessageSourceName, ["id": .string(message.id.encoded), "part": "source"] as [String: Value], "Message source"),
            (ToolCatalog.getSignatureName, ["signature": "Long"], "Signature content"),
        ] {
            var offset = 0
            var joined = ""
            while offset < body.count {
                let result = await call(
                    tool, arguments.merging(["character_offset": .int(offset), "max_characters": 7000]) { $1 }, store: store)
                #expect(!result.isError && result.text.utf16.count <= ToolStandard.longestResult)
                let marker = try #require(result.text.range(of: "\(label): characters \(offset + 1)–"))
                let rest = result.text[marker.upperBound...]
                let part = String(rest[rest.range(of: "\n\n")!.upperBound...].dropFirst(tool == ToolCatalog.getSignatureName ? "Signature Long\n\n".count : 0))
                joined += part
                offset += part.count
            }
            #expect(joined == body, "\(tool)")
        }
    }

    @Test("The instructions and every tool description are within the longest a client keeps")
    func textsAreWithinTheLimit() {
        #expect(ToolStandard.overlongTexts(instructions: MailMCPServer.instructions, catalog: ToolCatalog.all()).isEmpty)
        #expect(!MailMCPServer.instructions.isEmpty)
    }

    private func properties(of tool: Tool) -> [String: [String: Value]] {
        guard case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [:] }
        return properties.compactMapValues(\.objectValue)
    }

    @Test("Every listing's schema states the range and default of limit and offset that the code enforces", arguments: listings)
    private func schemaStatesThePage(_ listing: Listing) throws {
        let tool = try #require(ToolCatalog.all().first { $0.name == listing.tool })
        let limit = try #require(properties(of: tool)["limit"])
        #expect(limit["minimum"]?.intValue == listing.limits.lowerBound)
        #expect(limit["maximum"]?.intValue == listing.limits.upperBound)
        #expect(limit["default"]?.intValue == listing.defaultLimit)
        let offset = try #require(properties(of: tool)["offset"])
        #expect(offset["minimum"]?.intValue == Configuration.offsetRange.lowerBound)
        #expect(offset["maximum"]?.intValue == Configuration.offsetRange.upperBound)
        #expect(offset["default"]?.intValue == 0)
        if listing.tool == ToolCatalog.listOutgoingName || listing.tool == ToolCatalog.listSelectedName {
            #expect(tool.description?.contains("Returns \(listing.defaultLimit) \(listing.tool == ToolCatalog.listSelectedName ? "messages" : "rows") to a page") == true)
        } else {
            #expect(tool.description?.contains("Returns \(listing.defaultLimit) \(listing.things == "messages" ? "messages" : "rows") to a page") == true)
        }
    }

    @Test("The window's schema states the range and default the code enforces")
    func schemaStatesTheWindow() throws {
        for name in [ToolCatalog.getName, ToolCatalog.getOutgoingName] {
            let tool = try #require(ToolCatalog.all().first { $0.name == name })
            let size = try #require(properties(of: tool)["max_characters"])
            #expect(size["minimum"]?.intValue == Configuration.maxCharactersRange.lowerBound)
            #expect(size["maximum"]?.intValue == Configuration.maxCharactersRange.upperBound)
            #expect(size["default"]?.intValue == Configuration.defaultMaxCharacters)
            let offset = try #require(properties(of: tool)["character_offset"])
            #expect(offset["minimum"]?.intValue == 0 && offset["default"]?.intValue == 0)
            #expect(offset["maximum"]?.intValue == Configuration.characterOffsetRange.upperBound)
            #expect(tool.description?.contains("in a window of \(Configuration.defaultMaxCharacters) characters") == true)
        }
        #expect(Configuration.defaultMaxCharacters == ToolStandard.usualPage)
    }

    @Test("The descriptions, the instructions and mail_status state the sizes and times the code enforces")
    func textsStateTheConstants() async {
        let search = ToolCatalog.search.description ?? ""
        let readSeconds = Configuration.readTimeLimit.components.seconds
        let callSeconds = Configuration.callTimeLimit.components.seconds
        #expect(search.contains("stops reading after \(readSeconds) seconds"))
        #expect(search.contains("sender is cut to \(Configuration.senderWidth) characters"))
        #expect(search.contains("subject to \(Configuration.subjectWidth)"))

        let instructions = MailMCPServer.instructions
        #expect(instructions.contains("windows of \(Configuration.defaultMaxCharacters) characters"))
        #expect(instructions.contains("after \(callSeconds) seconds"))
        #expect(ToolCatalog.accounts.description?.contains("Returns \(Configuration.accountLimit) rows to a page") == true)
        #expect(ToolCatalog.mailboxes.description?.contains("Returns \(Configuration.mailboxLimit) rows to a page") == true)
        #expect(search.contains("Returns \(Configuration.searchLimit) messages to a page"))
        #expect(ToolCatalog.move.description?.contains("the first \(Configuration.receiptNames)") == true)

        for name in [ToolCatalog.moveName, ToolCatalog.duplicateName, ToolCatalog.deleteName] {
            let tool = ToolCatalog.all().first { $0.name == name }
            #expect(tool?.description?.contains("at most \(Configuration.messageBatchLimit) ids") == true, "\(name)")
        }

        let send = ToolCatalog.send.description ?? ""
        #expect(send.contains("first \(Configuration.receiptBodyWidth) characters"))
        #expect(send.contains("first \(Configuration.receiptAddressCount) addresses"))
        #expect(send.contains("after \(callSeconds) seconds"))

        let status = await call(ToolCatalog.statusName).text
        #expect(status.contains("reads rows for up to \(readSeconds) seconds"))
        #expect(status.contains("\(Configuration.searchLimit) messages, up to \(Configuration.searchLimitRange.upperBound)"))
        #expect(status.contains("\(Configuration.accountLimit) rows, up to \(Configuration.accountLimitRange.upperBound)"))
        #expect(status.contains("\(Configuration.mailboxLimit) rows, up to \(Configuration.mailboxLimitRange.upperBound)"))
        #expect(status.contains("\(Configuration.defaultMaxCharacters) characters, up to \(Configuration.maxCharactersRange.upperBound)"))
        #expect(status.contains("call time limit") && status.contains("\(callSeconds) seconds"))
    }

    @Test("Every number in a schema has a range, and every default lies inside it")
    func everyNumberHasARange() {
        for tool in ToolCatalog.all() {
            for (name, property) in properties(of: tool) where property["type"]?.stringValue == "integer" {
                guard let minimum = property["minimum"]?.intValue, let maximum = property["maximum"]?.intValue
                else {
                    Issue.record("\(tool.name).\(name) states no range")
                    continue
                }
                if let value = property["default"]?.intValue {
                    #expect((minimum...maximum).contains(value), "\(tool.name).\(name)")
                }
            }
        }
    }

    @Test("Only the standard names page, window and date a result")
    func standardArgumentNames() {
        let standard: Set = ["limit", "offset", "character_offset", "max_characters", "from_date", "to_date"]
        let lookalikes: Set = [
            "max", "count", "max_results", "page", "page_size", "skip", "start", "max_chars", "max_length",
            "char_offset", "cursor", "body_limit", "since", "until", "before", "after", "start_date", "end_date",
        ]
        var used: Set<String> = []
        for tool in ToolCatalog.all() {
            let names = Set(properties(of: tool).keys)
            #expect(names.isDisjoint(with: lookalikes), "\(tool.name)")
            used.formUnion(names.intersection(standard))
        }
        #expect(used == standard)
    }
}
