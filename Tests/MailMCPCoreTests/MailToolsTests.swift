import Foundation
import Testing

@testable import MailMCPCore

@Suite("Tool dispatch")
struct MailToolsTests {

    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
            #expect(tool.name.hasPrefix("mail_"))
        }
    }

    @Test("Commands the dictionary deprecates as no-ops are not exposed")
    func deprecatedCommandsAreAbsent() {
        for tool in ToolCatalog.all() {
            #expect(!tool.name.contains("bounce"), "\(tool.name)")
            for argument in properties(of: tool).keys {
                for hidden in ["html_content", "vcard_path", "ldap"] {
                    #expect(!argument.contains(hidden), "\(tool.name).\(argument)")
                }
            }
        }
    }

    @Test("The password of an account appears nowhere in the source, the schemas or any result")
    func passwordIsNeverExposed() async throws {
        let sources = root.appendingPathComponent("Sources")
        let walker = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var inspected = 0
        for case let file as URL in walker.allObjects where ["swift", "m", "h"].contains(file.pathExtension) {
            let text = try String(contentsOf: file, encoding: .utf8)
            let withoutScheme = text.replacingOccurrences(of: "(\"password\", \"axct\")", with: "")
            #expect(!withoutScheme.lowercased().contains("password"), "\(file.lastPathComponent) mentions a password")
            #expect(!withoutScheme.contains("macp"), "\(file.lastPathComponent) holds the code of a password property")
            inspected += 1
        }
        #expect(inspected > 10)

        for tool in ToolCatalog.all() {
            #expect(!properties(of: tool).keys.contains { $0.lowercased().contains("password") }, "\(tool.name)")
        }
        let everySpec =
            Properties.application + Properties.everyAccountProperty + Properties.smtpServer + Properties.mailbox
            + Properties.rule + Properties.signature + Properties.messageViewer
        for property in everySpec {
            #expect(!property.name.contains("password") && property.code != "macp")
        }
        let store = FakeMailStore()
        for name in [ToolCatalog.accountsName, ToolCatalog.mailboxesName, ToolCatalog.getApplicationName, ToolCatalog.listSMTPServersName] {
            let result = await call(name, store: store)
            #expect(!result.text.lowercased().contains("password"), "\(name)")
        }
    }

    @Test("Annotations match what each tool does")
    func annotationsAreHonest() {
        let reads: Set = [
            ToolCatalog.statusName, ToolCatalog.getApplicationName, ToolCatalog.accountsName,
            ToolCatalog.mailboxesName, ToolCatalog.searchName, ToolCatalog.getName,
            ToolCatalog.listOutgoingName, ToolCatalog.getOutgoingName, ToolCatalog.getAccountName,
            ToolCatalog.listSMTPServersName, ToolCatalog.getMessageSourceName, ToolCatalog.listAttachmentsName,
            ToolCatalog.listSelectedName, ToolCatalog.listRulesName, ToolCatalog.getRuleName,
            ToolCatalog.listSignaturesName, ToolCatalog.getSignatureName, ToolCatalog.listViewersName,
        ]
        let destructive: Set = [
            ToolCatalog.deleteName, ToolCatalog.sendName, ToolCatalog.deleteMailboxName, ToolCatalog.deleteRuleName,
            ToolCatalog.deleteRuleConditionName, ToolCatalog.deleteSignatureName,
            ToolCatalog.moveName, ToolCatalog.updateMessageName, ToolCatalog.updateAccountName, ToolCatalog.createRuleName,
            ToolCatalog.updateRuleName,
        ]
        for tool in ToolCatalog.all() {
            #expect(tool.annotations.readOnlyHint == reads.contains(tool.name), "\(tool.name)")
            #expect(tool.annotations.destructiveHint == destructive.contains(tool.name), "\(tool.name)")
        }
        #expect(ToolCatalog.send.annotations.openWorldHint == true)
        for tool in ToolCatalog.all() {
            func walk(_ value: Value, path: String) {
                guard let node = value.objectValue else { return }
                if let declared = node["type"] {
                    #expect(declared.stringValue != nil, "\(path): type must not be a union")
                }
                for (key, child) in node["properties"]?.objectValue ?? [:] {
                    walk(child, path: "\(path).\(key)")
                }
                if let items = node["items"] { walk(items, path: "\(path)[]") }
            }
            walk(tool.inputSchema, path: tool.name)
        }
    }

    private func properties(of tool: Tool) -> [String: [String: Value]] {
        guard case .object(let schema) = tool.inputSchema,
            case .object(let properties)? = schema["properties"]
        else { return [:] }
        return properties.compactMapValues(\.objectValue)
    }

    @Test("A message id round-trips, including awkward mailbox names")
    func identifierRoundTrips() {
        for id in [
            EmailID(account: "Personal", mailbox: "INBOX", messageID: 1),
            EmailID(account: "A/B:C", mailbox: "Archive/2026/Q3 — räksmörgås", messageID: 99_999),
        ] {
            #expect(EmailID.decode(id.encoded) == id)
        }
        #expect(EmailID.decode("not an id") == nil)
    }

    @Test("A message id is readable text, account then mailbox then Mail's number, and a name holding the separator stays unambiguous")
    func identifierIsReadable() {
        #expect(EmailID(account: "Personal", mailbox: "INBOX", messageID: 101).encoded == "Personal/INBOX/101")
        let awkward = EmailID(account: "A/B", mailbox: "100% /2026", messageID: 7)
        #expect(awkward.encoded == "A%2FB/100%25 %2F2026/7")
        #expect(EmailID.decode("A%2FB/100%25 %2F2026/7") == awkward)
        let lookalike = EmailID(account: "Work", mailbox: "INBOX/12", messageID: 3)
        #expect(lookalike.encoded == "Work/INBOX%2F12/3" && EmailID.decode(lookalike.encoded) == lookalike)
        for refused in [
            "", "Personal/INBOX", "Personal/INBOX/", "Personal/INBOX/0", "Personal/INBOX/-1", "Personal/INBOX/1/2",
            "/INBOX/1", "Personal//1", "Personal/INBOX/x", "Personal/IN%BOX/1", "Personal/IN%2/1", "Personal/INBOX/١٢",
        ] {
            #expect(EmailID.decode(refused) == nil, "\(refused)")
        }
    }

    @Test("Mail not running is reported, not treated as an empty mailbox")
    func notRunningIsExplained() async {
        for name in ToolCatalog.all().map(\.name) where name != ToolCatalog.statusName {
            let store = FakeMailStore(state: .notRunning)
            let result = await call(name, [:], store: store)
            #expect(result.isError, "\(name)")
            #expect(result.text.contains("Mail is not running"), "\(name)")
            #expect(store.mailRequests == 0, "\(name)")
        }
    }

    @Test("mail_status reports while everything else is refusing, and reads no mail")
    func statusWorksWhileDenied() async {
        let store = FakeMailStore(state: .automationDenied)
        let result = await call(ToolCatalog.statusName, store: store)
        #expect(!result.isError)
        #expect(result.text.contains("DENIED"))
        #expect(result.text.contains("Privacy & Security → Automation"))
        #expect(store.mailRequests == 0)
    }

    @Test("A pending consent lets the call through so the dialog can appear")
    func pendingConsentDoesNotBlock() {
        #expect(MailAvailability.consentNotGranted.blocksCalls == false)
        #expect(MailAvailability.ready.blocksCalls == false)
        for state in [MailAvailability.notInstalled, .notRunning, .automationDenied] {
            #expect(state.blocksCalls, "\(state)")
        }
    }

    @Test("An unknown tool and an unknown argument are refused before Mail is asked")
    func unknownsAreRefused() async {
        let store = FakeMailStore()
        let unknown = await call("mail_empty_trash", store: store)
        #expect(unknown.isError && unknown.text == "'mail_empty_trash' is not a tool of this server.")
        let stray = await call(ToolCatalog.searchName, ["mailbx": "INBOX"], store: store)
        #expect(
            stray.text
                == "'mailbx' is not an argument of mail_search. It takes: account, from_date, limit, mailbox, offset, read_status, sender, subject, to_date.")
        let status = await call(ToolCatalog.statusName, ["verbose": true], store: store)
        #expect(status.text == "'verbose' is not an argument of mail_status. It takes no arguments.")
        let send = await call(ToolCatalog.sendName, ["id": 9001, "confirm": true, "attachments": ["a"]], store: store)
        #expect(send.text.hasPrefix("'attachments' is not an argument of mail_send."))
        #expect(store.mailRequests == 0 && store.sent.isEmpty)
    }

    @Test("The application's properties are listed with the read-only ones marked")
    func applicationIsRead() async {
        let result = await call(ToolCatalog.getApplicationName)
        #expect(!result.isError)
        #expect(result.text.contains("fetch interval"))
        #expect(result.text.contains("application version (read only)"))
        #expect(result.text.contains("inbox (read only)"))
        #expect(result.text.contains("trash mailbox (read only)") && result.text.contains("(none)"))
    }

    @Test("Application properties are changed, read back, and reported")
    func applicationIsUpdated() async {
        let store = FakeMailStore()
        let result = await call(
            ToolCatalog.updateApplicationName,
            ["always_bcc_myself": true, "confirm": true, "fetch_interval": 15, "message_font": "Avenir", "message_font_size": 14.5],
            store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Changed. Mail now holds:"))
        #expect(store.applicationState["always bcc myself"] == .boolean(true))
        #expect(store.applicationState["fetch interval"] == .integer(15))
        #expect(store.applicationState["message font"] == .text("Avenir"))
        #expect(store.applicationState["message font size"] == .real(14.5))
        #expect(!result.text.contains("primary email"))
    }

    @Test("A read-only property is not an argument, and an empty change is refused")
    func applicationRefusals() async {
        let store = FakeMailStore()
        let readOnly = await call(ToolCatalog.updateApplicationName, ["primary_email": "a@example.invalid"], store: store)
        #expect(readOnly.isError && readOnly.text.contains("is not an argument of mail_update_application"))
        let empty = await call(ToolCatalog.updateApplicationName, store: store)
        #expect(empty.isError && empty.text.contains("was given nothing to change"))
        let wrong = await call(ToolCatalog.updateApplicationName, ["fetch_interval": "often"], store: store)
        #expect(wrong.isError && wrong.text.contains("a whole number was expected"))
        #expect(store.applicationState == Fixtures.application)
    }

    @Test("A value outside its range is moved and said so; a write Mail does not keep is reported")
    func applicationRangeAndVerification() async {
        let store = FakeMailStore()
        let moved = await call(ToolCatalog.updateApplicationName, ["fetch_interval": -5, "message_font_size": 0.1], store: store)
        #expect(moved.text.hasPrefix("fetch_interval=-5 is outside -1–2147483647; -1 was used.\nmessage_font_size=0.1 is outside 1.0–1000.0; 1.0 was used."))
        store.keepsWrites = false
        let lost = await call(ToolCatalog.updateApplicationName, ["always_cc_myself": true, "confirm": true], store: store)
        #expect(lost.isError && lost.text.contains("always cc myself"))
        #expect(lost.text.contains("was not kept"))
    }

    @Test("Mailboxes are listed with unread counts, for one account or all")
    func mailboxesAreListed() async {
        let all = await call(ToolCatalog.mailboxesName)
        #expect(all.text.hasPrefix("3 mailboxes in 2 accounts"))
        #expect(all.text.contains("Personal\n    INBOX  2 unread\n    Sent\nWork\n    INBOX"))
        let work = await call(ToolCatalog.mailboxesName, ["account": "Work"])
        #expect(work.text.hasPrefix("1 mailbox in 1 account"))
        #expect(!work.text.contains("Personal"))
        let missing = await call(ToolCatalog.mailboxesName, ["account": "Nowhere"])
        #expect(missing.isError && missing.text.contains("No account named 'Nowhere'"))
    }

    @Test("Search needs an account and a mailbox, and lists newest first with unread marked")
    func searchListsNewestFirst() async {
        let needs = await call(ToolCatalog.searchName)
        #expect(needs.isError && needs.text == "Missing required argument 'account'.")
        let result = await call(ToolCatalog.searchName, ["account": "Personal", "mailbox": "INBOX"])
        #expect(!result.isError)
        #expect(result.text.contains("2 messages · in INBOX · account Personal"))
        #expect(result.text.contains("Newest first"))
        let lunch = result.text.range(of: "Lunch on Friday?")!.lowerBound
        let invoice = result.text.range(of: "Invoice for July")!.lowerBound
        #expect(lunch < invoice)
        #expect(result.text.contains("•  07 Aug 2026, 13:00"))
        #expect(!result.text.contains("Quarterly review agenda"))
    }

    @Test("Subject, sender and read status narrow the search, and the scope is echoed")
    func searchFilters() async {
        let base: [String: Value] = ["account": "Personal", "mailbox": "INBOX"]
        let subject = await call(ToolCatalog.searchName, base.merging(["subject": "invoice"]) { $1 })
        #expect(subject.text.contains("subject 'invoice'") && subject.text.contains("Invoice for July"))
        #expect(!subject.text.contains("Lunch"))
        let sender = await call(ToolCatalog.searchName, base.merging(["sender": "aurora"]) { $1 })
        #expect(sender.text.contains("Lunch") && !sender.text.contains("Invoice"))
        let body = await call(ToolCatalog.searchName, base.merging(["subject": "Invented body"]) { $1 })
        #expect(body.text.hasPrefix("No messages match"))
        let read = await call(ToolCatalog.searchName, base.merging(["read_status": true]) { $1 })
        #expect(read.text.hasPrefix("No messages match") && read.text.contains("read only"))
        let unread = await call(ToolCatalog.searchName, base.merging(["read_status": false]) { $1 })
        #expect(unread.text.contains("unread only") && unread.text.contains("2 messages"))
    }

    @Test("An account or mailbox that does not exist is an error naming it")
    func searchUnknownMailbox() async {
        let account = await call(ToolCatalog.searchName, ["account": "Nowhere", "mailbox": "INBOX"])
        #expect(account.isError && account.text.contains("No account named 'Nowhere'"))
        let mailbox = await call(ToolCatalog.searchName, ["account": "Personal", "mailbox": "Inbx"])
        #expect(mailbox.isError && mailbox.text.contains("No mailbox 'Inbx' in account 'Personal'"))
    }

    @Test("A message is read whole, and an id that no longer resolves says why")
    func getMessage() async {
        let message = Fixtures.messages[1]
        let read = await call(ToolCatalog.getName, ["id": .string(message.id.encoded)])
        #expect(read.text.contains("Lunch on Friday?") && read.text.contains("aurora@madeup.invalid"))
        let gone = await call(
            ToolCatalog.getName, ["id": .string(EmailID(account: "Personal", mailbox: "INBOX", messageID: 5).encoded)])
        #expect(gone.isError && gone.text.contains("Run mail_search again"))
        let typed = await call(ToolCatalog.getName, ["id": "101"])
        #expect(typed.isError && typed.text.contains("is not a message id from this server"))
    }

    private func ids(_ messages: [MessageDetail]) -> Value { .array(messages.map { .string($0.id.encoded) }) }

    @Test("Messages are moved and copied to a named mailbox, each is named, and the report says the ids are stale")
    func moveAndDuplicate() async {
        let store = FakeMailStore()
        let missing = EmailID(account: "Personal", mailbox: "INBOX", messageID: 5)
        let both = Array(Fixtures.messages.prefix(2))
        let arguments: [String: Value] = [
            "ids": .array(both.map { .string($0.id.encoded) } + [.string(missing.encoded)]),
            "expected_names": ["Invoice for July", "lunch on friday?", "Gone one"],
            "to_account": "Work", "to_mailbox": "INBOX",
        ]
        let moved = await call(ToolCatalog.moveName, arguments, store: store)
        #expect(!moved.isError, "\(moved.text)")
        #expect(moved.text.hasPrefix("Moved 2 messages of 3 to Work / INBOX."))
        #expect(moved.text.contains("Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15"))
        #expect(moved.text.contains("Lunch on Friday? — Aurora, 07 Aug 2026, 13:00"))
        #expect(moved.text.contains("'Gone one' (id=\(missing.encoded))"))
        #expect(moved.text.contains("Read back from Mail: the source mailboxes hold 2 fewer messages and the destination mailbox holds 2 more messages."))
        #expect(moved.text.contains("The ids of the moved messages no longer resolve"))
        #expect(moved.objects.map(\.name) == [
            "Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15", "Lunch on Friday? — Aurora, 07 Aug 2026, 13:00",
        ])
        #expect(moved.objects.map(\.identifier) == ["Personal/INBOX/101", "Personal/INBOX/102"])
        #expect(store.moved.count == 1 && store.moved[0].ids.count == 3 && store.moved[0].account == "Work")

        var copyArguments = arguments
        copyArguments["expected_names"] = nil
        let copied = await call(ToolCatalog.duplicateName, copyArguments, store: store)
        #expect(copied.text.hasPrefix("Copied 2 messages of 3 to Work / INBOX."))
        #expect(copied.text.contains("the destination mailbox holds 2 more messages"))
        #expect(!copied.text.contains("The ids of the"))
        #expect(store.duplicated.count == 1)
    }

    @Test("What was not seen settle is not claimed: a read-back that disagrees or cannot be read says so")
    func readBackIsNotClaimed() async {
        let store = FakeMailStore()
        let arguments: [String: Value] = [
            "ids": [.string(Fixtures.messages[0].id.encoded)], "expected_names": ["Invoice for July"], "to_account": "Work",
            "to_mailbox": "INBOX",
        ]
        store.readBack = { _ in ReadBack(settled: false, removedFromSource: 0, addedToDestination: 0) }
        let late = await call(ToolCatalog.moveName, arguments, store: store)
        #expect(late.text.contains("not as expected after \(Configuration.settleLimit.components.seconds) seconds"))
        #expect(late.text.contains("where 1 were expected"))
        store.readBack = { _ in nil }
        let unread = await call(ToolCatalog.moveName, arguments, store: store)
        #expect(unread.text.contains("Not read back: Mail accepted the commands"))
        #expect(!unread.text.contains("Read back from Mail"))
    }

    @Test("Move and duplicate refuse a missing destination, a bad id and too many ids before Mail is asked")
    func moveRefusals() async {
        let store = FakeMailStore()
        let noDestination = await call(
            ToolCatalog.moveName, ["ids": ids(Fixtures.messages), "expected_names": ["a", "b", "c"]], store: store)
        #expect(noDestination.isError && noDestination.text == "Missing required argument 'to_account'.")
        let empty = await call(
            ToolCatalog.moveName, ["ids": [], "expected_names": [], "to_account": "Work", "to_mailbox": "INBOX"], store: store)
        #expect(empty.isError && empty.text == "Missing required argument 'ids'.")
        let bad = await call(
            ToolCatalog.moveName, ["ids": ["101"], "expected_names": ["a"], "to_account": "Work", "to_mailbox": "INBOX"], store: store)
        #expect(bad.isError && bad.text.contains("is not a message id"))
        let many = (0..<(Configuration.messageBatchLimit + 1)).map {
            Value.string(EmailID(account: "Personal", mailbox: "INBOX", messageID: $0 + 1).encoded)
        }
        let tooMany = await call(
            ToolCatalog.moveName, ["ids": .array(many), "expected_names": ["a"], "to_account": "Work", "to_mailbox": "INBOX"], store: store)
        #expect(tooMany.isError && tooMany.text.contains("\(many.count) ids were given and one call takes at most \(Configuration.messageBatchLimit)"))
        let noNames = await call(
            ToolCatalog.moveName, ["ids": ids(Fixtures.messages), "to_account": "Work", "to_mailbox": "INBOX"], store: store)
        #expect(noNames.isError && noNames.text == "Missing required argument 'expected_names'.")
        let fewNames = await call(
            ToolCatalog.moveName, ["ids": ids(Fixtures.messages), "expected_names": ["one"], "to_account": "Work", "to_mailbox": "INBOX"],
            store: store)
        #expect(fewNames.failure == "ToolError.expectedNamesCount" && fewNames.text.contains("3 ids were given with 1 expected_names"))
        #expect(store.moved.isEmpty && store.mailRequests == 0)
    }

    @Test("Delete without confirm=true deletes nothing; with it, it deletes, names what it deleted and says the ids are stale")
    func deleteNeedsConfirmation() async {
        let store = FakeMailStore()
        let arguments: [String: Value] = ["ids": ids([Fixtures.messages[0]]), "expected_names": ["Invoice for July"]]
        let refused = await call(ToolCatalog.deleteName, arguments, store: store)
        #expect(refused.isError && refused.text.hasPrefix("mail_delete_messages requires confirm=true."))
        let falsy = await call(ToolCatalog.deleteName, arguments.merging(["confirm": false]) { $1 }, store: store)
        #expect(falsy.isError)
        #expect(store.deleted.isEmpty)
        let done = await call(ToolCatalog.deleteName, arguments.merging(["confirm": true]) { $1 }, store: store)
        #expect(!done.isError && done.text.hasPrefix("Deleted 1 message of 1."))
        #expect(done.text.contains("Invoice for July — billing@fictitious.invalid, 03 Aug 2026, 09:15"))
        #expect(done.text.contains("the source mailboxes hold 1 fewer messages"))
        #expect(store.deleted.count == 1)
    }

    @Test("Outgoing messages are listed and read")
    func outgoingRead() async {
        let list = await call(ToolCatalog.listOutgoingName)
        #expect(list.text.contains("2 outgoing messages"))
        #expect(list.text.contains("id=9001  hidden"))
        #expect(list.text.contains("id=9002  visible"))
        #expect(list.text.contains("to:2 cc:1 bcc:1"))
        let one = await call(ToolCatalog.getOutgoingName, ["id": 9002])
        #expect(one.text.contains("bcc") && one.text.contains("d@example.invalid"))
        #expect(one.text.contains("Another draft") && one.text.contains("Second invented draft."))
        let missing = await call(ToolCatalog.getOutgoingName, ["id": 1])
        #expect(missing.isError && missing.text.hasPrefix("Mail holds no outgoing message with id 1."))
        let negative = await call(ToolCatalog.getOutgoingName, ["id": -1])
        #expect(negative.isError && negative.text.contains("from 0 to"))
    }

    @Test("An outgoing message is created without being sent, with every address checked first")
    func outgoingCreate() async {
        let store = FakeMailStore()
        let result = await call(
            ToolCatalog.createOutgoingName,
            [
                "subject": "Hello", "content": "Text", "to_recipients": ["someone@example.invalid"],
                "bcc_recipients": ["hidden@example.invalid"], "sender": "TESTER@example.invalid", "save": true,
            ], store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Created. Nothing was sent."))
        #expect(store.sent.isEmpty && store.drafts.count == 1)
        #expect(store.drafts[0].from == "tester@example.invalid" && store.saved == [9101])
        #expect(!store.drafts[0].visible)

        let bad = await call(
            ToolCatalog.createOutgoingName,
            ["subject": "Hello", "content": "Text", "to_recipients": ["not an address"]], store: store)
        #expect(bad.isError && bad.text.contains("does not look like an email address"))
        let unknown = await call(
            ToolCatalog.createOutgoingName,
            ["subject": "Hello", "content": "Text", "sender": "who@example.invalid"], store: store)
        #expect(unknown.isError && unknown.text.contains("is not one of this Mail installation's own addresses"))
        #expect(store.drafts.count == 1)
    }

    @Test("An outgoing message is changed: recipients are added and content joins as asked")
    func outgoingUpdate() async {
        let store = FakeMailStore()
        let append = await call(
            ToolCatalog.updateOutgoingName,
            ["id": 9001, "content": " More.", "content_mode": "append", "to_recipients": ["new@example.invalid"]],
            store: store)
        #expect(!append.isError && append.text.hasPrefix("Changed. Nothing was sent."))
        #expect(store.outgoing[0].content == "Invented draft text. More.")
        #expect(store.outgoing[0].to == ["friend@example.invalid", "new@example.invalid"])
        let prepend = await call(
            ToolCatalog.updateOutgoingName, ["id": 9001, "content": "Intro. ", "content_mode": "prepend"], store: store)
        #expect(!prepend.isError && store.outgoing[0].content == "Intro. Invented draft text. More.")
        let replace = await call(
            ToolCatalog.updateOutgoingName, ["id": 9001, "content": "New.", "content_mode": "replace"], store: store)
        #expect(!replace.isError && store.outgoing[0].content == "New.")
    }

    @Test("An outgoing update refuses what is incomplete or unknown")
    func outgoingUpdateRefusals() async {
        let store = FakeMailStore()
        let nothing = await call(ToolCatalog.updateOutgoingName, ["id": 9001], store: store)
        #expect(nothing.isError && nothing.text.contains("was given nothing to change"))
        let noMode = await call(ToolCatalog.updateOutgoingName, ["id": 9001, "content": "x"], store: store)
        #expect(noMode.isError && noMode.text == "Missing required argument 'content_mode'.")
        let modeAlone = await call(ToolCatalog.updateOutgoingName, ["id": 9001, "content_mode": "append", "subject": "s"], store: store)
        #expect(modeAlone.isError && modeAlone.text.contains("it needs 'content'"))
        let badMode = await call(ToolCatalog.updateOutgoingName, ["id": 9001, "content": "x", "content_mode": "insert"], store: store)
        #expect(badMode.isError && badMode.text.contains("one of replace, prepend, append"))
        let gone = await call(ToolCatalog.updateOutgoingName, ["id": 1, "subject": "s"], store: store)
        #expect(gone.isError && gone.text.contains("no outgoing message with id 1"))
        #expect(store.updates.count == 1)
    }

    @Test("Reply, reply to all, forward and redirect make outgoing messages and send nothing")
    func compose() async {
        let store = FakeMailStore()
        let id = Value.string(Fixtures.messages[1].id.encoded)
        for (name, extra, expected) in [
            (ToolCatalog.replyName, [String: Value](), ComposeCommand.reply),
            (ToolCatalog.replyName, ["reply_to_all": true], .replyToAll),
            (ToolCatalog.forwardName, [:], .forward),
            (ToolCatalog.redirectName, ["opening_window": true], .redirect),
        ] {
            let result = await call(name, ["id": id].merging(extra) { $1 }, store: store)
            #expect(!result.isError, "\(name)")
            #expect(result.text.hasPrefix("Created from the message") && result.text.contains("Nothing was sent."), "\(name)")
            #expect(store.composed.last?.command == expected, "\(name)")
        }
        #expect(store.composed.last?.openingWindow == true && store.composed.first?.openingWindow == false)
        #expect(store.sent.isEmpty)
        let stray = await call(ToolCatalog.forwardName, ["id": id, "reply_to_all": true], store: store)
        #expect(stray.isError && stray.text.contains("is not an argument of mail_forward"))
        let gone = await call(
            ToolCatalog.replyName, ["id": .string(EmailID(account: "Personal", mailbox: "INBOX", messageID: 5).encoded)], store: store)
        #expect(gone.isError && gone.text.contains("Run mail_search again"))
    }

    @Test("Send without confirm=true delivers nothing")
    func sendRequiresConfirmation() async {
        let store = FakeMailStore()
        for arguments: [String: Value] in [["id": 9001, "expected_name": "friend@example.invalid"], ["id": 9001, "expected_name": "friend@example.invalid", "confirm": false]] {
            let result = await call(ToolCatalog.sendName, arguments, store: store)
            #expect(result.isError && result.text.hasPrefix("mail_send requires confirm=true."))
        }
        #expect(store.sent.isEmpty && store.outgoing.count == 2)
    }

    @Test("A confirmed send reports every address it went to, including bcc")
    func sendReceiptIsComplete() async {
        let store = FakeMailStore()
        let result = await call(ToolCatalog.sendName, ["id": 9002, "expected_name": "a@example.invalid, b@example.invalid, c@example.invalid, d@example.invalid", "confirm": true], store: store)
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.hasPrefix("Sent. This cannot be recalled."))
        #expect(result.text.contains("a@example.invalid, b@example.invalid"))
        #expect(result.text.contains("c@example.invalid") && result.text.contains("d@example.invalid"))
        #expect(result.text.contains("Another draft"))
        #expect(store.sent == [9002])
        let again = await call(ToolCatalog.sendName, ["id": 9002, "expected_name": "anyone", "confirm": true], store: store)
        #expect(again.isError && again.text.contains("no outgoing message with id 9002"))
        #expect(store.sent == [9002])
    }

    @Test("Mail is asked to check, synchronize, import and open a URL")
    func applicationCommands() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mail-import-\(UUID().uuidString)")
        let mailbox = folder.appendingPathComponent("Mail Export.mbox")
        try FileManager.default.createDirectory(at: mailbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloads = AccessFolders(downloads: folder, alsoReadable: [])
        let store = FakeMailStore()
        let all = await call(ToolCatalog.checkName, store: store)
        #expect(all.text.contains("every account"))
        let one = await call(ToolCatalog.checkName, ["account": "Work"], store: store)
        #expect(one.text.contains("account Work"))
        #expect(store.checks == [nil, "Work"])
        let sync = await call(ToolCatalog.synchronizeName, ["account": "Work"], store: store)
        #expect(!sync.isError && store.synchronized == ["Work"])
        let noAccount = await call(ToolCatalog.synchronizeName, store: store)
        #expect(noAccount.isError)
        let imported = await call(ToolCatalog.importName, ["path": .string(mailbox.path)], store: store, downloads: downloads)
        #expect(!imported.isError && store.imported == [mailbox.path])
        let relative = await call(ToolCatalog.importName, ["path": "export.mbox"], store: store, downloads: downloads)
        #expect(relative.isError && relative.text.contains("is not an absolute path"))
        let mailto = await call(ToolCatalog.mailtoName, ["url": "MAILTO:user@example.invalid?subject=Hi"], store: store)
        #expect(!mailto.isError && store.mailtos.count == 1)
        let web = await call(ToolCatalog.mailtoName, ["url": "https://example.invalid"], store: store)
        #expect(web.isError && web.text.contains("is not a mailto URL"))
        #expect(store.imported.count == 1 && store.mailtos.count == 1)
    }

    @Test("A write that Mail never answers says it may still have happened, and a send says it may have gone")
    func stuckWrites() async {
        let store = FakeMailStore()
        store.delay = .seconds(30)
        let send = await call(
            ToolCatalog.sendName, ["id": 9001, "expected_name": "friend@example.invalid", "confirm": true], store: store, timeout: .milliseconds(100))
        #expect(send.text.contains("IT IS NOT KNOWN WHETHER THE MESSAGE WAS SENT"))
        #expect(send.text.contains("Do not call mail_send again for this message."))
        let read = await call(
            ToolCatalog.getName, ["id": .string(Fixtures.messages[0].id.encoded)], store: store,
            timeout: .milliseconds(100))
        #expect(read.text.contains("Nothing was changed: this tool only reads."))
        #expect(read.text.contains("mail_status"))
    }

    @Test("An error from Mail after the send command says the message may have gone")
    func sendCommandErrorIsNotReportedAsUnsent() async {
        let store = FakeMailStore()
        store.sendError = ToolError.sendOutcomeUnknown(tool: ToolCatalog.sendName, detail: "Invented failure.")
        let result = await call(ToolCatalog.sendName, ["id": 9001, "expected_name": "friend@example.invalid", "confirm": true], store: store)
        #expect(result.text.hasPrefix("Mail answered mail_send's send command with an error: Invented failure."))
        #expect(result.text.contains("IT IS NOT KNOWN WHETHER THE MESSAGE WAS SENT"))
    }

    @Test("A send with no recipient is refused before Mail is asked to send it")
    func sendNeedsARecipient() async {
        let store = FakeMailStore(
            outgoing: [
                OutgoingMessage(
                    id: 1, sender: "tester@example.invalid", subject: "Empty", visible: false, to: [], cc: [], bcc: [],
                    content: "Text")
            ])
        let result = await call(ToolCatalog.sendName, ["id": 1, "expected_name": "anyone", "confirm": true], store: store)
        #expect(result.isError && result.text.contains("has no recipient"))
        #expect(store.sent.isEmpty)
    }

    @Test("Duplicate ids in one call count once, content keeps its whitespace and an empty content can replace")
    func duplicatesAndContent() async {
        let store = FakeMailStore()
        let id = Value.string(Fixtures.messages[0].id.encoded)
        let moved = await call(ToolCatalog.moveName, ["ids": [id, id], "expected_names": ["Invoice for July", "Invoice for July"], "to_account": "Work", "to_mailbox": "INBOX"], store: store)
        #expect(moved.text.hasPrefix("Moved 1 message of 1 to Work / INBOX."))
        let created = await call(ToolCatalog.createOutgoingName, ["subject": "s", "content": "Line\n"], store: store)
        #expect(!created.isError && store.drafts[0].body == "Line\n")
        let cleared = await call(
            ToolCatalog.updateOutgoingName, ["id": 9001, "content": "", "content_mode": "replace"], store: store)
        #expect(!cleared.isError && store.outgoing[0].content == "")
    }

    @Test("A batch that stopped part-way says how many were done")
    func batchStoppedMessage() {
        let message = ToolError.batchStopped(processed: 3, total: 10, detail: "Invented failure.").message
        #expect(message.hasPrefix("Mail answered with an error after 3 of 10 messages: Invented failure."))
        #expect(message.contains("search again before repeating anything"))
    }
}
