import Foundation
import Synchronization
import Testing

@testable import MailMCPCore

@Suite("What every tool declares, names and refuses")
struct NamesTests {

    private func required(_ tool: Tool) -> Set<String> {
        Set((tool.inputSchema.objectValue?["required"]?.arrayValue ?? []).compactMap(\.stringValue))
    }

    @Test("Every tool declares an effect and the kind of object, and what is read is read-only")
    func declarations() {
        for tool in ToolCatalog.all() {
            #expect(!tool.objectKind.isEmpty, "\(tool.name)")
            #expect((tool.effect == .read) == (tool.annotations.readOnlyHint == true), "\(tool.name)")
            #expect((tool.effect == .delete) == tool.name.contains("delete"), "\(tool.name)")
            #expect((tool.effect == .send) == (tool.name == ToolCatalog.sendName), "\(tool.name)")
        }
    }

    @Test("What deletes, moves or sends requires the name the caller believes it has, and nothing else does")
    func namesAreRequired() {
        let singular: Set = [
            ToolCatalog.sendName, ToolCatalog.deleteMailboxName, ToolCatalog.deleteRuleName,
            ToolCatalog.deleteRuleConditionName, ToolCatalog.deleteSignatureName,
        ]
        let plural: Set = [ToolCatalog.moveName, ToolCatalog.deleteName]
        for tool in ToolCatalog.all() {
            #expect(required(tool).contains("expected_name") == singular.contains(tool.name), "\(tool.name)")
            #expect(required(tool).contains("expected_names") == plural.contains(tool.name), "\(tool.name)")
        }
        let optional = ToolCatalog.updateMessage.inputSchema.objectValue?["properties"]?.objectValue?["expected_names"]
        #expect(optional != nil && !required(ToolCatalog.updateMessage).contains("expected_names"))
    }

