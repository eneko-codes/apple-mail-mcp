import Foundation
import Testing

@testable import MailMCPCore

@Suite("Nothing leaves the Mac or is destroyed without confirm=true")
struct ConfirmationTests {

    struct Case: CustomStringConvertible, Sendable {
        let tool: String
        let arguments: [String: Value]
        let note: String
        var description: String { "\(tool): \(note)" }
    }

    private static func box(_ name: String) -> Value { .object(["account": "Personal", "mailbox": .string(name)]) }

    private static let idOfFirstMessage = Value.string(Fixtures.messages[0].id.encoded)

    static func prepare(_ store: FakeMailStore) {
        store.objects[.signature("Work")] = ["name": .text("Work")]
        store.objects[.rule("R")] = ["name": .text("R"), "enabled": .boolean(true)]
        store.setList(.ruleCondition, in: .rule("R"), [["rule type": .choice("subject header")]])
        store.objects[.account("Work")] = ["account type": .choice("pop"), "name": .text("Work")]
        store.objects[.mailbox(account: "Personal", name: "INBOX")] = ["name": .text("INBOX")]
        store.objects[.application]?["trash mailbox"] = .mailbox(account: "", name: "Corbeille Locale")
        store.objects[.application]?["junk mailbox"] = .mailbox(account: "", name: "Rebut Local")
        store.objects[.rule("Purge")] = [
            "name": .text("Purge"), "enabled": .boolean(true), "delete message": .boolean(true),
            "all conditions must be met": .boolean(true),
        ]
        store.objects[.rule("Dormant")] = [
            "name": .text("Dormant"), "enabled": .boolean(false), "should move message": .boolean(true),
            "move message": .mailbox(account: "Personal", name: "Trash"),
        ]
        store.objects[.rule("Parked")] = [
            "name": .text("Parked"), "enabled": .boolean(true), "should move message": .boolean(false),
            "move message": .mailbox(account: "Personal", name: "Junk"),
        ]
        store.objects[.rule("Forwarder")] = [
            "name": .text("Forwarder"), "enabled": .boolean(true), "forward message": .text("friend@example.invalid"),
        ]
    }

