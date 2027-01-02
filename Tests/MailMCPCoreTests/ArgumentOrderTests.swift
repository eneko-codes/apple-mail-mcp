import Foundation
import Testing

@testable import MailMCPCore

@Suite("Arguments are checked before Mail is asked for anything")
struct ArgumentOrderTests {

    private static let id = Value.string(Fixtures.messages[0].id.encoded)

    private static let handled = ToolCatalog.all().filter { !$0.name.hasSuffix(ChosenFolders.toolSuffix) }

    static func valid(in folder: URL) -> [String: [String: Value]] {
        [
            ToolCatalog.statusName: [:],
            ToolCatalog.getApplicationName: [:],
            ToolCatalog.updateApplicationName: ["fetch_interval": 5],
            ToolCatalog.accountsName: [:],
            ToolCatalog.mailboxesName: [:],
            ToolCatalog.searchName: ["account": "Personal", "mailbox": "INBOX"],
            ToolCatalog.getName: ["id": id],
            ToolCatalog.moveName: ["ids": [id], "expected_names": ["Invoice for July"], "to_account": "Work", "to_mailbox": "INBOX"],
            ToolCatalog.duplicateName: ["ids": [id], "to_account": "Work", "to_mailbox": "INBOX"],
            ToolCatalog.deleteName: ["ids": [id], "expected_names": ["Invoice for July"], "confirm": true],
            ToolCatalog.listOutgoingName: [:],
            ToolCatalog.getOutgoingName: ["id": 9001],
            ToolCatalog.createOutgoingName: [
                "subject": "s", "content": "c", "to_recipients": ["a@example.invalid"], "sender": "tester@example.invalid",
                "message_signature": "Work",
            ],
            ToolCatalog.updateOutgoingName: [
                "id": 9001, "subject": "s", "sender": "tester@example.invalid", "message_signature": "Work",
            ],
            ToolCatalog.replyName: ["id": id],
            ToolCatalog.forwardName: ["id": id],
            ToolCatalog.redirectName: ["id": id],
            ToolCatalog.sendName: ["id": 9001, "expected_name": "friend@example.invalid", "confirm": true],
            ToolCatalog.checkName: [:],
            ToolCatalog.synchronizeName: ["account": "Work"],
            ToolCatalog.importName: ["path": .string(folder.appendingPathComponent("Export.mbox").path)],
            ToolCatalog.mailtoName: ["url": "mailto:a@example.invalid"],
            ToolCatalog.getAccountName: ["account": "Personal"],
            ToolCatalog.updateAccountName: ["account": "Personal", "full_name": "A Person", "confirm": true],
            ToolCatalog.listSMTPServersName: [:],
            ToolCatalog.createMailboxName: ["account": "Personal", "name": "Receipts"],
            ToolCatalog.renameMailboxName: ["account": "Personal", "mailbox": "INBOX", "expected_name": "INBOX", "name": "Main"],
            ToolCatalog.renameAccountName: ["account": "Personal", "expected_name": "Personal", "name": "Home"],
            ToolCatalog.junkName: ["ids": [id], "expected_names": ["Invoice for July"], "confirm": true],
            ToolCatalog.deleteMailboxName: ["account": "Personal", "mailbox": "INBOX", "expected_name": "INBOX", "confirm": true],
            ToolCatalog.updateMessageName: ["ids": [id], "read_status": true],
            ToolCatalog.getMessageSourceName: ["id": id, "part": "source"],
            ToolCatalog.listAttachmentsName: ["id": id],
            ToolCatalog.saveAttachmentName: ["id": id, "attachment": "a"],
            ToolCatalog.listSelectedName: [:],
            ToolCatalog.listRulesName: [:],
            ToolCatalog.getRuleName: ["rule": "R"],
            ToolCatalog.createRuleName: ["name": "N", "confirm": true],
            ToolCatalog.updateRuleName: ["rule": "R", "mark_read": true, "confirm": true],
            ToolCatalog.deleteRuleName: ["rule": "R", "expected_name": "R", "confirm": true],
            ToolCatalog.deleteRuleConditionName: ["rule": "R", "expected_name": "R", "index": 1, "confirm": true],
            ToolCatalog.listSignaturesName: [:],
            ToolCatalog.getSignatureName: ["signature": "Work"],
            ToolCatalog.createSignatureName: ["name": "Other", "content": "x"],
            ToolCatalog.updateSignatureName: ["signature": "Work", "content": "x"],
            ToolCatalog.deleteSignatureName: ["signature": "Work", "expected_name": "Work", "confirm": true],
            ToolCatalog.listViewersName: [:],
            ToolCatalog.updateViewerName: ["id": 3, "sorted_ascending": true],
        ]
    }