    @Test("The tools that do not require confirm in the schema are exactly the ones whose confirmation depends on the call, each with its reason")
    func conditionalConfirmation() {
        let conditional = ToolCatalog.all().filter { $0.unconfirmedBecause != nil }.map(\.name)
        #expect(
            Set(conditional) == [
                ToolCatalog.updateApplicationName, ToolCatalog.updateAccountName, ToolCatalog.moveName, ToolCatalog.updateMessageName,
                ToolCatalog.createRuleName, ToolCatalog.updateRuleName, ToolCatalog.checkName, ToolCatalog.synchronizeName,
            ])
        for tool in ToolCatalog.all() where conditional.contains(tool.name) && !tool.name.contains("check") && !tool.name.contains("synchronize") {
            let properties = tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
            #expect(properties["confirm"] != nil && !required(tool).contains("confirm"), "\(tool.name)")
        }
    }

    fileprivate struct Refusal: Sendable, CustomTestStringConvertible {
        var tool: String
        var arguments: [String: Value]
        var failure: String
        var present: String
        var testDescription: String { tool }
    }

    private static let first = Value.string(Fixtures.messages[0].id.encoded)
    private static let second = Value.string(Fixtures.messages[1].id.encoded)

    private static let mismatches = [
        Refusal(
            tool: ToolCatalog.moveName,
            arguments: ["ids": [first], "expected_names": ["Other"], "to_account": "Work", "to_mailbox": "INBOX"],
            failure: "ToolError.namesMismatch", present: "Invoice for July"),
        Refusal(
            tool: ToolCatalog.deleteName, arguments: ["ids": [first], "expected_names": ["Other"], "confirm": true],
            failure: "ToolError.namesMismatch", present: "Invoice for July"),
        Refusal(
            tool: ToolCatalog.updateMessageName,
            arguments: ["ids": [first], "expected_names": ["Other"], "junk_mail_status": true, "confirm": true],
            failure: "ToolError.namesMismatch", present: "Invoice for July"),
        Refusal(
            tool: ToolCatalog.sendName, arguments: ["id": 9001, "expected_name": "Other", "confirm": true],
            failure: "ToolError.nameMismatch", present: "friend@example.invalid"),
        Refusal(
            tool: ToolCatalog.deleteMailboxName,
            arguments: ["account": "Personal", "mailbox": "INBOX", "expected_name": "Other", "confirm": true],
            failure: "ToolError.nameMismatch", present: "INBOX"),
        Refusal(
            tool: ToolCatalog.deleteRuleName, arguments: ["rule": "R", "expected_name": "Other", "confirm": true],
            failure: "ToolError.nameMismatch", present: "R"),
        Refusal(
            tool: ToolCatalog.deleteRuleConditionName,
            arguments: ["rule": "R", "expected_name": "Other", "index": 1, "confirm": true],
            failure: "ToolError.nameMismatch", present: "R"),
        Refusal(
            tool: ToolCatalog.deleteSignatureName, arguments: ["signature": "Work", "expected_name": "Other", "confirm": true],
            failure: "ToolError.nameMismatch", present: "Work"),
    ]

    private func stocked() -> FakeMailStore {
        let store = FakeMailStore()
        ConfirmationTests.prepare(store)
        return store
    }

    @Test("A name that is not the present one is refused with both names, and nothing is changed", arguments: mismatches)
    fileprivate func mismatch(_ refusal: Refusal) async {
        let store = stocked()
        let result = await call(refusal.tool, refusal.arguments, store: store)
        #expect(result.isError && result.failure == refusal.failure, "\(result.text)")
        #expect(result.text.contains("'Other'") && result.text.contains("'\(refusal.present)'"), "\(result.text)")
        #expect(store.sent.isEmpty && store.deleted.isEmpty && store.deletedObjects.isEmpty && store.moved.isEmpty)
        #expect(store.written.isEmpty && store.created.isEmpty)
        #expect(!result.objects.isEmpty, "the refusal names what it was about")
    }

    @Test("A name differing only in letter case and surrounding spaces is the same name, and a different one is not")
    func sameNameIgnoringCaseAndSpaces() async {
        let store = stocked()
        let same = await call(
            ToolCatalog.deleteName,
            ["ids": [Self.first], "expected_names": ["  INVOICE FOR JULY \n"], "confirm": true], store: store)
        #expect(!same.isError && store.deleted.count == 1)
        let accent = await call(
            ToolCatalog.deleteName,
            ["ids": [Self.second], "expected_names": ["Lunch on Fríday?"], "confirm": true], store: store)
        #expect(accent.isError && store.deleted.count == 1)
    }

    @Test("Each message whose subject differs is listed with its position, and none of the others is touched either")
    func mismatchesAreListed() async {
        let store = stocked()
        let result = await call(
            ToolCatalog.moveName,
            [
                "ids": [Self.first, Self.second], "expected_names": ["Invoice for July", "Dinner"], "to_account": "Work",
                "to_mailbox": "INBOX",
            ], store: store)
        #expect(result.failure == "ToolError.namesMismatch")
        #expect(result.text.contains("1 of the 2 messages are not called what expected_names says"))
        #expect(result.text.contains("2. expected 'Dinner', present 'Lunch on Friday?'"))
        #expect(!result.text.contains("1. expected"))
        #expect(store.moved.isEmpty)
        #expect(result.objects.count == 2)
    }

    @Test("A message that is gone is reported as not found with the name the caller gave, and the others still go")
    func goneMessage() async {
        let store = stocked()
        let gone = EmailID(account: "Personal", mailbox: "INBOX", messageID: 55)
        let result = await call(
            ToolCatalog.deleteName,
            ["ids": [.string(gone.encoded), Self.first], "expected_names": ["Vanished", "Invoice for July"], "confirm": true],
            store: store)
        #expect(!result.isError && result.text.hasPrefix("Deleted 1 message of 2."))
        #expect(result.text.contains("'Vanished' (id=Personal/INBOX/55)"))
        #expect(result.objects.map(\.identifier) == ["Personal/INBOX/101"])
    }

    @Test("Sending takes the recipients as Mail holds them, a name where there is one and the address otherwise, never the addresses of named people")
    func recipientsAreNamed() async {
        let draft = OutgoingMessage(
            id: 7001, sender: "tester@example.invalid", subject: "Figures", visible: false,
            to: ["Ana Example <ana@example.invalid>", "ben@example.invalid"], cc: ["\"Carla Example\" <carla@example.invalid>"], bcc: [],
            content: "Invented body.")
        #expect(Format.recipientNames(draft) == "Ana Example, ben@example.invalid, Carla Example")
        let store = FakeMailStore(outgoing: [draft])
        let withAddresses = await call(
            ToolCatalog.sendName,
            ["id": 7001, "expected_name": "Ana Example <ana@example.invalid>, ben@example.invalid, Carla Example", "confirm": true],
            store: store)
        #expect(withAddresses.failure == "ToolError.nameMismatch" && store.sent.isEmpty)
        let sent = await call(
            ToolCatalog.sendName,
            ["id": 7001, "expected_name": "ana example, BEN@example.invalid, carla example", "confirm": true], store: store)
        #expect(!sent.isError && store.sent == [7001])
        #expect(sent.objects.map(\.name) == ["Figures → Ana Example, ben@example.invalid, Carla Example"])
        let shown = await call(ToolCatalog.getOutgoingName, ["id": 9002], store: FakeMailStore())
        #expect(shown.text.contains("recipients a@example.invalid, b@example.invalid, c@example.invalid, d@example.invalid"))
    }

    @Test("Marking messages as Junk moves them, so it needs their subjects and confirm=true, and marking them read needs neither")
    func junkNeedsNamesAndConfirmation() async {
        let store = stocked()
        let noNames = await call(ToolCatalog.updateMessageName, ["ids": [Self.first], "junk_mail_status": true, "confirm": true], store: store)
        #expect(noNames.failure == "ToolError.junkNeedsNames")
        let noConfirm = await call(
            ToolCatalog.updateMessageName, ["ids": [Self.first], "expected_names": ["Invoice for July"], "junk_mail_status": true],
            store: store)
        #expect(noConfirm.failure == "ToolError.confirmationRequired")
        #expect(store.written.isEmpty)
        let notJunk = await call(
            ToolCatalog.updateMessageName, ["ids": [Self.first], "junk_mail_status": false, "read_status": false], store: store)
        #expect(!notJunk.isError && notJunk.text.contains("Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15"))
        #expect(notJunk.text.contains("Set: junk mail status = no, read status = no."))
        let checked = await call(
            ToolCatalog.updateMessageName,
            ["ids": [Self.first], "expected_names": ["Wrong"], "read_status": true], store: store)
        #expect(checked.failure == "ToolError.namesMismatch")
    }

    @Test("Moving to a mailbox that discards, by its name or by the names Mail gives its own, needs confirm=true, and any other does not")
    func discardingDestinations() async {
        for destination in ["Trash", "Junk", "Deleted Messages", "Papelera", "Corbeille Locale", "rebut local"] {
            let store = stocked()
            let arguments: [String: Value] = [
                "ids": [Self.first], "expected_names": ["Invoice for July"], "to_account": "Personal", "to_mailbox": .string(destination),
            ]
            let refused = await call(ToolCatalog.moveName, arguments, store: store)
            #expect(refused.failure == "ToolError.confirmationRequired" && store.moved.isEmpty, "\(destination)")
            let confirmed = await call(ToolCatalog.moveName, arguments.merging(["confirm": true]) { $1 }, store: store)
            #expect(!confirmed.isError && store.moved.count == 1, "\(destination)")
        }
        let store = stocked()
        let ordinary = await call(
            ToolCatalog.moveName,
            ["ids": [Self.first], "expected_names": ["Invoice for July"], "to_account": "Personal", "to_mailbox": "Receipts"], store: store)
        #expect(!ordinary.isError && store.moved.count == 1)
    }

    @Test("Turning on a setting that sends a copy of every message needs confirm=true, and turning it off does not")
    func copiesToMyself() async {
        for setting in ["always_bcc_myself", "always_cc_myself"] {
            let store = FakeMailStore()
            let refused = await call(ToolCatalog.updateApplicationName, [setting: true], store: store)
            #expect(refused.failure == "ToolError.confirmationRequired" && refused.text.contains(setting), "\(setting)")
            #expect(store.written.isEmpty && store.mailRequests == 0)
            let confirmed = await call(ToolCatalog.updateApplicationName, [setting: true, "confirm": true], store: store)
            #expect(!confirmed.isError && !store.written.isEmpty, "\(setting)")
            let off = await call(ToolCatalog.updateApplicationName, [setting: false], store: store)
            #expect(!off.isError)
        }
    }

    @Test("A result names every object it touched beside its identifier, and a failure about nothing touched none")
    func objects() async {
        let store = stocked()
        let search = await call(ToolCatalog.searchName, ["account": "Personal", "mailbox": "INBOX"], store: store)
        #expect(search.objects.map(\.name) == [
            "Lunch on Friday? — Aurora, 07 Aug 2026, 13:00", "Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15",
        ])
        #expect(search.objects.map(\.identifier) == ["Personal/INBOX/102", "Personal/INBOX/101"])
        let message = await call(ToolCatalog.getName, ["id": Self.second], store: store)
        #expect(message.objects == [TouchedObject(name: "Lunch on Friday? — Aurora, 07 Aug 2026, 13:00", identifier: "Personal/INBOX/102")])
        let accounts = await call(ToolCatalog.accountsName, store: store)
        #expect(accounts.objects.map(\.name) == ["Personal", "Work"])
        let mailboxes = await call(ToolCatalog.mailboxesName, ["account": "Personal"], store: store)
        #expect(mailboxes.objects.map(\.name) == ["Personal / INBOX", "Personal / Sent"])
        let outgoing = await call(ToolCatalog.listOutgoingName, store: store)
        #expect(outgoing.objects.map(\.identifier) == ["9001", "9002"])
        #expect(outgoing.objects.map(\.name) == ["Invented draft → friend@example.invalid", "Another draft → a@example.invalid, b@example.invalid, c@example.invalid, d@example.invalid"])
        let rules = await call(ToolCatalog.getRuleName, ["rule": "R"], store: store)
        #expect(rules.objects == [TouchedObject(name: "R")])
        let status = await call(ToolCatalog.statusName, store: store)
        #expect(status.objects.isEmpty && !status.isError)
        let failed = await call(ToolCatalog.getName, ["id": .string(EmailID(account: "Personal", mailbox: "INBOX", messageID: 5).encoded)], store: store)
        #expect(failed.isError && failed.objects.isEmpty && failed.failure == "ToolError.notFound")
    }

    @Test("A row Mail will not read is left out and counted, and the notice says why before the data")
    func unreadableRows() async {
        let store = FakeMailStore()
        store.unreadableIDs = [102]
        let search = await call(ToolCatalog.searchName, ["account": "Personal", "mailbox": "INBOX"], store: store)
        #expect(!search.isError && search.objects.count == 1)
        #expect(search.text.hasPrefix("1 of the messages in this range could not be read (subject (error -10000)) and are not shown."))
        store.unreadableOutgoing = 1
        let outgoing = await call(ToolCatalog.listOutgoingName, store: store)
        #expect(outgoing.text.hasPrefix("1 of the outgoing messages in this range could not be read"))
    }

    @Test("A batch that stops part-way names the messages it had handled, and the rest were not touched")
    func batchStoppedNamesWhatWasDone() async {
        let store = stocked()
        store.stopsAfter = 1
        for (tool, extra) in [
            (ToolCatalog.deleteName, ["confirm": true] as [String: Value]),
            (ToolCatalog.moveName, ["to_account": "Work", "to_mailbox": "INBOX"]),
            (ToolCatalog.duplicateName, ["to_account": "Work", "to_mailbox": "INBOX"]),
        ] {
            var arguments: [String: Value] = ["ids": [Self.first, Self.second]]
            if tool != ToolCatalog.duplicateName { arguments["expected_names"] = ["Invoice for July", "Lunch on Friday?"] }
            let result = await call(tool, arguments.merging(extra) { $1 }, store: store)
            #expect(result.failure == "ToolError.batchStopped", "\(tool)")
            #expect(result.text.contains("after 1 of 2 messages: Invented failure."), "\(tool): \(result.text)")
            #expect(result.text.contains("Done: Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15."), "\(tool): \(result.text)")
            #expect(!result.text.contains("Done: Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15; Lunch"), "\(tool)")
            #expect(result.objects.count == 2, "\(tool)")
        }
    }

    @Test("A mailto URL is named by its recipient and subject, and the receipt says what window Mail was asked to open")
    func mailtoIsNamed() async {
        let store = FakeMailStore()
        let result = await call(ToolCatalog.mailtoName, ["url": "mailto:ana@example.invalid?subject=Dinner%20plans"], store: store)
        #expect(!result.isError && result.objects == [TouchedObject(name: "Dinner plans")])
        #expect(result.text == "Mail was asked to open a new message window to ana@example.invalid with the subject 'Dinner plans'. Nothing was sent.")
        let bare = await call(ToolCatalog.mailtoName, ["url": "mailto:"], store: store)
        #expect(bare.text == "Mail was asked to open a new message window. Nothing was sent." && bare.objects == [TouchedObject(name: "New message")])
    }

    @Test("A person is named by display name and by address only where Mail holds no name")
    func people() {
        #expect(Names.person("Aurora <aurora@madeup.invalid>") == "Aurora")
        #expect(Names.person("\"Doe, Jane\" <jane@example.invalid>") == "Doe, Jane")
        #expect(Names.person("<only@example.invalid>") == "only@example.invalid")
        #expect(Names.person("  plain@example.invalid ") == "plain@example.invalid")
        #expect(Names.people(["A <a@example.invalid>", "b@example.invalid"]) == "A, b@example.invalid")
    }

    private func logged(_ name: String, _ arguments: [String: Value], store: FakeMailStore) async -> [String] {
        let lines = Mutex<[String]>([])
        let handler = MailMCPServer.handler(
            tools: MailTools(store: store, calendar: Fixtures.calendar, access: AccessFolders(alsoReadable: [])),
            log: { line in lines.withLock { $0.append(line) } })
        let message: Value = [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [:]], "name": .string(name), "arguments": .object(arguments)],
        ]
        _ = await handler.respond(to: String(decoding: (try? JSONEncoder().encode(message)) ?? Data(), as: UTF8.self))
        return lines.withLock { $0 }
    }

    @Test("The call log holds the subject and the name of a person, never their address beside a name, a body or a password")
    func logHoldsNamesOnly() async throws {
        let store = stocked()
        let moved = await logged(
            ToolCatalog.moveName,
            ["ids": [Self.second], "expected_names": ["Lunch on Friday?"], "to_account": "Work", "to_mailbox": "INBOX"], store: store)
        #expect(moved.count == 1)
        let line = try #require(moved.first)
        #expect(line.contains("Lunch on Friday? — Aurora") && line.contains("Personal/INBOX/102"))
        #expect(!line.contains("aurora@madeup.invalid") && !line.contains("Invented body text."))
        #expect(line.contains("\"effect\":\"update\"") && line.contains("\"object\":\"message\""))

        let deleted = await logged(
            ToolCatalog.deleteName, ["ids": [Self.second], "expected_names": ["Lunch on Friday?"], "confirm": true], store: store)
        #expect(deleted.count == 2)
        #expect(deleted[0].contains("\"phase\":\"begin\"") && deleted[0].contains("Lunch on Friday?"))
        #expect(deleted[1].contains("\"phase\":\"end\"") && deleted[1].contains("\"outcome\":\"done\""))

        let refused = await logged(
            ToolCatalog.deleteName, ["ids": [Self.first], "expected_names": ["Other"], "confirm": true], store: store)
        #expect(refused.count == 2 && refused[1].contains("\"outcome\":\"failed\"") && refused[1].contains("ToolError.namesMismatch"))
        #expect(refused[1].contains("Invoice for July"))

        let read = await logged(ToolCatalog.getName, ["id": Self.first], store: store)
        #expect(read.count == 1 && !read[0].contains("Long body"))
    }
}