    static let staticallyRefused: [Case] = [
        Case(tool: ToolCatalog.deleteName, arguments: ["ids": [idOfFirstMessage], "expected_names": ["Invoice for July"]], note: "delete messages"),
        Case(
            tool: ToolCatalog.junkName,
            arguments: ["ids": [idOfFirstMessage], "expected_names": ["Invoice for July"]],
            note: "mark as Junk"),
        Case(tool: ToolCatalog.updateApplicationName, arguments: ["always_bcc_myself": true], note: "always bcc myself"),
        Case(tool: ToolCatalog.updateApplicationName, arguments: ["always_cc_myself": true], note: "always cc myself"),
        Case(tool: ToolCatalog.deleteMailboxName, arguments: ["account": "Personal", "mailbox": "INBOX", "expected_name": "INBOX"], note: "delete a mailbox"),
        Case(tool: ToolCatalog.deleteSignatureName, arguments: ["signature": "Work", "expected_name": "Work"], note: "delete a signature"),
        Case(tool: ToolCatalog.deleteRuleName, arguments: ["rule": "R", "expected_name": "R"], note: "delete a rule"),
        Case(tool: ToolCatalog.deleteRuleConditionName, arguments: ["rule": "R", "expected_name": "R", "index": 1], note: "delete a condition"),
        Case(tool: ToolCatalog.sendName, arguments: ["id": 9001, "expected_name": "friend@example.invalid"], note: "send"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "server_name": "imap.example.invalid"], note: "server"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "port": 143], note: "port"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "uses_ssl": false], note: "ssl"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "user_name": "someone"], note: "user name"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "authentication": "password"], note: "authentication"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "delivery_account": "Elsewhere"], note: "delivery account"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_trash_frequency": 0], note: "empty trash frequency"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_trash_on_quit": true], note: "empty trash on quit"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_junk_messages_frequency": 1], note: "empty junk frequency"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_junk_messages_on_quit": true], note: "empty junk on quit"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "move_deleted_messages_to_trash": false], note: "no trash"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Work", "delete_mail_on_server": true], note: "pop deletes on the server"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Work", "delayed_message_deletion_interval": 3], note: "pop delay"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Work", "delete_messages_when_moved_from_inbox": true], note: "pop moved"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "delete_message": true], note: "new rule deletes"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "forward_message": "a@example.invalid"], note: "new rule forwards"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "redirect_message": "a@example.invalid"], note: "new rule redirects"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "reply_text": "Away"], note: "new rule replies"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "enabled": false, "forward_message": "a@example.invalid"], note: "new rule forwards, disabled"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Trash")], note: "new rule moves to Trash"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "should_move_message": true, "move_message": box("Junk")], note: "to Junk"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Deleted Messages")], note: "to Deleted Messages"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Old Trash 2019")], note: "to a Trash with more in its name"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Papperskorgen")], note: "to a Swedish Trash"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Spam folder")], note: "to a Spam folder"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Papelera")], note: "to Papelera"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("CORREO NO DESEADO")], note: "to Correo no deseado"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Bandeja/Papelera")], note: "to a nested Papelera"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Courrier indésirable")], note: "to an accented Junk"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "delete_message": true], note: "rule starts deleting"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "forward_message": "a@example.invalid"], note: "rule starts forwarding"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "redirect_message": "a@example.invalid"], note: "rule starts redirecting"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "reply_text": "Away"], note: "rule starts replying"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "move_message": box("Trash")], note: "rule starts moving to Trash"),
    ]

    @Test("Each operation is refused without confirm=true by the missing confirmation itself, before Mail is asked for anything", arguments: staticallyRefused)
    func refusedBeforeMail(_ refused: Case) async {
        let store = FakeMailStore()
        Self.prepare(store)
        let before = store.mailRequests
        let result = await call(refused.tool, refused.arguments, store: store)
        #expect(result.isError && result.text.hasPrefix("\(refused.tool) requires confirm=true"), "\(refused): \(result.text)")
        #expect(store.mailRequests == before, "\(refused) asked Mail before refusing")
        #expect(store.sent.isEmpty && store.deleted.isEmpty && store.deletedObjects.isEmpty)
        #expect(store.written.isEmpty && store.created.isEmpty)

        let falsy = await call(refused.tool, refused.arguments.merging(["confirm": false]) { $1 }, store: store)
        #expect(falsy.isError && falsy.text.hasPrefix("\(refused.tool) requires confirm=true"))
        let text = await call(refused.tool, refused.arguments.merging(["confirm": "true"]) { $1 }, store: store)
        #expect(text.isError && text.text.hasPrefix("Argument 'confirm' is not valid"))
        #expect(store.mailRequests == before)

        let confirmed = await call(refused.tool, refused.arguments.merging(["confirm": true]) { $1 }, store: store)
        #expect(!confirmed.isError, "\(refused) with confirm=true: \(confirmed.text)")
        #expect(store.mailRequests > before, "\(refused) did nothing even when confirmed")
    }

    static let dynamicallyRefused: [Case] = [
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Corbeille Locale")], note: "new rule moves to Mail's own Trash, by its name"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("rebut local")], note: "new rule moves to Mail's own Junk, by its name"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Dormant", "enabled": true], note: "a dormant rule that moves to Trash is switched on"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Parked", "should_move_message": true], note: "a parked move to Junk is switched on"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "move_message": box("Corbeille Locale")], note: "a rule starts moving to Mail's own Trash"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "conditions": [.object(["rule_type": "matches every message"])]], note: "a deleting rule gets a condition"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Forwarder", "conditions": [.object(["rule_type": "from header", "expression": "x"])]], note: "a forwarding rule gets a condition"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "all_conditions_must_be_met": false], note: "a deleting rule is made to match on any condition"),
    ]

    @Test("A rule that acts on mail by itself cannot be created or widened without confirm=true, however the change is made", arguments: dynamicallyRefused)
    func refusedAfterReadingTheRule(_ refused: Case) async {
        let store = FakeMailStore()
        Self.prepare(store)
        let result = await call(refused.tool, refused.arguments, store: store)
        #expect(result.isError && result.text.hasPrefix("\(refused.tool) requires confirm=true"), "\(refused): \(result.text)")
        #expect(store.written.isEmpty && store.created.isEmpty && store.deletedObjects.isEmpty && store.moved.isEmpty, "\(refused) changed Mail")
        let confirmed = await call(refused.tool, refused.arguments.merging(["confirm": true]) { $1 }, store: store)
        #expect(!confirmed.isError, "\(refused) with confirm=true: \(confirmed.text)")
        #expect(!store.written.isEmpty || !store.created.isEmpty || !store.moved.isEmpty)
    }

    static let allowed: [Case] = [
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "mark_read": true, "color_message": "red"], note: "a harmless new rule"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Receipts")], note: "a move to an ordinary mailbox"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "copy_message": box("Trash")], note: "a copy is not a move"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "move_message": box("Trash"), "should_move_message": false], note: "a move that is switched off"),
        Case(tool: ToolCatalog.createRuleName, arguments: ["name": "N", "forward_message": ""], note: "an empty forward address"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "enabled": false], note: "switching a deleting rule off"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "mark_read": true], note: "another setting of a deleting rule"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "name": "Purge 2"], note: "renaming a deleting rule"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "all_conditions_must_be_met": true], note: "narrowing a deleting rule"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Forwarder", "forward_message": ""], note: "clearing a forward"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "R", "enabled": true, "mark_read": true], note: "a harmless rule is switched on"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Dormant", "mark_read": true], note: "a dormant rule gets a harmless change"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "full_name": "A Person"], note: "an account's full name"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "enabled": false], note: "disabling an account"),
        Case(
            tool: ToolCatalog.moveName,
            arguments: ["ids": [idOfFirstMessage], "expected_names": ["Invoice for July"], "to_account": "Personal", "to_mailbox": "Archive"],
            note: "moving a message to an ordinary mailbox keeps it"),
        Case(
            tool: ToolCatalog.updateMessageName,
            arguments: ["ids": [idOfFirstMessage], "read_status": false, "flagged_status": true],
            note: "marking a message read or flagged"),
        Case(tool: ToolCatalog.updateApplicationName, arguments: ["always_bcc_myself": false], note: "no longer bcc myself"),
        Case(tool: ToolCatalog.updateApplicationName, arguments: ["fetch_interval": 5], note: "fetching every five minutes"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_trash_frequency": -1], note: "never emptying Trash"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_trash_on_quit": false, "empty_junk_messages_on_quit": false], note: "not emptying on quit"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "empty_junk_messages_frequency": -1], note: "never emptying Junk"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Personal", "move_deleted_messages_to_trash": true], note: "moving deleted messages to Trash"),
        Case(tool: ToolCatalog.updateAccountName, arguments: ["account": "Work", "delete_mail_on_server": false, "delete_messages_when_moved_from_inbox": false], note: "keeping POP mail on the server"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Purge", "delete_message": false], note: "a rule stops deleting"),
        Case(tool: ToolCatalog.updateRuleName, arguments: ["rule": "Forwarder", "reply_text": ""], note: "a forwarding rule has its reply cleared"),
    ]

    @Test("What cannot hurt needs no confirmation", arguments: allowed)
    func notRefused(_ permitted: Case) async {
        let store = FakeMailStore()
        Self.prepare(store)
        let result = await call(permitted.tool, permitted.arguments, store: store)
        #expect(!result.isError, "\(permitted): \(result.text)")
    }

    static let discardingDestinations = [
        "Trash", "Papelera", "Corbeille Locale", "rebut local", "Junk", "Deleted Messages", "Bandeja/Papelera",
    ]

    @Test("A move into a Trash or Junk mailbox is refused, whatever it is called and whatever else is passed, and names the tools that do it", arguments: discardingDestinations)
    func movesIntoDiscardingMailboxesAreRefused(_ destination: String) async {
        let store = FakeMailStore()
        Self.prepare(store)
        let arguments: [String: Value] = [
            "ids": [Self.idOfFirstMessage], "expected_names": ["Invoice for July"], "to_account": "Personal",
            "to_mailbox": .string(destination),
        ]
        let result = await call(ToolCatalog.moveName, arguments, store: store)
        #expect(result.isError && result.failure == "ToolError.discardingDestination", "\(destination): \(result.text)")
        #expect(result.text.contains(ToolCatalog.deleteName) && result.text.contains(ToolCatalog.junkName))
        #expect(store.moved.isEmpty)
        let confirmed = await call(ToolCatalog.moveName, arguments.merging(["confirm": true]) { $1 }, store: store)
        #expect(confirmed.isError && confirmed.text.hasPrefix("'confirm' is not an argument of mail_move_messages"))
        #expect(store.moved.isEmpty)
    }

    @Test("Junk status, which moves messages to Junk, and an account's name are not set through the update tools, and the refusal names the tool that does it")
    func redirectedArgumentsAreRefused() async {
        let store = FakeMailStore()
        Self.prepare(store)
        for (tool, arguments, instead) in [
            (
                ToolCatalog.updateMessageName,
                ["ids": [Self.idOfFirstMessage], "junk_mail_status": true] as [String: Value], ToolCatalog.junkName
            ),
            (
                ToolCatalog.updateMessageName,
                ["ids": [Self.idOfFirstMessage], "junk_mail_status": false] as [String: Value], ToolCatalog.moveName
            ),
            (
                ToolCatalog.updateAccountName, ["account": "Personal", "name": "Home"] as [String: Value],
                ToolCatalog.renameAccountName
            ),
        ] {
            let result = await call(tool, arguments, store: store)
            #expect(result.isError && result.failure == "ToolError.argumentMoved", "\(tool): \(result.text)")
            #expect(result.text.contains(instead) && result.text.hasSuffix("Nothing was changed."), "\(tool): \(result.text)")
        }
        #expect(store.written.isEmpty && store.moved.isEmpty && store.objects[.account("Home")] == nil)
        for (tool, arguments) in ToolCatalog.redirectedArguments {
            #expect(ToolCatalog.all().contains { $0.name == tool })
            for (argument, instead) in arguments {
                let schema = ToolCatalog.all().first { $0.name == tool }?.inputSchema.objectValue?["properties"]?.objectValue
                #expect(schema?[argument] == nil, "\(tool).\(argument) is still in the schema")
                #expect(ToolCatalog.all().contains { instead.contains($0.name) }, "\(tool).\(argument): \(instead)")
            }
        }
    }

    @Test("A redirect, a reply and a forward only make a draft; the one way out is mail_send, and it needs confirm=true")
    func theOnlyWayOutIsSend() async {
        let store = FakeMailStore()
        let id = Self.idOfFirstMessage
        for name in [ToolCatalog.redirectName, ToolCatalog.replyName, ToolCatalog.forwardName] {
            let made = await call(name, ["id": id], store: store)
            #expect(!made.isError && made.text.hasPrefix("Created") && made.text.contains("Nothing was sent."), Comment(rawValue: name))
        }
        #expect(store.sent.isEmpty && store.outgoing.count == 5)
        let draft = store.outgoing.last!.id
        let refused = await call(ToolCatalog.sendName, ["id": .int(draft), "expected_name": "anyone"], store: store)
        #expect(refused.isError && refused.text.hasPrefix("mail_send requires confirm=true"))
        #expect(store.sent.isEmpty)
    }

    @Test("Every tool that deletes or sends declares confirm as required and is marked destructive")
    func schemasDemandConfirmation() {
        for name in [
            ToolCatalog.deleteName, ToolCatalog.junkName, ToolCatalog.deleteMailboxName, ToolCatalog.deleteSignatureName, ToolCatalog.deleteRuleName,
            ToolCatalog.deleteRuleConditionName, ToolCatalog.sendName,
        ] {
            let tool = ToolCatalog.all().first { $0.name == name }!
            let required = tool.inputSchema.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
            #expect(required.contains("confirm"), "\(name)")
            #expect(required.contains("expected_name") || required.contains("expected_names"), "\(name)")
            #expect(tool.annotations.destructiveHint == true, "\(name)")
        }
        for name in [ToolCatalog.createRuleName, ToolCatalog.updateRuleName, ToolCatalog.updateAccountName] {
            let tool = ToolCatalog.all().first { $0.name == name }!
            #expect(tool.inputSchema.objectValue?["properties"]?.objectValue?["confirm"] != nil, "\(name)")
        }
    }
}
