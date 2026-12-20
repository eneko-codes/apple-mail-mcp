import Foundation
import Testing

@testable import MailMCPCore

@Suite("Settings and objects")
struct ObjectToolsTests {

    private func folder() throws -> (AccessFolders, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mail-downloads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return (AccessFolders(downloads: url, alsoReadable: []), url)
    }

    private func run(
        _ name: String, _ arguments: [String: Value] = [:], store: FakeMailStore = FakeMailStore(),
        downloads: AccessFolders = AccessFolders()
    ) async -> ToolResult {
        let tools = MailTools(store: store, calendar: Fixtures.calendar, access: downloads)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        return ToolResult(text: result.text, isError: result.isError, failure: result.failure, objects: result.objects)
    }

    @Test("An account is read with the settings of its type, and a setting of another type is refused")
    func accounts() async {
        let store = FakeMailStore()
        store.objects[.account("Personal")] = [
            "account type": .choice("imap"), "name": .text("Personal"), "server name": .text("imap.example.invalid"),
            "port": .integer(993), "store drafts on server": .boolean(true),
        ]
        let read = await run(ToolCatalog.getAccountName, ["account": "Personal"], store: store)
        #expect(read.text.hasPrefix("Account Personal"))
        #expect(read.text.contains("server name") && read.text.contains("imap.example.invalid"))
        #expect(read.text.contains("store drafts on server"))
        let unconfirmed = await run(ToolCatalog.updateAccountName, ["account": "Personal", "port": 143], store: store)
        #expect(unconfirmed.isError && unconfirmed.text.contains("requires confirm=true when it changes the server"))
        #expect(store.objects[.account("Personal")]?["port"] == .integer(993))
        let outOfRange = await run(ToolCatalog.updateAccountName, ["account": "Personal", "port": 0, "confirm": true], store: store)
        #expect(outOfRange.isError && outOfRange.text.contains("a whole number from 1 to 65535"))
        #expect(store.objects[.account("Personal")]?["port"] == .integer(993))
        let changed = await run(ToolCatalog.updateAccountName, ["account": "Personal", "port": 143, "confirm": true, "store_drafts_on_server": false], store: store)
        #expect(!changed.isError && store.objects[.account("Personal")]?["port"] == .integer(143))
        let pop = await run(
            ToolCatalog.updateAccountName, ["account": "Personal", "delete_mail_on_server": true, "confirm": true], store: store)
        #expect(pop.isError && pop.text.contains("not a setting of an account of type imap"))
        let renamed = await run(
            ToolCatalog.renameAccountName, ["account": "Personal", "expected_name": "Personal", "name": "Home"], store: store)
        #expect(!renamed.isError && store.objects[.account("Home")] != nil)
        #expect(renamed.text.hasPrefix("Renamed the account Personal to Home."))
        let missing = await run(ToolCatalog.getAccountName, ["account": "Nowhere"], store: store)
        #expect(missing.isError && missing.text.contains("mail_list_accounts"))
        let empty = await run(ToolCatalog.updateAccountName, ["account": "Home"], store: store)
        #expect(empty.isError && empty.text.contains("nothing to change"))
    }

    @Test("A mailbox is created, renamed and deleted, and the deletion needs confirmation")
    func mailboxes() async {
        let store = FakeMailStore()
        let created = await run(ToolCatalog.createMailboxName, ["account": "Personal", "name": "Receipts"], store: store)
        #expect(!created.isError && created.text.contains("Created mailbox Personal / Receipts"))
        #expect(store.created.last?.container == .account("Personal"))
        let nested = await run(ToolCatalog.createMailboxName, ["account": "Personal", "name": "2026", "container": "Receipts"], store: store)
        #expect(!nested.isError && store.created.last?.container == .mailbox(account: "Personal", name: "Receipts"))
        let renamed = await run(
            ToolCatalog.renameMailboxName,
            ["account": "Personal", "mailbox": "Receipts", "expected_name": "Receipts", "name": "Invoices"], store: store)
        #expect(!renamed.isError && renamed.text.hasPrefix("Renamed Personal / Receipts to Invoices."))
        #expect(renamed.text.contains("The ids of its messages no longer resolve: run mail_search again."))
        let refused = await run(
            ToolCatalog.deleteMailboxName, ["account": "Personal", "mailbox": "Invoices", "expected_name": "Invoices"], store: store)
        #expect(refused.isError && refused.text.hasPrefix("mail_delete_mailbox requires confirm=true."))
        #expect(store.deletedObjects.isEmpty)
        let wrong = await run(
            ToolCatalog.deleteMailboxName,
            ["account": "Personal", "mailbox": "Invoices", "expected_name": "Receipts", "confirm": true], store: store)
        #expect(wrong.failure == "ToolError.nameMismatch" && wrong.text.contains("'Invoices'") && wrong.text.contains("'Receipts'"))
        #expect(store.deletedObjects.isEmpty && wrong.objects == [TouchedObject(name: "Personal / Invoices")])
        let deleted = await run(
            ToolCatalog.deleteMailboxName,
            ["account": "Personal", "mailbox": "Invoices", "expected_name": " invoices ", "confirm": true], store: store)
        #expect(!deleted.isError && store.deletedObjects == [.mailbox(account: "Personal", name: "Invoices")])
        #expect(deleted.text.contains("Deleted mailbox Personal / Invoices") && deleted.text.contains("it is no longer listed"))
    }

