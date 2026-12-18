import CoreServices
import Foundation
import Testing

@testable import MailMCPCore

private func reads(_ connection: FakeMailConnection, _ reference: Specifier, _ values: [(Code, EventValue)]) {
    for (code, value) in values { connection.answer("get \(describe(reference)).\(code)", value) }
}

private func chained(_ specifier: Specifier) -> Bool {
    if case .property(_, let container) = specifier {
        if case .property = container { return true }
        return chained(container)
    }
    if case .element(_, _, let container) = specifier { return chained(container) }
    return false
}

private func usesRange(_ specifier: Specifier) -> Bool {
    switch specifier {
    case .application: return false
    case .property(_, let container): return usesRange(container)
    case .element(_, .range, _): return true
    case .element(_, _, let container): return usesRange(container)
    }
}

private func specifiers(of event: ScriptEvent) -> [Specifier] {
    var found: [Specifier] = []
    func collect(_ value: EventValue) {
        switch value {
        case .specifier(let specifier): found.append(specifier)
        case .insertion(_, let specifier): found.append(specifier)
        case .list(let items): items.forEach(collect)
        default: break
        }
    }
    if let direct = event.directObject { collect(direct) }
    event.parameters.forEach { collect($0.value) }
    if let subject = event.subject { found.append(subject) }
    return found
}

@Suite("The store that sends Apple events")
struct EventMailStoreTests {