    static func wrong(_ schema: Value) -> Value {
        switch schema.objectValue?["type"]?.stringValue {
        case "string", "array": return .object([:])
        default: return "not what was asked"
        }
    }

    struct Probe: CustomStringConvertible, Sendable {
        let tool: String
        let argument: String
        let missing: Bool
        var description: String { "\(tool).\(argument)\(missing ? " missing" : " wrongly typed")" }
    }

    static let probes: [Probe] = Self.handled.flatMap { tool -> [Probe] in
        let properties = tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        let required = Set(tool.inputSchema.objectValue?["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        return properties.keys.sorted().map { Probe(tool: tool.name, argument: $0, missing: false) }
            + required.sorted().map { Probe(tool: tool.name, argument: $0, missing: true) }
    }

    private func prepared() throws -> (FakeMailStore, ChosenFolders, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mail-order-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("Export.mbox"), withIntermediateDirectories: true)
        let store = FakeMailStore()
        ConfirmationTests.prepare(store)
        store.objects[.messageViewer(3)] = ["id": .integer(3)]
        store.objects[.outgoingMessage(9101)] = [:]
        store.objects[.mailbox(account: "Personal", name: "INBOX")] = ["name": .text("INBOX")]
        store.objects[.attachment(message: Fixtures.messages[0].id, id: "a")] = [
            "name": .text("report.pdf"), "downloaded": .boolean(true),
        ]
        return (store, chosen(folder), folder)
    }

    @Test("Every argument of every tool, given the wrong type or left out, is refused before one Apple event is sent", arguments: probes)
    func refusedBeforeMail(_ probe: Probe) async throws {
        let (store, folders, folder) = try prepared()
        defer { try? FileManager.default.removeItem(at: folder) }
        var arguments = try #require(Self.valid(in: folder)[probe.tool])
        let tool = try #require(Self.handled.first { $0.name == probe.tool })
        if probe.missing {
            arguments[probe.argument] = nil
        } else {
            let schema = try #require(tool.inputSchema.objectValue?["properties"]?.objectValue?[probe.argument])
            arguments[probe.argument] = Self.wrong(schema)
        }
        let result = await call(probe.tool, arguments, store: store, folders: folders)
        #expect(result.isError, "\(probe): \(result.text)")
        if probe.missing && probe.argument == "confirm" {
            #expect(result.text.hasPrefix("\(probe.tool) requires confirm=true"), "\(probe): \(result.text)")
        } else {
            #expect(result.text.contains("'\(probe.argument)'"), "\(probe): \(result.text)")
        }
        #expect(store.mailRequests == 0, "\(probe) asked Mail before refusing")
        #expect(store.sent.isEmpty && store.deleted.isEmpty && store.deletedObjects.isEmpty && store.written.isEmpty)
        #expect(store.created.isEmpty && store.drafts.isEmpty && store.moved.isEmpty && store.imported.isEmpty)
    }

    @Test("The arguments the table calls valid do work, so the refusals above are about the one argument that was spoiled")
    func theValidCallsWork() async throws {
        for tool in Self.handled {
            let (store, folders, folder) = try prepared()
            defer { try? FileManager.default.removeItem(at: folder) }
            let arguments = try #require(Self.valid(in: folder)[tool.name], "no valid arguments for \(tool.name)")
            let result = await call(tool.name, arguments, store: store, folders: folders)
            #expect(!result.isError, Comment(rawValue: "\(tool.name): \(result.text)"))
        }
        #expect(Self.valid(in: URL(fileURLWithPath: "/")).count == Self.handled.count)
    }

    @Test("A date that does not exist, a to_date before from_date and an argument the schema does not list are refused before Mail is asked")
    func otherRefusals() async {
        let store = FakeMailStore()
        let base: [String: Value] = ["account": "Personal", "mailbox": "INBOX"]
        for extra: [String: Value] in [
            ["from_date": "2026-02-30"], ["from_date": "2026-08-12", "to_date": "2026-08-11"], ["unlisted": 1],
            ["limit": "many"], ["read_status": "yes"],
        ] {
            let result = await call(ToolCatalog.searchName, base.merging(extra) { $1 }, store: store)
            #expect(result.isError)
        }
        #expect(store.mailRequests == 0)
    }
}