    @Test("The state of messages is changed and read back, and mail_get_message shows it")
    func messageState() async {
        let store = FakeMailStore()
        let id = Value.string(Fixtures.messages[0].id.encoded)
        let result = await run(
            ToolCatalog.updateMessageName,
            ["ids": [id], "read_status": true, "flagged_status": true, "flag_index": 2, "background_color": "orange"],
            store: store)
        #expect(!result.isError && result.text.hasPrefix("Changed 1 message of 1."))
        let held = store.objects[.message(Fixtures.messages[0].id)]
        #expect(held?["background color"] == .choice("orange") && held?["flag index"] == .integer(2))
        let read = await run(ToolCatalog.getName, ["id": id], store: store)
        #expect(read.text.contains("flagged") && read.text.contains("yes (flag 2)") && read.text.contains("orange"))
        let badColor = await run(ToolCatalog.updateMessageName, ["ids": [id], "background_color": "pink"], store: store)
        #expect(badColor.isError && badColor.text.contains("one of blue, gray, green"))
        let nothing = await run(ToolCatalog.updateMessageName, ["ids": [id]], store: store)
        #expect(nothing.isError && nothing.text.contains("nothing to change"))
        let gone = EmailID(account: "Personal", mailbox: "INBOX", messageID: 5)
        let missing = await run(ToolCatalog.updateMessageName, ["ids": [.string(gone.encoded)], "read_status": false], store: store)
        #expect(missing.text.contains("Changed 0 messages of 1.") && missing.text.contains(gone.encoded))
        store.keepsWrites = false
        let lost = await run(ToolCatalog.updateMessageName, ["ids": [id], "read_status": false], store: store)
        #expect(lost.isError && lost.text.contains("was not kept"))
    }

    @Test("The source and the headers of a message are read through a window")
    func source() async {
        let id = Value.string(Fixtures.messages[0].id.encoded)
        let source = await run(ToolCatalog.getMessageSourceName, ["id": id, "part": "source"])
        #expect(source.text.contains("Invented raw source"))
        let headers = await run(ToolCatalog.getMessageSourceName, ["id": id, "part": "all_headers", "max_characters": 4])
        #expect(headers.text.hasPrefix("Message all headers: characters 1–4 of"))
        let bad = await run(ToolCatalog.getMessageSourceName, ["id": id, "part": "body"])
        #expect(bad.isError && bad.text.contains("one of source, all_headers"))
    }