    @Test("The fake refuses what real apps refuse: a range of elements and a property read through another property")
    func theFakeIsStrict() async {
        let connection = FakeMailConnection()
        let range = Invented.inbox.range(MailTerms.message, from: 1, through: 5)
        let chain = Specifier.application.property("inmb").property("pnam")
        for target in [range.property("subj"), chain] {
            await #expect(throws: EventFailure.self) {
                _ = try await connection.send(MailTerms.Commands.get.event(direct: .specifier(target)), timeout: .seconds(1))
            }
        }
    }

    @Test("Nothing is sent to Mail while it is not running")
    func notRunning() async {
        let connection = FakeMailConnection()
        connection.setAvailability(.notRunning)
        await #expect(throws: ToolError.notAvailable(.notRunning)) { _ = try await Invented.store(connection).accounts() }
        await #expect(throws: ToolError.notAvailable(.notRunning)) {
            _ = try await Invented.store(connection).search(
                MessageQuery(account: "Personal", mailbox: "INBOX"), offset: 0, limit: 5, timeLimit: .seconds(5))
        }
        #expect(connection.events.isEmpty)
    }

    @Test("Accounts are read with one event for the names and one per account for its addresses")
    func accounts() async throws {
        let connection = FakeMailConnection()
        connection.answer("get app.mact[*].pnam", .list([.text("Personal"), .text("Work")]))
        connection.answer("get app.mact[1].emad", .list([.text("a@example.invalid")]))
        connection.answer("get app.mact[2].emad", .list([.text("b@example.invalid"), .text("c@example.invalid")]))
        let found = try await Invented.store(connection).accounts()
        #expect(
            found == [
                AccountInfo(name: "Personal", addresses: ["a@example.invalid"]),
                AccountInfo(name: "Work", addresses: ["b@example.invalid", "c@example.invalid"]),
            ])
        #expect(connection.events.count == 3)
    }

    @Test("A name that cannot be read is an error that names the property and the number, never an empty list of accounts")
    func failedReadIsNotEmpty() async {
        let connection = FakeMailConnection()
        connection.fail("get app.mact[*].pnam", EventFailure(number: -1728, message: "Can't get it."))
        await #expect(throws: ToolError.readFailed(property: "name", number: -1728, detail: "Can't get it.")) {
            _ = try await Invented.store(connection).accounts()
        }
        let second = FakeMailConnection()
        second.answer("get app.mact[*].pnam", .list([.text("Personal")]))
        second.fail("get app.mact[1].emad", EventFailure(number: -10000, message: nil))
        await #expect(throws: ToolError.readFailed(property: "email addresses", number: -10000, detail: nil)) {
            _ = try await Invented.store(second).accounts()
        }
        let nameless = FakeMailConnection()
        nameless.answer("get app.mact[*].pnam", .list([.text("")]))
        await #expect(throws: ToolError.emptyIdentifier(what: "account name")) { _ = try await Invented.store(nameless).accounts() }
    }

    @Test("Only the missing value is empty: a missing address list is none, and a type nobody expects is refused with its code and length")
    func missingAndUnknownTypes() async {
        let connection = FakeMailConnection()
        connection.answer("get app.mact[*].pnam", .list([.text("Personal")]))
        connection.answer("get app.mact[1].emad", .missing)
        #expect((try? await Invented.store(connection).accounts().first?.addresses) == [])
        let odd = FakeMailConnection()
        odd.answer("get app.mact[*].pnam", .list([.text("Personal")]))
        odd.answer("get app.mact[1].emad", .data("abcd", Data(count: 7)))
        await #expect(throws: ToolError.unexpectedReply(property: "email addresses", found: "7 bytes of type 'abcd'")) {
            _ = try await Invented.store(odd).accounts()
        }
    }

    @Test("Mailboxes of every account are read as two columns per account, and a column that disagrees in length is refused")
    func mailboxes() async throws {
        let connection = FakeMailConnection()
        connection.answer("get app.mact[*].pnam", .list([.text("Personal")]))
        let every = "app.mact[1].mbxp[*]"
        connection.answer("get \(every).pnam", .list([.text("INBOX"), .text("Archive")]))
        connection.answer("get \(every).mbuc", .list([.integer(4), .missing]))
        let found = try await Invented.store(connection).mailboxes(account: nil)
        #expect(
            found == [
                MailboxInfo(account: "Personal", name: "INBOX", unreadCount: 4),
                MailboxInfo(account: "Personal", name: "Archive", unreadCount: 0),
            ])
        connection.answer("get \(every).mbuc", .list([.integer(4)]))
        await #expect(throws: ToolError.self) { _ = try await Invented.store(connection).mailboxes(account: nil) }

        let named = FakeMailConnection()
        let owner = Specifier.application.named(MailTerms.account, "Personal")
        named.answer("get " + describe(owner), .specifier(owner))
        named.answer("get \(describe(owner.every(MailTerms.mailbox))).pnam", .list([.text("INBOX")]))
        named.answer("get \(describe(owner.every(MailTerms.mailbox))).mbuc", .list([.integer(2)]))
        let one = try await Invented.store(named).mailboxes(account: "Personal")
        #expect(one == [MailboxInfo(account: "Personal", name: "INBOX", unreadCount: 2)])
        let absent = FakeMailConnection()
        await #expect(throws: ToolError.notInMail(detail: "No account named 'Nobody'.", listedBy: ToolCatalog.accountsName)) {
            _ = try await Invented.store(absent).mailboxes(account: "Nobody")
        }
    }

    private func prepareSearch(
        _ connection: FakeMailConnection, query: MessageQuery, rows: [(id: Int, subject: String, date: Int)],
        newestLast: Bool = true
    ) -> Specifier {
        let box = Invented.prepareMailbox(connection)
        let matching = EventMailStore.matching(query, in: box)
        connection.answer("count \(describe(matching))", .integer(rows.count))
        for (position, row) in rows.enumerated() {
            let reference = Invented.message(row.id, in: box)
            connection.answer("get \(describe(EventMailStore.message(at: position, of: matching)))", .specifier(reference))
            reads(
                connection, reference,
                [
                    ("ID  ", .integer(row.id)), ("subj", .text(row.subject)), ("sndr", .text("Sender <s@example.invalid>")),
                    ("isrd", .boolean(false)), ("rdrc", .date(Date(timeIntervalSince1970: Double(row.date)))),
                ])
        }
        return matching
    }

    @Test("A search asks Mail to filter with one whose clause, counts the matches, and reads the newest page one message at a time, with no range")
    func search() async throws {
        let connection = FakeMailConnection()
        var query = MessageQuery(account: "Personal", mailbox: "INBOX", subject: "invoice", readStatus: false)
        query.from = Date(timeIntervalSince1970: 1_000)
        let rows = [(10, "first", 1_100), (20, "second", 1_200), (30, "third", 1_300)]
        let matching = prepareSearch(connection, query: query, rows: rows.map { (id: $0.0, subject: $0.1, date: $0.2) })
        let page = try await Invented.store(connection).search(query, offset: 0, limit: 2, timeLimit: .seconds(30))
        #expect(page.total == 3 && page.stopped == nil)
        #expect(page.rows.map(\.id.messageID) == [30, 20])
        #expect(page.rows.map(\.subject) == ["third", "second"])
        let count = try #require(connection.sent(prefix: "count").first)
        #expect(count.directObject == .specifier(matching) && count.parameters.isEmpty)
        #expect(describe(matching).contains("subj~\"invoice\"") && describe(matching).contains("rdrc>=") && describe(matching).contains("isrd=false"))
        for event in connection.events {
            for specifier in specifiers(of: event) {
                #expect(!usesRange(specifier) && !chained(specifier), "\(describe(specifier))")
            }
        }
        let second = try await Invented.store(connection).search(query, offset: 2, limit: 2, timeLimit: .seconds(30))
        #expect(second.rows.map(\.id.messageID) == [10])
    }

    @Test("A row of a search costs the number of events the instructions and the description state")
    func eventsPerRow() async throws {
        let connection = FakeMailConnection()
        let query = MessageQuery(account: "Personal", mailbox: "INBOX")
        _ = prepareSearch(connection, query: query, rows: [(id: 1, subject: "a", date: 100)])
        _ = try await Invented.store(connection).search(query, offset: 0, limit: 1, timeLimit: .seconds(5))
        let lookup = try #require(connection.events.firstIndex { connection.key($0).hasPrefix("count") }) + 1
        #expect(connection.events.count == lookup + Configuration.eventsPerSearchRow)
        #expect(ToolCatalog.search.description?.contains("costs Mail \(Configuration.eventsPerSearchRow) Apple events") == true)
    }

    @Test("Text typed into a search is the constant of one comparison, whatever it holds", arguments: MessageTextTests.hostile)
    func searchTextIsAConstant(_ text: String) throws {
        let query = MessageQuery(account: "A", mailbox: "B", subject: text, sender: text)
        let matching = EventMailStore.matching(query, in: Invented.inbox)
        guard case .element(_, .test(.allOf(let terms)), _) = matching else { Issue.record("not a whose clause"); return }
        #expect(terms.count == 2)
        for (term, code) in zip(terms, ["subj", "sndr"]) {
            #expect(term == .compare(property: Code(code), comparison: .contains, value: .text(text)))
        }
        let encoded = Descriptors.descriptor(for: matching)
        let logical = try #require(encoded.forKeyword(AEKeyword(keyAEKeyData)))
        let encodedTerms = try #require(logical.forKeyword(AEKeyword(keyAELogicalTerms)))
        for position in 1...2 {
            let comparison = try #require(encodedTerms.atIndex(position))
            #expect(comparison.forKeyword(AEKeyword(keyAEObject2))?.stringValue == text)
            #expect(comparison.forKeyword(AEKeyword(keyAECompOperator))?.enumCodeValue == UInt32(kAEContains))
        }
    }

    @Test("A search that matches nothing is empty whether Mail counts zero or answers that no such object exists")
    func noMatches() async throws {
        let query = MessageQuery(account: "Personal", mailbox: "INBOX", subject: "none")
        for failure in [nil, EventFailure(number: -1728, message: nil)] {
            let connection = FakeMailConnection()
            let box = Invented.prepareMailbox(connection)
            let matching = EventMailStore.matching(query, in: box)
            if let failure { connection.fail("count \(describe(matching))", failure) } else { connection.answer("count \(describe(matching))", .integer(0)) }
            let page = try await Invented.store(connection).search(query, offset: 0, limit: 5, timeLimit: .seconds(5))
            #expect(page.rows.isEmpty && page.total == 0 && page.stopped == nil)
        }
    }

    @Test("Without a filter a message is asked of its mailbox, because Mail refuses one of every message")
    func searchWithoutFilter() async throws {
        let connection = FakeMailConnection()
        let query = MessageQuery(account: "Personal", mailbox: "INBOX")
        let rows = [(id: 10, subject: "first", date: 1_100), (id: 20, subject: "second", date: 1_200)]
        _ = prepareSearch(connection, query: query, rows: rows)
        let page = try await Invented.store(connection).search(query, offset: 0, limit: 1, timeLimit: .seconds(30))
        #expect(page.rows.map(\.subject) == ["second"])
        #expect(page.total == 2)
    }

    @Test("A mailbox that shrinks while it is read stops the page and says so, and a read that fails for another reason is an error")
    func shrinkAndFailure() async throws {
        let query = MessageQuery(account: "Personal", mailbox: "INBOX")
        let connection = FakeMailConnection()
        let box = Invented.prepareMailbox(connection)
        let matching = EventMailStore.matching(query, in: box)
        connection.answers("count \(describe(matching))", [.integer(3), .integer(1)])
        connection.fail("get \(describe(EventMailStore.message(at: 2, of: matching)))", EventFailure(number: -1728, message: nil))
        let page = try await Invented.store(connection).search(query, offset: 0, limit: 5, timeLimit: .seconds(5))
        #expect(page.stopped == .mailboxChanged && page.rows.isEmpty && page.total == 3)

        let failing = FakeMailConnection()
        let rows = [(id: 1, subject: "a", date: 100), (id: 2, subject: "b", date: 200)]
        let again = prepareSearch(failing, query: query, rows: rows)
        failing.fail("get \(describe(Invented.message(2, in: Invented.inbox))).subj", EventFailure(number: -1728, message: "gone"))
        failing.answer("count \(describe(again))", .integer(2))
        let unreadable = try await Invented.store(failing).search(query, offset: 0, limit: 5, timeLimit: .seconds(5))
        #expect(unreadable.rows.map(\.subject) == ["a"] && unreadable.unreadable == 1 && unreadable.stopped == nil)
        #expect(unreadable.firstProblem == "subject (error -1728)" && unreadable.total == 2)
    }

    @Test("The time limit stops a search before the next row and the page says how far it got")
    func timeLimit() async throws {
        let query = MessageQuery(account: "Personal", mailbox: "INBOX")
        let connection = FakeMailConnection()
        _ = prepareSearch(connection, query: query, rows: [(id: 1, subject: "a", date: 100), (id: 2, subject: "b", date: 200)])
        let page = try await Invented.store(connection).search(query, offset: 0, limit: 5, timeLimit: .zero)
        #expect(page.stopped == .timeLimit && page.rows.isEmpty && page.total == 2)
    }

    private func prepareFetch(_ connection: FakeMailConnection, id: Int = 5) -> Specifier {
        let box = Invented.prepareMailbox(connection)
        let reference = Invented.prepareMessage(connection, id: id, in: box)
        reads(
            connection, reference,
            [
                ("subj", .text("Invented subject")), ("sndr", .text("Sender <s@example.invalid>")), ("rpto", .missing),
                ("meid", .text("<id@example.invalid>")), ("drcv", .date(Date(timeIntervalSince1970: 1_000))),
                ("rdrc", .date(Date(timeIntervalSince1970: 2_000))), ("isrd", .boolean(true)), ("ctnt", .text("Invented body")),
            ])
        connection.answer("get \(describe(reference.every(MailTerms.toRecipient))).radd", .list([.text("me@example.invalid")]))
        connection.answer("get \(describe(reference.every(MailTerms.toRecipient))).pnam", .list([.text("Me")]))
        connection.answer("get \(describe(reference.every(MailTerms.ccRecipient))).radd", .list([]))
        connection.answer("get \(describe(reference.every(MailTerms.ccRecipient))).pnam", .list([]))
        return reference
    }

    @Test("A message is read property by property from the specifier the lookup returned, and a missing reply-to is none")
    func fetch() async throws {
        let connection = FakeMailConnection()
        _ = prepareFetch(connection)
        let id = EmailID(account: "Personal", mailbox: "INBOX", messageID: 5)
        let detail = try #require(try await Invented.store(connection).fetch(id: id))
        #expect(detail.subject == "Invented subject" && detail.replyTo == nil && detail.isRead)
        #expect(detail.recipients == ["Me <me@example.invalid>"] && detail.ccRecipients.isEmpty)
        #expect(detail.body == "Invented body" && detail.rfcMessageID == "<id@example.invalid>")
        #expect(detail.dateReceived == Date(timeIntervalSince1970: 2_000))
        for event in connection.events { for specifier in specifiers(of: event) { #expect(!chained(specifier)) } }
    }

    @Test("A message that is gone is nothing, and one whose type Mail answers oddly is refused with its code")
    func fetchFailures() async throws {
        let id = EmailID(account: "Personal", mailbox: "INBOX", messageID: 5)
        let gone = FakeMailConnection()
        let box = Invented.prepareMailbox(gone)
        gone.fail(Invented.whoseID(MailTerms.message, 5, in: box), EventFailure(number: -1728, message: nil))
        #expect(try await Invented.store(gone).fetch(id: id) == nil)
        let noMailbox = FakeMailConnection()
        #expect(try await Invented.store(noMailbox).fetch(id: id) == nil)

        let odd = FakeMailConnection()
        let strange = prepareFetch(odd)
        odd.answer("get \(describe(strange)).subj", .data("tdta", Data(count: 3)))
        await #expect(throws: ToolError.unexpectedReply(property: "subject", found: "3 bytes of type 'tdta'")) {
            _ = try await Invented.store(odd).fetch(id: id)
        }
    }

    @Test("A property that is another object is read as that object's names, from the reference Mail returned and never through the property")
    func referenceProperties() async throws {
        let connection = FakeMailConnection()
        let personal = Specifier.application.named(MailTerms.account, "Personal")
        connection.answer("get app.inmb", .specifier(Invented.inbox))
        connection.answer("get \(describe(Invented.inbox)).pnam", .text("INBOX"))
        connection.answer("get \(describe(Invented.inbox)).mact", .specifier(personal))
        connection.answer("get \(describe(personal)).pnam", .text("Personal"))
        let spec = try #require(Properties.application.first { $0.name == "inbox" })
        let values = try #require(try await Invented.store(connection).values(of: .application, [spec]))
        #expect(values["inbox"] == .mailbox(account: "Personal", name: "INBOX"))
        for event in connection.events { for specifier in specifiers(of: event) { #expect(!chained(specifier)) } }

        let unnamed = FakeMailConnection()
        unnamed.answer("get app.inmb", .specifier(Invented.inbox))
        unnamed.answer("get \(describe(Invented.inbox)).pnam", .text(""))
        await #expect(throws: ToolError.emptyIdentifier(what: "name of a mailbox")) {
            _ = try await Invented.store(unnamed).values(of: .application, [spec])
        }
    }

    @Test("Values are decoded by their dictionary type: a choice by its enumeration, a list of choices, a file and the missing value")
    func decoding() async throws {
        let connection = FakeMailConnection()
        let account = Specifier.application.named(MailTerms.account, "Personal")
        connection.answer("get " + describe(account), .specifier(account))
        reads(
            connection, account,
            [
                ("atyp", .enumerated("etim")), ("port", .integer(993)), ("emad", .list([.text("a@example.invalid")])),
                ("path", .file("/Users/user/Library/Mail/V1")), ("dact", .missing),
            ])
        let specs = try ["account type", "port", "email addresses", "account directory", "delivery account"].map { name in
            try #require(Properties.accountCommon.first { $0.name == name })
        }
        let values = try #require(try await Invented.store(connection).values(of: .account("Personal"), specs))
        #expect(values["account type"] == .choice("imap") && values["port"] == .integer(993))
        #expect(values["email addresses"] == .textList(["a@example.invalid"]))
        #expect(values["account directory"] == .path("/Users/user/Library/Mail/V1"))
        #expect(values["delivery account"] == .missing)
        connection.answer("get \(describe(account)).port", .text("993"))
        await #expect(throws: ToolError.unexpectedReply(property: "port", found: "text")) {
            _ = try await Invented.store(connection).values(of: .account("Personal"), specs)
        }
        #expect(try await Invented.store(FakeMailConnection()).values(of: .account("Nobody"), specs) == nil)
    }

    @Test("A setting is set with one event, read back, and read again until Mail reports what was set")
    func setAndSettle() async throws {
        let connection = FakeMailConnection()
        let account = Specifier.application.named(MailTerms.account, "Personal")
        connection.answer("get " + describe(account), .specifier(account))
        connection.answers("get \(describe(account)).flln", [.text("Old Name"), .text("Old Name"), .text("A Person")])
        let result = try await Invented.store(connection).setValues(["full name": .text("A Person")], of: .account("Personal"))
        #expect(result?["full name"] == .text("A Person"))
        let sets = connection.sent(prefix: "set")
        #expect(sets.count == 1 && sets[0].parameter("data") == .text("A Person"))
        #expect(connection.sent(prefix: "get \(describe(account)).flln").count == 3)
    }

    @Test("A setting that Mail never reports as set within the time is not claimed either way")
    func neverSettles() async {
        let connection = FakeMailConnection()
        let account = Specifier.application.named(MailTerms.account, "Personal")
        connection.answer("get " + describe(account), .specifier(account))
        connection.answer("get \(describe(account)).flln", .text("Old Name"))
        let store = Invented.store(connection, settleLimit: .milliseconds(60))
        await #expect(throws: ToolError.notSettled(property: "full name")) {
            _ = try await store.setValues(["full name": .text("A Person")], of: .account("Personal"))
        }
    }

    @Test("When a set fails, the error lists what was already changed, and the rest is not touched")
    func setStops() async {
        let connection = FakeMailConnection()
        let account = Specifier.application.named(MailTerms.account, "Personal")
        connection.answer("get " + describe(account), .specifier(account))
        connection.fail("set \(describe(account)).flln", EventFailure(number: -10006, message: "Can't set it."))
        await #expect(throws: ToolError.propertiesStopped(applied: ["enabled"], detail: "error -10006: Can't set it.")) {
            _ = try await Invented.store(connection).setValues(
                ["enabled": .boolean(false), "full name": .text("A Person"), "user name": .text("never")], of: .account("Personal"))
        }
        #expect(connection.sent(prefix: "set").count == 2)
    }

    @Test("Another object is set as a reference to it, and the missing value is set as the missing value")
    func setReferences() async throws {
        let connection = FakeMailConnection()
        let account = Specifier.application.named(MailTerms.account, "Personal")
        let server = Specifier.application.named(MailTerms.smtpServer, "Outgoing")
        connection.answer("get " + describe(account), .specifier(account))
        connection.answer("get " + describe(server), .specifier(server))
        connection.answer("get \(describe(server)).pnam", .text("Outgoing"))
        connection.answers("get \(describe(account)).dact", [.specifier(server)])
        _ = try await Invented.store(connection).setValues(["delivery account": .named("Outgoing")], of: .account("Personal"))
        #expect(connection.sent(prefix: "set").first?.parameter("data") == .specifier(server))
        let none = FakeMailConnection()
        none.answer("get " + describe(account), .specifier(account))
        none.answer("get \(describe(account)).dact", .missing)
        _ = try await Invented.store(none).setValues(["delivery account": .missing], of: .account("Personal"))
        #expect(none.sent(prefix: "set").first?.parameter("data") == .missing)
    }

    @Test("A rule is made with one event that carries the container, the location and the properties, and the rest is set after it")
    func makeRule() async throws {
        let connection = FakeMailConnection()
        let rule = Specifier.application.named(MailTerms.rule, "Invented rule")
        connection.answer("make", .specifier(rule))
        connection.answer("get \(describe(rule)).pnam", .text("Invented rule"))
        let created = try await Invented.store(connection).createObject(
            .rule, properties: ["name": .text("Invented rule"), "enabled": .boolean(true)], in: nil)
        #expect(created == .rule("Invented rule"))
        let make = try #require(connection.sent("make").first)
        #expect(make.parameter("kocl") == .type(MailTerms.rule))
        #expect(make.parameter("insh") == .insertion(position: MailTerms.endOfContainer, of: Specifier.application.every(MailTerms.rule)))
        #expect(make.parameter("prdt") == .record([RecordField("pnam", .text("Invented rule"))]))
        #expect(make.subject == .application)
        #expect(connection.sent(prefix: "set").first?.parameter("data") == .boolean(true))
    }

    @Test("A condition is made inside its rule, and its index is the count of conditions after it")
    func makeCondition() async throws {
        let connection = FakeMailConnection()
        let rule = Specifier.application.named(MailTerms.rule, "R")
        connection.answer(
            "get " + describe(Specifier.application.whose(MailTerms.rule, .equals(property: "pnam", value: .text("R")))),
            .list([.specifier(rule)]))
        connection.answer("make", .specifier(rule.element(MailTerms.ruleCondition, 2)))
        connection.answer("count \(describe(rule))", .integer(2))
        let created = try await Invented.store(connection).createObject(
            .ruleCondition, properties: ["expression": .text("x"), "rule type": .choice("subject header")], in: .rule("R"))
        #expect(created == .ruleCondition(rule: "R", index: 2))
        let make = try #require(connection.sent("make").first)
        #expect(make.subject == rule && make.parameter("prdt") == .record([RecordField("rexp", .text("x"))]))
        #expect(connection.sent(prefix: "set").first?.parameter("data") == .enumerated("tsub"))
    }

    @Test("Two rules with one name are ambiguous and nothing is read or changed through either")
    func ambiguousRule() async {
        let connection = FakeMailConnection()
        let first = Specifier.application.named(MailTerms.rule, "R")
        let query = "get " + describe(Specifier.application.whose(MailTerms.rule, .equals(property: "pnam", value: .text("R"))))
        connection.answer(query, .list([.specifier(first), .specifier(first)]))
        await #expect(throws: ToolError.storeFailure("Mail holds 2 rules with that name.")) {
            _ = try await Invented.store(connection).values(of: .rule("R"), Properties.rule)
        }
    }

    @Test("A list is counted, and only the rows of the page are read, each from its own index")
    func list() async throws {
        let connection = FakeMailConnection()
        connection.answer("count app", .integer(3))
        for position in 1...3 {
            let rule = Specifier.application.element(MailTerms.rule, position)
            connection.answer("get \(describe(rule)).pnam", .text("Rule \(position)"))
        }
        let spec = try #require(Properties.rule.first { $0.name == "name" })
        let page = try await Invented.store(connection).list(.rule, in: nil, [spec], offset: 1, limit: 5)
        #expect(page.total == 3 && page.rows == [["name": .text("Rule 2")], ["name": .text("Rule 3")]])
        let count = try #require(connection.sent(prefix: "count").first)
        #expect(count.parameter("kocl") == .type(MailTerms.rule))
    }

    private func prepareMove(_ connection: FakeMailConnection) -> (source: Specifier, destination: Specifier) {
        let source = Invented.prepareMailbox(connection)
        let destination = Invented.prepareMailbox(connection, name: "Archive")
        return (source, destination)
    }

    @Test("Messages are moved one event each to the mailbox that was looked up, and a message that is gone is reported, not skipped silently")
    func move() async throws {
        let connection = FakeMailConnection()
        let (source, destination) = prepareMove(connection)
        let first = Invented.prepareMessage(connection, id: 1, in: source)
        connection.answer(Invented.whoseID(MailTerms.message, 2, in: source), .list([]))
        let ids = [1, 2].map { EmailID(account: "Personal", mailbox: "INBOX", messageID: $0) }
        let outcome = try await Invented.store(connection).moveMessages(ids, toAccount: "Personal", toMailbox: "Archive")
        #expect(outcome == BatchOutcome(processed: 1, missing: [ids[1]]))
        let events = connection.sent(prefix: "move")
        #expect(events.count == 1 && events[0].directObject == .specifier(first) && events[0].parameter("insh") == .specifier(destination))
    }

    @Test("A move that Mail refuses stops the batch and says how many were done")
    func moveStops() async {
        let connection = FakeMailConnection()
        let (source, _) = prepareMove(connection)
        let first = Invented.prepareMessage(connection, id: 1, in: source)
        connection.fail("move \(describe(first))", EventFailure(number: -10000, message: "Refused."))
        let ids = [EmailID(account: "Personal", mailbox: "INBOX", messageID: 1)]
        await #expect(throws: ToolError.batchStopped(processed: 0, total: 1, detail: "error -10000: Refused.")) {
            _ = try await Invented.store(connection).moveMessages(ids, toAccount: "Personal", toMailbox: "Archive")
        }
        let absent = FakeMailConnection()
        _ = Invented.prepareMailbox(absent)
        await #expect(throws: ToolError.batchStopped(processed: 0, total: 1, detail: "No mailbox 'Archive' in account 'Personal'.")) {
            _ = try await Invented.store(absent).moveMessages(ids, toAccount: "Personal", toMailbox: "Archive")
        }
    }

    @Test("Messages are deleted and duplicated with the commands of the dictionary")
    func deleteAndDuplicate() async throws {
        let connection = FakeMailConnection()
        let (source, destination) = prepareMove(connection)
        let message = Invented.prepareMessage(connection, id: 1, in: source)
        let ids = [EmailID(account: "Personal", mailbox: "INBOX", messageID: 1)]
        let store = Invented.store(connection)
        #expect(try await store.deleteMessages(ids).processed == 1)
        #expect(try await store.duplicateMessages(ids, toAccount: "Personal", toMailbox: "Archive").processed == 1)
        let removed = try #require(connection.sent(prefix: "delete").first)
        #expect(removed.directObject == .specifier(message) && removed.parameters.isEmpty)
        let copied = try #require(connection.sent(prefix: "duplicate").first)
        #expect(copied.parameter("insh") == .specifier(destination))
    }

    @Test("The messages a viewer has selected are summarised with the names of their mailbox and account")
    func selectedMessages() async throws {
        let connection = FakeMailConnection()
        let viewer = Specifier.application.identified(MailTerms.messageViewer, .integer(3))
        connection.answer(
            "get " + describe(Specifier.application.whose(MailTerms.messageViewer, .equals(property: "ID  ", value: .integer(3)))),
            .list([.specifier(viewer)]))
        let reference = Invented.message(9)
        connection.answer("get \(describe(viewer)).smgs", .list([.specifier(reference)]))
        reads(
            connection, reference,
            [
                ("ID  ", .integer(9)), ("subj", .text("Chosen")), ("sndr", .text("s@example.invalid")), ("isrd", .boolean(false)),
                ("rdrc", .date(Date(timeIntervalSince1970: 5))), ("mbxp", .specifier(Invented.inbox)),
            ])
        connection.answer("get \(describe(Invented.inbox)).pnam", .text("INBOX"))
        connection.answer("get \(describe(Invented.inbox)).mact", .specifier(Invented.personal))
        connection.answer("get \(describe(Invented.personal)).pnam", .text("Personal"))
        let listing = try await Invented.store(connection).messages(of: .messageViewer(3), property: "smgs", offset: 0, limit: 5)
        #expect(listing.total == 1 && listing.rows.first?.id == EmailID(account: "Personal", mailbox: "INBOX", messageID: 9))
        let none = FakeMailConnection()
        none.answer(
            "get " + describe(Specifier.application.whose(MailTerms.messageViewer, .equals(property: "ID  ", value: .integer(3)))),
            .list([.specifier(viewer)]))
        none.answer("get \(describe(viewer)).smgs", .missing)
        #expect(try await Invented.store(none).messages(of: .messageViewer(3), property: "smgs", offset: 0, limit: 5).total == 0)
    }

    @Test("An attachment is found by reading the ids of the message's attachments, and saved with the file the caller chose")
    func saveAttachment() async throws {
        let connection = FakeMailConnection()
        let box = Invented.prepareMailbox(connection)
        let message = Invented.prepareMessage(connection, id: 4, in: box)
        connection.answer("get \(describe(message.every(MailTerms.mailAttachment))).ID  ", .list([.text("A1"), .text("A2")]))
        let target = EmailID(account: "Personal", mailbox: "INBOX", messageID: 4)
        try await Invented.store(connection).saveAttachment(.attachment(message: target, id: "A2"), toPath: "/Users/user/Downloads/x.pdf")
        let save = try #require(connection.sent(prefix: "coresave").first)
        #expect(save.directObject == .specifier(message.element(MailTerms.mailAttachment, 2)))
        #expect(save.parameter("kfil") == .file("/Users/user/Downloads/x.pdf"))
        await #expect(throws: ToolError.notFound(id: "attachment")) {
            try await Invented.store(connection).saveAttachment(.attachment(message: target, id: "A9"), toPath: "/Users/user/Downloads/y.pdf")
        }
    }

    @Test("The commands of the application carry the account Mail was asked about, and nothing launches Mail")
    func applicationCommands() async throws {
        let connection = FakeMailConnection()
        let account = Specifier.application.named(MailTerms.account, "Personal")
        connection.answer("get " + describe(account), .specifier(account))
        let store = Invented.store(connection)
        try await store.checkForNewMail(account: "Personal")
        try await store.checkForNewMail(account: nil)
        try await store.synchronize(account: "Personal")
        try await store.importMailbox(path: "/Users/user/Downloads/x.mbox")
        try await store.openMailto("mailto:someone@example.invalid")
        let checks = connection.sent(prefix: "emalchma")
        #expect(checks.count == 2 && checks[0].parameter("acna") == .specifier(account) && checks[1].parameters.isEmpty)
        #expect(connection.sent(prefix: "emalsyac").first?.parameter("acna") == .specifier(account))
        #expect(connection.sent(prefix: "emalimmx").first?.parameter("mbpt") == .file("/Users/user/Downloads/x.mbox"))
        #expect(connection.sent(prefix: "emalemto").first?.directObject == .text("mailto:someone@example.invalid"))
    }

    private let draft = OutgoingDraft(
        to: ["you@example.invalid"], cc: ["them@example.invalid"], subject: "Invented subject", body: "Invented body",
        from: "me@example.invalid")

    @Test("A draft is made with one make event, then its sender and each recipient, with the draft as the subject of each")
    func createDraft() async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 41, to: ["you@example.invalid"])
        connection.answer("get \(describe(reference.every(MailTerms.ccRecipient))).radd", .list([.text("them@example.invalid")]))
        connection.answer("get \(describe(reference.every(MailTerms.ccRecipient))).pnam", .list([.text("")]))
        connection.answers("make", [.specifier(reference), .missing])
        let message = try await Invented.store(connection).createOutgoingMessage(draft)
        #expect(message.id == 41 && message.to == ["you@example.invalid"] && message.cc == ["them@example.invalid"])
        let makes = connection.sent("make")
        #expect(makes.count == 3)
        #expect(makes[0].parameter("kocl") == .type(MailTerms.outgoingMessage) && makes[0].subject == .application)
        #expect(
            makes[0].parameter("prdt")
                == .record([
                    RecordField("subj", .text("Invented subject")), RecordField("ctnt", .text("Invented body")),
                    RecordField("pvis", .boolean(false)),
                ]))
        #expect(makes[1].parameter("kocl") == .type(MailTerms.toRecipient) && makes[1].subject == reference)
        #expect(
            makes[1].parameter("insh") == .insertion(position: MailTerms.endOfContainer, of: reference.every(MailTerms.toRecipient)))
        #expect(makes[1].parameter("prdt") == .record([RecordField("radd", .text("you@example.invalid"))]))
        #expect(connection.sent(prefix: "set").first?.parameter("data") == .text("me@example.invalid"))
    }

    @Test("A draft read before Mail has caught up is read again, and one that never catches up is reported with its id, not lost")
    func draftSettles() async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 42, to: ["you@example.invalid"])
        connection.answer("get \(describe(reference.every(MailTerms.ccRecipient))).radd", .list([.text("them@example.invalid")]))
        connection.answer("get \(describe(reference.every(MailTerms.ccRecipient))).pnam", .list([.text("")]))
        connection.answers("get \(describe(reference)).subj", [.text("Previous subject"), .text("Invented subject")])
        connection.answers("make", [.specifier(reference), .missing])
        let message = try await Invented.store(connection).createOutgoingMessage(draft)
        #expect(message.subject == "Invented subject")

        let stuck = FakeMailConnection()
        let held = Invented.prepareOutgoing(stuck, id: 43, subject: "Previous subject")
        stuck.answers("make", [.specifier(held), .missing])
        let store = Invented.store(stuck, settleLimit: .milliseconds(50))
        do {
            _ = try await store.createOutgoingMessage(draft)
            Issue.record("a draft that never settled was reported as made")
        } catch let error as ToolError {
            #expect(error.message.contains("outgoing message id 43"))
        }
    }

    @Test("Replying, forwarding and redirecting send the command with the message and the window flag, and read the draft Mail returns")
    func compose() async throws {
        let connection = FakeMailConnection()
        let box = Invented.prepareMailbox(connection)
        let message = Invented.prepareMessage(connection, id: 5, in: box)
        let reply = Invented.prepareOutgoing(connection, id: 50)
        connection.answer("emalrpms \(describe(message))", .specifier(reply))
        connection.answer("emalfwms \(describe(message))", .specifier(reply))
        connection.answer("emalrdms \(describe(message))", .specifier(reply))
        let id = EmailID(account: "Personal", mailbox: "INBOX", messageID: 5)
        let store = Invented.store(connection)
        for command in [ComposeCommand.reply, .replyToAll, .forward, .redirect] {
            #expect(try await store.compose(command, from: id, openingWindow: false)?.id == 50)
        }
        let replies = connection.sent(prefix: "emalrpms")
        #expect(replies.count == 2 && replies[0].parameter("rpal") == .boolean(false) && replies[1].parameter("rpal") == .boolean(true))
        #expect(replies.allSatisfy { $0.parameter("ropw") == .boolean(false) })
        #expect(connection.sent(prefix: "emalfwms").first?.parameter("rpal") == nil)
        let unanswered = FakeMailConnection()
        let other = Invented.prepareMailbox(unanswered)
        _ = Invented.prepareMessage(unanswered, id: 5, in: other)
        await #expect(throws: ToolError.self) { _ = try await Invented.store(unanswered).compose(.reply, from: id, openingWindow: false) }
    }

    @Test("Files are attached one make event each, in the content of the draft, and each is confirmed by the count growing")
    func attach() async throws {
        let connection = FakeMailConnection()
        let draft = Invented.prepareOutgoing(connection, id: 60)
        let content = draft.property(MailTerms.outgoingContent.code)
        connection.answers("count \(describe(content))", [.integer(0), .integer(0), .integer(1), .integer(2)])
        let store = Invented.store(connection)
        try await store.addAttachments(
            paths: ["/Users/user/Downloads/a.pdf", "/Users/user/Downloads/b.pdf"], toOutgoingMessage: 60)
        let makes = connection.sent("make")
        #expect(makes.count == 2)
        #expect(makes[0].parameter("kocl") == .type(MailTerms.attachment) && makes[0].subject == draft)
        #expect(makes[0].parameter("insh") == .insertion(position: MailTerms.endOfContainer, of: content.every(MailTerms.attachment)))
        #expect(makes[1].parameter("prdt") == .record([RecordField("atfn", .file("/Users/user/Downloads/b.pdf"))]))
        #expect(store.ledger.expected(60) == 2)
        #expect(connection.sent(prefix: "get \(describe(content))").isEmpty)
        let refusing = FakeMailConnection()
        _ = Invented.prepareOutgoing(refusing, id: 61)
        refusing.fail("make", EventFailure(number: -10000, message: "Refused."))
        await #expect(throws: ToolError.stoppedAfter(done: "attaching 0 of 1 files", detail: "error -10000: Refused.")) {
            try await Invented.store(refusing).addAttachments(paths: ["/Users/user/Downloads/a.pdf"], toOutgoingMessage: 61)
        }
    }

    @Test("An attachment whose count never grows is reported as not known to be attached, and is not expected at send")
    func attachNotConfirmed() async {
        let connection = FakeMailConnection()
        _ = Invented.prepareOutgoing(connection, id: 62, attachments: 0)
        let store = Invented.store(connection, settleLimit: .milliseconds(50))
        do {
            try await store.addAttachments(paths: ["/Users/user/Downloads/a.pdf"], toOutgoingMessage: 62)
            Issue.record("an attachment that was not confirmed was reported as attached")
        } catch let error as ToolError {
            #expect(error.message.contains("not known whether it was attached"))
        } catch {
            Issue.record("\(error)")
        }
        #expect(store.ledger.expected(62) == nil)
    }

    @Test("Mail answers neither the names of a draft's attachments nor the list of them, so nothing here asks")
    func namesAreNeverAsked() async throws {
        let connection = FakeMailConnection()
        let draft = Invented.prepareOutgoing(connection, id: 63, attachments: 1)
        let content = draft.property(MailTerms.outgoingContent.code)
        for target in [content.element(MailTerms.attachment, 1).property(MailTerms.attachmentFileName.code), content.every(MailTerms.attachment)] {
            await #expect(throws: EventFailure.self) {
                _ = try await connection.send(MailTerms.Commands.get.event(direct: .specifier(target)), timeout: .seconds(1))
            }
        }
        connection.answer("send \(describe(draft))", .boolean(true))
        let store = Invented.store(connection)
        _ = try await store.send(outgoingMessageID: 63, expecting: try await receipt(store, id: 63))
        let asked = connection.events.dropFirst(2).flatMap { event -> [Specifier] in specifiers(of: event) }
        #expect(!asked.contains { describe($0).contains("atfn") || describe($0).contains("atts[*]") })
    }

    @Test("No outgoing message is closed or deleted by this server: the store refuses and sends nothing")
    func draftsAreNotRemoved() async {
        let connection = FakeMailConnection()
        _ = Invented.prepareOutgoing(connection, id: 64)
        await #expect(throws: ToolError.self) { try await Invented.store(connection).deleteObject(.outgoingMessage(64)) }
        #expect(connection.sentVerbs(["delete", "coreclos"]).isEmpty)
        #expect(connection.events.allSatisfy { "\($0.eventClass)\($0.eventID)" != "coreclos" && "\($0.eventClass)\($0.eventID)" != "coredelo" })
    }

    private func receipt(_ store: EventMailStore, id: Int) async throws -> SentReceipt {
        let message = try #require(try await store.outgoingMessage(id: id))
        return SentReceipt(message, attachmentCount: try await store.attachmentCount(ofOutgoingMessage: id))
    }

    @Test("A message is sent with one send event, and the receipt is what was read just before it")
    func sendOnce() async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 70, attachments: 1)
        connection.answer("send \(describe(reference))", .boolean(true))
        let store = Invented.store(connection)
        let expected = try await receipt(store, id: 70)
        let sent = try await store.send(outgoingMessageID: 70, expecting: expected)
        #expect(sent == expected && sent?.attachmentCount == 1)
        #expect(connection.sent("send \(describe(reference))").count == 1)
        #expect(try await store.send(outgoingMessageID: 71, expecting: expected) == nil)
    }

    @Test("A send that ends in any failure, a time-out or a reply that is not true may have gone out, and is never repeated", arguments: [
        -1712, -609, -10000, -1728,
    ])
    func sendOutcomeIsUnknown(_ number: Int) async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 72)
        connection.fail("send \(describe(reference))", EventFailure(number: number, message: "Invented."))
        let store = Invented.store(connection)
        let expected = try await receipt(store, id: 72)
        await #expect(throws: ToolError.sendOutcomeUnknown(tool: ToolCatalog.sendName, detail: "error \(number): Invented.")) {
            _ = try await store.send(outgoingMessageID: 72, expecting: expected)
        }
        #expect(connection.sent("send \(describe(reference))").count == 1)
    }

    @Test("A reply of false, of another type or of nothing is not a statement that nothing was sent", arguments: [
        EventValue.boolean(false), .text("done"), .missing, .integer(1),
    ])
    func sendUnexpectedReply(_ reply: EventValue) async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 73)
        connection.answer("send \(describe(reference))", reply)
        let store = Invented.store(connection)
        let expected = try await receipt(store, id: 73)
        do {
            _ = try await store.send(outgoingMessageID: 73, expecting: expected)
            Issue.record("a send that was not confirmed was reported as sent")
        } catch let error as ToolError {
            guard case .sendOutcomeUnknown = error else { Issue.record("\(error)"); return }
            #expect(error.message.contains("NOT KNOWN WHETHER THE MESSAGE WAS SENT") && error.message.contains("Do not call"))
            #expect(!error.message.lowercased().contains("was not sent") && !error.message.lowercased().contains("nothing was sent"))
        }
        #expect(connection.sent("send \(describe(reference))").count == 1)
    }

    @Test("A draft whose attachments cannot be counted is not sent")
    func uncountableAttachmentsBlockTheSend() async throws {
        for number in [-1728, -10000] {
            let connection = FakeMailConnection()
            let reference = Invented.prepareOutgoing(connection, id: 74, attachments: 1)
            connection.answer("send \(describe(reference))", .boolean(true))
            let store = Invented.store(connection)
            let expected = try await receipt(store, id: 74)
            let content = reference.property(MailTerms.outgoingContent.code)
            connection.fail("count \(describe(content))", EventFailure(number: number, message: nil))
            await #expect(throws: ToolError.self) { _ = try await store.send(outgoingMessageID: 74, expecting: expected) }
            #expect(connection.sentVerbs(["send"]).isEmpty)
            await #expect(throws: ToolError.self) { _ = try await store.attachmentCount(ofOutgoingMessage: 74) }
        }
    }

    @Test("A draft that holds fewer attachments than this server added is not sent, and one made elsewhere is sent with its count")
    func ledger() async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 75, attachments: 0)
        let content = reference.property(MailTerms.outgoingContent.code)
        connection.answers("count \(describe(content))", [.integer(0), .integer(1), .integer(0), .integer(0)])
        connection.answer("send \(describe(reference))", .boolean(true))
        let store = Invented.store(connection)
        try await store.addAttachments(paths: ["/Users/user/Downloads/a.pdf"], toOutgoingMessage: 75)
        let lower = SentReceipt(try #require(try await store.outgoingMessage(id: 75)), attachmentCount: 0)
        await #expect(throws: ToolError.attachmentsMissing(expected: 1, found: 0)) {
            _ = try await store.send(outgoingMessageID: 75, expecting: lower)
        }
        #expect(connection.sentVerbs(["send"]).isEmpty)

        let elsewhere = FakeMailConnection()
        let made = Invented.prepareOutgoing(elsewhere, id: 76, attachments: 2)
        elsewhere.answer("send \(describe(made))", .boolean(true))
        let other = Invented.store(elsewhere)
        let sent = try await other.send(outgoingMessageID: 76, expecting: try await receipt(other, id: 76))
        #expect(sent?.attachmentCount == 2)
    }

    @Test("A draft that changed since the receipt was made is not sent")
    func changedDraftIsNotSent() async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 75)
        let store = Invented.store(connection)
        let expected = try await receipt(store, id: 75)
        connection.answer("get \(describe(reference)).subj", .text("Another subject"))
        await #expect(throws: ToolError.draftChanged) { _ = try await store.send(outgoingMessageID: 75, expecting: expected) }
        #expect(connection.sentVerbs(["send"]).isEmpty)
    }

    @Test("Through the tool, a send that times out tells the person it may have gone out and how to check")
    func sendThroughTheTool() async throws {
        let connection = FakeMailConnection()
        let reference = Invented.prepareOutgoing(connection, id: 76)
        connection.fail("send \(describe(reference))", EventFailure(number: -1712, message: nil))
        let tools = MailTools(store: Invented.store(connection), calendar: Fixtures.calendar)
        let result = await tools.handle(.init(name: ToolCatalog.sendName, arguments: ["id": 76, "expected_name": "you@example.invalid", "confirm": true]))
        #expect(result.isError)
        #expect(result.text.contains("NOT KNOWN WHETHER THE MESSAGE WAS SENT") && result.text.contains("Sent mailbox"))
        #expect(connection.sent("send \(describe(reference))").count == 1)
        let unconfirmed = await tools.handle(.init(name: ToolCatalog.sendName, arguments: ["id": 76, "expected_name": "you@example.invalid"]))
        #expect(unconfirmed.isError && connection.sent("send \(describe(reference))").count == 1)
    }

    @Test("No event of any tool uses a range or reads a property through another property")
    func noRangesAnywhere() async throws {
        let connection = FakeMailConnection()
        _ = prepareFetch(connection)
        _ = try await Invented.store(connection).fetch(id: EmailID(account: "Personal", mailbox: "INBOX", messageID: 5))
        for event in connection.events { for specifier in specifiers(of: event) { #expect(!usesRange(specifier)) } }
    }
}