    @Test("Attachments are listed, and one is saved into Downloads under a name that is free")
    func attachments() async throws {
        let (downloads, url) = try folder()
        defer { try? FileManager.default.removeItem(at: url) }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.setList(.attachment, in: .message(message.id), [
            [
                "id": .text("att-1"), "name": .text("report.pdf"), "MIME type": .text("application/pdf"),
                "file size": .integer(2048), "downloaded": .boolean(true),
            ]
        ])
        store.objects[.attachment(message: message.id, id: "att-1")] = ["name": .text("report.pdf"), "downloaded": .boolean(true)]
        let listed = await run(ToolCatalog.listAttachmentsName, ["id": .string(message.id.encoded)], store: store, downloads: downloads)
        #expect(listed.text.contains("id=att-1  report.pdf  application/pdf  2048 bytes  downloaded"))
        let arguments: [String: Value] = ["id": .string(message.id.encoded), "attachment": "att-1"]
        let first = await run(ToolCatalog.saveAttachmentName, arguments, store: store, downloads: downloads)
        #expect(!first.isError && first.text.contains("report.pdf") && !first.text.contains("report 2.pdf"))
        let second = await run(ToolCatalog.saveAttachmentName, arguments, store: store, downloads: downloads)
        #expect(second.text.contains("report 2.pdf"))
        #expect(first.text.hasPrefix("Saved 19 bytes to \(url.appendingPathComponent("report.pdf").path)"))
        #expect(store.savedAttachments.allSatisfy { URL(fileURLWithPath: $0.path).lastPathComponent.hasPrefix(".mail-attachment-") })
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() == ["report 2.pdf", "report.pdf"])
        #expect(try Data(contentsOf: url.appendingPathComponent("report.pdf")) == Data("invented attachment".utf8))
        store.objects[.attachment(message: message.id, id: "att-1")] = ["name": .text("report.pdf"), "downloaded": .boolean(false)]
        let notYet = await run(ToolCatalog.saveAttachmentName, arguments, store: store, downloads: downloads)
        #expect(notYet.isError && notYet.text.contains("has not downloaded"))
        let unknown = await run(
            ToolCatalog.saveAttachmentName, ["id": .string(message.id.encoded), "attachment": "nope"], store: store, downloads: downloads)
        #expect(unknown.isError && unknown.text.contains("mail_list_attachments"))
    }

    @Test("A message is composed with attachments from Downloads only, and with a signature")
    func composeWithAttachments() async throws {
        let (downloads, url) = try folder()
        defer { try? FileManager.default.removeItem(at: url) }
        let file = url.appendingPathComponent("plan.txt")
        try Data("invented".utf8).write(to: file)
        let store = FakeMailStore()
        store.objects[.outgoingMessage(9101)] = [:]
        store.objects[.signature("Work")] = ["name": .text("Work")]
        let made = await run(
            ToolCatalog.createOutgoingName,
            ["subject": "s", "content": "c", "attachments": .array([.string(file.path)]), "message_signature": "Work", "save": true],
            store: store, downloads: downloads)
        #expect(!made.isError && made.text.contains("1 attachment asked for."))
        #expect(store.attached.first?.paths == [file.path] && store.saved == [9101])
        #expect(store.written.first?.values["message signature"] == .named("Work"))
        #expect(made.text.contains("attachments 1 (Mail does not give the names of a draft's attachments)"))
        #expect(!made.text.contains("plan.txt") && made.text.contains("no tool here can remove it"))
        let outside = await run(
            ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "attachments": ["/etc/hosts"]], store: store, downloads: downloads)
        #expect(outside.isError && outside.text.contains("is not inside one of the folders this server may pass to Mail"))
        let missing = await run(
            ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "attachments": .array([.string(url.appendingPathComponent("none").path)])],
            store: store, downloads: downloads)
        #expect(missing.isError && missing.text.contains("does not exist. Nothing was created"))
        #expect(store.drafts.count == 1)
    }

    @Test("The selection is listed for Mail and for one viewer")
    func selection() async {
        let store = FakeMailStore()
        let row = MessageSummary(
            id: Fixtures.messages[1].id, subject: "Lunch on Friday?", sender: "Aurora", dateReceived: Fixtures.date(2026, 8, 7),
            isRead: false, mailbox: "INBOX")
        store.selection = [row]
        let own = await run(ToolCatalog.listSelectedName, store: store)
        #expect(own.text.contains("1 message · selected in Mail") && own.text.contains("In Mail's order"))
        #expect(own.text.contains(row.id.encoded))
        let viewer = await run(ToolCatalog.listSelectedName, ["message_viewer": 3], store: store)
        #expect(viewer.text.hasPrefix("No messages match selected in message viewer 3."))
    }

    @Test("Rules are created with conditions, a rule that sends mail needs confirmation, and conditions are deleted by number")
    func rules() async {
        let store = FakeMailStore()
        let condition: Value = .object(["rule_type": "from header", "qualifier": "does contain value", "expression": "billing@fictitious.invalid"])
        let made = await run(
            ToolCatalog.createRuleName,
            ["name": "Invoices", "mark_read": true, "color_message": "green", "conditions": [condition],
             "move_message": ["account": "Personal", "mailbox": "Sent"]],
            store: store)
        #expect(!made.isError && made.text.contains("Created rule Invoices with 1 condition."))
        #expect(store.created.first?.properties["color message"] == .choice("green"))
        #expect(store.created.first?.properties["move message"] == .mailbox(account: "Personal", name: "Sent"))
        #expect(store.created.last?.kind == .ruleCondition && store.created.last?.container == .rule("Invoices"))
        #expect(store.created.last?.properties["rule type"] == .choice("from header"))

        let deletes = await run(
            ToolCatalog.createRuleName, ["name": "Gone", "delete_message": true, "conditions": [.object(["rule_type": "matches every message"])]], store: store)
        #expect(deletes.isError && deletes.text.hasPrefix("mail_create_rule requires confirm=true when a rule forwards, redirects, replies, deletes"))
        #expect(store.created.count == 2)
        let duplicate = await run(ToolCatalog.createRuleName, ["name": "Invoices"], store: store)
        #expect(duplicate.isError && duplicate.text.contains("already holds a rule named 'Invoices'"))
        let stray = await run(
            ToolCatalog.createRuleName, ["name": "Typo", "conditions": [.object(["rule_type": "subject header", "expresion": "x"])]], store: store)
        #expect(stray.isError && stray.text.contains("'expresion' is not a key of an entry"))
        let noType = await run(ToolCatalog.createRuleName, ["name": "Typo", "conditions": [.object(["expression": "x"])]], store: store)
        #expect(noType.isError && noType.text.contains("every entry needs 'rule_type'"))
        let badBox = await run(
            ToolCatalog.createRuleName, ["name": "Typo", "move_message": ["account": "Personal", "mailbox": "Sent", "extra": "x"]], store: store)
        #expect(badBox.isError && badBox.text.contains("an object with 'account' and 'mailbox'"))
        #expect(store.objects[.rule("Typo")] == nil && store.objects[.rule("Gone")] == nil)
        let forwards = await run(ToolCatalog.createRuleName, ["name": "Fwd", "forward_message": "a@example.invalid"], store: store)
        #expect(forwards.isError && forwards.text.contains("requires confirm=true when a rule forwards"))
        #expect(store.objects[.rule("Fwd")] == nil)
        let confirmed = await run(
            ToolCatalog.createRuleName, ["name": "Fwd", "forward_message": "a@example.invalid", "confirm": true], store: store)
        #expect(!confirmed.isError && store.objects[.rule("Fwd")] != nil)
        let cleared = await run(ToolCatalog.updateRuleName, ["rule": "Fwd", "forward_message": ""], store: store)
        #expect(!cleared.isError)
        let reenabled = await run(ToolCatalog.updateRuleName, ["rule": "Fwd", "forward_message": "b@example.invalid", "enabled": true], store: store)
        #expect(reenabled.isError && reenabled.text.contains("requires confirm=true"))
        let badCondition = await run(
            ToolCatalog.createRuleName, ["name": "X", "conditions": [.object(["rule_type": "nonsense"])]], store: store)
        #expect(badCondition.isError && badCondition.text.contains("one of account, any recipient"))
        let runScript = await run(ToolCatalog.createRuleName, ["name": "Y", "run_script": "/a.scpt"], store: store)
        #expect(runScript.isError && runScript.text.contains("is not an argument of mail_create_rule"))

        let renamed = await run(ToolCatalog.updateRuleName, ["rule": "Invoices", "name": "Bills", "enabled": false], store: store)
        #expect(!renamed.isError && store.objects[.rule("Bills")] != nil)
        let refused = await run(ToolCatalog.deleteRuleConditionName, ["rule": "Bills", "expected_name": "Bills", "index": 1], store: store)
        #expect(refused.isError && refused.text.hasPrefix("mail_delete_rule_condition requires confirm=true."))
        let zero = await run(ToolCatalog.deleteRuleConditionName, ["rule": "Bills", "expected_name": "Bills", "index": 0, "confirm": true], store: store)
        #expect(zero.isError && zero.text.contains("from 1 to"))
        let wrongRule = await run(ToolCatalog.deleteRuleConditionName, ["rule": "Bills", "expected_name": "Other", "index": 1, "confirm": true], store: store)
        #expect(wrongRule.failure == "ToolError.nameMismatch" && store.deletedObjects.isEmpty)
        store.setList(.ruleCondition, in: .rule("Bills"), [["rule type": .choice("subject header"), "qualifier": .choice("does contain value"), "expression": .text("invoice")]])
        let deleted = await run(ToolCatalog.deleteRuleConditionName, ["rule": "Bills", "expected_name": "Bills", "index": 1, "confirm": true], store: store)
        #expect(!deleted.isError && store.deletedObjects == [.ruleCondition(rule: "Bills", index: 1)])
        #expect(deleted.text.contains("Deleted condition 1 of rule Bills: subject header does contain value invoice."))
        #expect(deleted.text.contains("Read back from Mail: the rule now has 0 conditions."))
        let wrongName = await run(ToolCatalog.deleteRuleName, ["rule": "Bills", "expected_name": "Other", "confirm": true], store: store)
        #expect(wrongName.failure == "ToolError.nameMismatch" && wrongName.text.contains("'Bills'") && wrongName.text.contains("'Other'"))
        #expect(store.deletedObjects == [.ruleCondition(rule: "Bills", index: 1)])
        let gone = await run(ToolCatalog.deleteRuleName, ["rule": "Bills", "expected_name": "Bills", "confirm": true], store: store)
        #expect(!gone.isError && store.deletedObjects.last == .rule("Bills"))
        let noConfirm = await run(ToolCatalog.deleteRuleName, ["rule": "Fwd", "expected_name": "Fwd"], store: store)
        #expect(noConfirm.isError && noConfirm.text.hasPrefix("mail_delete_rule requires confirm=true."))
    }

    @Test("A rule that has conditions is made switched off and switched on only once they are all in, so it never runs with fewer")
    func ruleIsSwitchedOnLast() async {
        let condition: Value = .object(["rule_type": "from header", "expression": "billing@fictitious.invalid"])
        let acting: [String: Value] = ["name": "Fwd", "forward_message": "a@example.invalid", "confirm": true, "conditions": [condition]]
        let store = FakeMailStore()
        let made = await run(ToolCatalog.createRuleName, acting, store: store)
        #expect(!made.isError)
        #expect(store.created.first?.kind == .rule && store.created.first?.properties["enabled"] == .boolean(false))
        #expect(store.created.last?.kind == .ruleCondition)
        #expect(store.written.last?.values["enabled"] == .boolean(true) && store.objects[.rule("Fwd")]?["enabled"] == .boolean(true))

        let off = await run(ToolCatalog.createRuleName, acting.merging(["name": "Off", "enabled": false]) { $1 }, store: store)
        #expect(!off.isError && store.objects[.rule("Off")]?["enabled"] == .boolean(false))
        #expect(store.written.count == 1)

        let bare = await run(ToolCatalog.createRuleName, ["name": "Bare", "mark_read": true], store: store)
        #expect(!bare.isError && store.created.last?.properties["enabled"] == nil && store.written.count == 1)

        let failing = FakeMailStore()
        failing.failingCreates = ["condition"]
        failing.keepsDeletes = false
        let stuck = await run(ToolCatalog.createRuleName, acting, store: failing)
        #expect(stuck.isError && stuck.text.contains("still in Mail, switched off, and must be deleted"))
        #expect(failing.objects[.rule("Fwd")]?["enabled"] == .boolean(false))
    }

    @Test("A draft that was made but could not be completed is reported with its id, and nothing is sent")
    func halfMadeDraft() async {
        let store = FakeMailStore()
        let made = await run(
            ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "message_signature": "Work"], store: store)
        store.objects[.signature("Work")] = ["name": .text("Work")]
        let again = await run(
            ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "message_signature": "Work"], store: store)
        #expect(made.isError && made.text.contains("mail_list_signatures"))
        #expect(again.isError && again.text.hasPrefix("Mail answered with an error after creating outgoing message 9101"))
        #expect(again.text.contains("stays in Mail until it is sent or removed by hand there, and nothing was sent") && store.sent.isEmpty)
        let changed = await run(
            ToolCatalog.updateOutgoingName, ["id": 9101, "subject": "t", "message_signature": "Work"], store: store)
        #expect(changed.isError && changed.text.contains("changing outgoing message 9101") && store.outgoing.last?.subject == "t")
    }

    @Test("Updating message state does not claim the ids went stale, and a recipient written as Name <address> is used as its address")
    func smallTruths() async {
        let store = FakeMailStore()
        let id = Value.string(Fixtures.messages[0].id.encoded)
        let changed = await run(ToolCatalog.updateMessageName, ["ids": [id], "read_status": true], store: store)
        #expect(!changed.isError && !changed.text.contains("no longer resolve"))
        let made = await run(
            ToolCatalog.createOutgoingName,
            ["subject": "s", "content": "c", "to_recipients": ["Aurora <aurora@madeup.invalid>", "plain@example.invalid"]], store: store)
        #expect(!made.isError && store.drafts.last?.to == ["aurora@madeup.invalid", "plain@example.invalid"])
    }

    @Test("An attachment Mail reports with no name is saved as attachment")
    func nameless() async throws {
        let (downloads, url) = try folder()
        defer { try? FileManager.default.removeItem(at: url) }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.objects[.attachment(message: message.id, id: "x")] = ["name": .missing, "downloaded": .boolean(true)]
        let saved = await run(
            ToolCatalog.saveAttachmentName, ["id": .string(message.id.encoded), "attachment": "x"], store: store, downloads: downloads)
        #expect(!saved.isError && saved.text.contains("/attachment."))
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.path) == ["attachment"])
    }

    @Test("A rule whose condition cannot be made is removed again, and the error says so")
    func ruleRollsBack() async {
        let store = FakeMailStore()
        store.failingCreates = ["condition"]
        let result = await run(
            ToolCatalog.createRuleName,
            ["name": "Half", "conditions": [.object(["rule_type": "subject header"])]], store: store)
        #expect(result.isError && result.text.contains("the half-made rule was removed again"))
        #expect(store.objects[.rule("Half")] == nil && store.deletedObjects == [.rule("Half")])
    }

    @Test("A junk status that moves the message is a change, not a missing message")
    func junkMovesTheMessage() async {
        let store = FakeMailStore()
        store.readBackIsEmpty = true
        let id = Fixtures.messages[0].id
        let result = await run(ToolCatalog.junkName, ["ids": [.string(id.encoded)], "expected_names": ["Invoice for July"], "confirm": true], store: store)
        #expect(!result.isError && result.text.hasPrefix("Changed 1 message of 1."), "\(result.text)")
        #expect(result.text.contains("Mail may have moved the messages"))
        #expect(result.text.contains("Read back from Mail for 0 messages; 1 message had already left the mailbox, so their state could not be read back."))
    }

    @Test("A signature must exist before a message uses it, and two cannot share a name")
    func signatureChecks() async {
        let store = FakeMailStore()
        let unknown = await run(ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "message_signature": "Typo"], store: store)
        #expect(unknown.isError && unknown.text.contains("mail_list_signatures") && store.drafts.isEmpty)
        store.objects[.signature("Work")] = ["name": .text("Work")]
        let twice = await run(ToolCatalog.createSignatureName, ["name": "Work", "content": "x"], store: store)
        #expect(twice.isError && twice.text.contains("already holds a signature named 'Work'"))
    }

    @Test("A blank name is refused and ids and indexes are refused, not moved")
    func identifiersAreRefused() async {
        let store = FakeMailStore()
        store.objects[.rule("R")] = ["name": .text("R")]
        let blank = await run(ToolCatalog.updateRuleName, ["rule": "R", "name": "   "], store: store)
        #expect(blank.isError && store.written.isEmpty)
        let viewer = await run(ToolCatalog.listSelectedName, ["message_viewer": -5], store: store)
        #expect(viewer.isError && viewer.text.contains("from 0 to"))
    }

    @Test("Long values and long condition fields are cut with a notice, and a rename Mail does not keep is an error")
    func longValues() async {
        let store = FakeMailStore()
        let long = String(repeating: "x", count: 500)
        store.objects[.rule("Wide")] = ["name": .text("Wide"), "reply text": .text(long)]
        store.setList(.ruleCondition, in: .rule("Wide"), [["rule type": .choice("subject header"), "expression": .text(long)]])
        let result = await run(ToolCatalog.getRuleName, ["rule": "Wide"], store: store)
        #expect(result.text.hasPrefix("Cut at \(Configuration.propertyValueWidth) of 500 characters; the rest cannot be read again."))
        #expect(!result.text.contains(long))
        store.objects[.mailbox(account: "Personal", name: "INBOX")] = ["name": .text("INBOX")]
        store.keepsWrites = false
        let lost = await run(ToolCatalog.renameMailboxName,
            ["account": "Personal", "mailbox": "INBOX", "expected_name": "INBOX", "name": "Other"], store: store)
        #expect(lost.isError && lost.text.contains("'name'") && lost.text.contains("was not kept"))
    }

    @Test("Disabling a rule that deletes needs no confirmation, and switching it on does")
    func ruleSwitches() async {
        let store = FakeMailStore()
        store.objects[.rule("Purge")] = ["name": .text("Purge"), "enabled": .boolean(true), "delete message": .boolean(true)]
        let off = await run(ToolCatalog.updateRuleName, ["rule": "Purge", "enabled": false], store: store)
        #expect(!off.isError)
        let on = await run(ToolCatalog.updateRuleName, ["rule": "Purge", "enabled": true], store: store)
        #expect(on.isError && on.text.contains("requires confirm=true"))
        store.objects[.rule("Purge")]?["enabled"] = .boolean(true)
        let widened = await run(
            ToolCatalog.updateRuleName, ["rule": "Purge", "conditions": [.object(["rule_type": "matches every message"])]], store: store)
        #expect(widened.isError && widened.text.hasPrefix("mail_update_rule requires confirm=true"))
    }

    @Test("Renaming onto a name that is taken is refused")
    func renameCollisions() async {
        let store = FakeMailStore()
        store.objects[.signature("Home")] = ["name": .text("Home")]
        store.objects[.signature("Work")] = ["name": .text("Work")]
        let signature = await run(ToolCatalog.updateSignatureName, ["signature": "Home", "name": "Work"], store: store)
        #expect(signature.isError && signature.text.contains("already holds a signature named 'Work'"))
        store.objects[.rule("A")] = ["name": .text("A")]
        store.objects[.rule("B")] = ["name": .text("B")]
        let rule = await run(ToolCatalog.updateRuleName, ["rule": "A", "name": "B"], store: store)
        #expect(rule.isError && rule.text.contains("already holds a rule named 'B'"))
    }

    @Test("Attachments of a draft are shown as a count, with the reason there are no names")
    func outgoingAttachmentsAreACount() async {
        let store = FakeMailStore()
        let paths = (0..<(Configuration.receiptAddressCount + 5)).map { "/Users/user/Downloads/file-\($0).pdf" }
        store.setAttached(paths, to: 9001)
        let result = await run(ToolCatalog.getOutgoingName, ["id": 9001], store: store)
        #expect(result.text.contains("attachments \(paths.count) (Mail does not give the names of a draft's attachments)"))
        #expect(!result.text.contains("file-0.pdf"))
        let sent = await run(ToolCatalog.sendName, ["id": 9001, "expected_name": "friend@example.invalid", "confirm": true], store: store)
        #expect(sent.text.contains("attachments \(paths.count) (Mail does not give the names"))
    }

    @Test("A rule's conditions are paged")
    func ruleConditionPages() async {
        let store = FakeMailStore()
        store.objects[.rule("Big")] = ["name": .text("Big")]
        store.setList(.ruleCondition, in: .rule("Big"), (0..<7).map { ["rule type": .choice("subject header"), "expression": .text("e\($0)")] })
        let page = await run(ToolCatalog.getRuleName, ["rule": "Big", "limit": 3, "offset": 3], store: store)
        #expect(page.text.hasPrefix("Showing 4–6 of 7 conditions. Pass offset=6 for the next page."))
        #expect(page.text.contains("  4  subject header") && page.text.contains("expression e5") && !page.text.contains("expression e6"))
    }

    @Test("A condition whose type shares its code with another says so before the data, and one that does not says nothing")
    func sharedRuleTypeNotice() async {
        let store = FakeMailStore()
        store.objects[.rule("Groups")] = ["name": .text("Groups")]
        store.setList(.ruleCondition, in: .rule("Groups"), [["rule type": .choice("sender is not member of group")]])
        let shared = await run(ToolCatalog.getRuleName, ["rule": "Groups"], store: store)
        #expect(shared.text.hasPrefix(MailTools.sharedRuleTypeNotice))
        #expect(MailTools.sharedRuleTypeNotice.contains("sender is VIP") && MailTools.sharedRuleTypeNotice.contains("tsig"))
        store.setList(.ruleCondition, in: .rule("Groups"), [["rule type": .choice("subject header")]])
        let plain = await run(ToolCatalog.getRuleName, ["rule": "Groups"], store: store)
        #expect(!plain.text.contains("sender is VIP"))
    }

    @Test("Rules and their conditions are listed and read")
    func readRules() async {
        let store = FakeMailStore()
        store.objects[.rule("Invoices")] = ["name": .text("Invoices"), "enabled": .boolean(true), "move message": .mailbox(account: "Personal", name: "Sent")]
        store.setList(.rule, in: nil, [["name": .text("Invoices"), "enabled": .boolean(true), "all conditions must be met": .boolean(false)]])
        store.setList(.ruleCondition, in: .rule("Invoices"), [
            ["rule type": .choice("subject header"), "qualifier": .choice("does contain value"), "header": .text("Subject"), "expression": .text("invoice")]
        ])
        let list = await run(ToolCatalog.listRulesName, store: store)
        #expect(list.text.contains("1 rule, in Mail's order.") && list.text.contains("Invoices  enabled  any condition"))
        let one = await run(ToolCatalog.getRuleName, ["rule": "Invoices"], store: store)
        #expect(one.text.contains("move message") && one.text.contains("Personal / Sent"))
        #expect(one.text.contains("1  subject header  does contain value  header Subject  expression invoice"))
        let none = await run(ToolCatalog.listRulesName, store: FakeMailStore())
        #expect(none.text == "Mail has no rules.")
    }

    @Test("Signatures are listed, read through a window, created, changed and deleted with confirmation")
    func signatures() async {
        let store = FakeMailStore()
        store.setList(.signature, in: nil, [["name": .text("Work")]])
        #expect(await run(ToolCatalog.listSignaturesName, store: store).text.contains("Work"))
        let created = await run(ToolCatalog.createSignatureName, ["name": "Work", "content": "Best,\nTester\n"], store: store)
        #expect(!created.isError && store.objects[.signature("Work")]?["content"] == .text("Best,\nTester\n"))
        let read = await run(ToolCatalog.getSignatureName, ["signature": "Work", "max_characters": 5], store: store)
        #expect(read.text.contains("Signature content: characters 1–5 of 13.") && read.text.hasSuffix("Best,"))
        let changed = await run(ToolCatalog.updateSignatureName, ["signature": "Work", "name": "Office", "content": "New"], store: store)
        #expect(!changed.isError && store.objects[.signature("Office")]?["content"] == .text("New"))
        let empty = await run(ToolCatalog.updateSignatureName, ["signature": "Office"], store: store)
        #expect(empty.isError)
        let refused = await run(ToolCatalog.deleteSignatureName, ["signature": "Office", "expected_name": "Office"], store: store)
        #expect(refused.isError && refused.text.hasPrefix("mail_delete_signature requires confirm=true.") && store.deletedObjects.isEmpty)
        let wrong = await run(ToolCatalog.deleteSignatureName, ["signature": "Office", "expected_name": "Home", "confirm": true], store: store)
        #expect(wrong.failure == "ToolError.nameMismatch" && store.deletedObjects.isEmpty)
        let deleted = await run(ToolCatalog.deleteSignatureName, ["signature": "Office", "expected_name": "OFFICE", "confirm": true], store: store)
        #expect(!deleted.isError && store.deletedObjects == [.signature("Office")])
        let missing = await run(ToolCatalog.getSignatureName, ["signature": "Nowhere"], store: store)
        #expect(missing.isError && missing.text.contains("mail_list_signatures"))
    }

    @Test("Message viewers are listed and changed, with Mail's column names")
    func viewers() async {
        let store = FakeMailStore()
        store.objects[.messageViewer(3)] = ["id": .integer(3), "sorted ascending": .boolean(true)]
        store.setList(.messageViewer, in: nil, [[
            "id": .integer(3), "sort column": .choice("date received column"), "sorted ascending": .boolean(false),
            "mailbox list visible": .boolean(true), "preview pane is visible": .boolean(false),
            "visible columns": .choices(["from column", "subject column"]),
        ]])
        let list = await run(ToolCatalog.listViewersName, store: store)
        #expect(list.text.contains("id=3  sorted by date received column descending  mailbox list shown  preview hidden  columns from column, subject column"))
        let changed = await run(
            ToolCatalog.updateViewerName,
            ["id": 3, "sorted_ascending": false, "sort_column": "size column", "visible_columns": ["subject column", "size column"]],
            store: store)
        #expect(!changed.isError)
        #expect(store.objects[.messageViewer(3)]?["visible columns"] == .choices(["subject column", "size column"]))
        let bad = await run(ToolCatalog.updateViewerName, ["id": 3, "visible_columns": ["nothing"]], store: store)
        #expect(bad.isError && bad.text.contains("is not one of attachments column"))
    }

    @Test("Application enumerations are offered by Mail's own names")
    func applicationEnumerations() async {
        let store = FakeMailStore()
        let result = await run(
            ToolCatalog.updateApplicationName,
            ["default_message_format": "rich format", "level_two_quoting_color": "purple"], store: store)
        #expect(!result.isError)
        #expect(store.applicationState["default message format"] == .choice("rich format"))
        let bad = await run(ToolCatalog.updateApplicationName, ["default_message_format": "html"], store: store)
        #expect(bad.isError && bad.text.contains("one of plain format, rich format"))
    }

    @Test("Each enumeration code is four characters and no code is used twice inside one enumeration, apart from Mail's own clash")
    func enumerationCodes() {
        for enumeration in [Enumeration.highlightColor, .messageFormat, .quotingColor, .viewerColumn, .authentication, .accountType, .messageCaching, .ruleQualifier, .ruleType] {
            let codes = enumeration.cases.map(\.code)
            #expect(codes.allSatisfy { $0.utf8.count == 4 })
            #expect(Set(codes).count == codes.count, "\(enumeration)")
        }
        let specs = Properties.application + Properties.everyAccountProperty + Properties.smtpServer + Properties.mailbox + Properties.messageFacts + Properties.rule + Properties.ruleCondition + Properties.signature + Properties.messageViewer + Properties.attachment
        #expect(specs.allSatisfy { $0.code.utf8.count == 4 })
        for list in [Properties.application, Properties.accountCommon, Properties.rule, Properties.messageFacts] {
            #expect(Set(list.map(\.code)).count == list.count)
            #expect(Set(list.map(\.name)).count == list.count)
        }
    }
}
