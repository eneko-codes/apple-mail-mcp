import Foundation
import Testing

@testable import MailMCPCore

@Suite("An account's password")
struct PasswordTests {

    private static let secret = "hunter2-invented-secret"

    private func storeHoldingPasswords() -> FakeMailStore {
        let store = FakeMailStore()
        store.objects[.account("Personal")] = [
            "account type": .choice("imap"), "name": .text("Personal"), "server name": .text("imap.example.invalid"),
            "password": .text(Self.secret), "macp": .text(Self.secret),
        ]
        store.objects[.smtpServer("Outgoing")] = ["name": .text("Outgoing"), "password": .text(Self.secret)]
        store.setList(.smtpServer, in: nil, [
            ["name": .text("Outgoing"), "server name": .text("smtp.example.invalid"), "port": .integer(587),
             "user name": .text("tester"), "enabled": .boolean(true), "password": .text(Self.secret)]
        ])
        store.setList(.account, in: nil, [["name": .text("Personal"), "password": .text(Self.secret)]])
        return store
    }

    @Test("No tool returns it, though the store holds it under any property name, in a listing or in a single read")
    func neverReturned() async {
        let store = storeHoldingPasswords()
        let reads: [(String, [String: Value])] = [
            (ToolCatalog.getAccountName, ["account": "Personal"]),
            (ToolCatalog.accountsName, [:]), (ToolCatalog.listSMTPServersName, [:]),
            (ToolCatalog.getApplicationName, [:]), (ToolCatalog.mailboxesName, [:]),
        ]
        for (name, arguments) in reads {
            let result = await call(name, arguments, store: store)
            #expect(!result.text.contains(Self.secret), "\(name)")
            #expect(!result.text.lowercased().contains("password"), "\(name)")
        }
        let changed = await call(
            ToolCatalog.updateAccountName, ["account": "Personal", "full_name": "A Person"], store: store)
        #expect(!changed.text.contains(Self.secret))
    }

    @Test("No tool takes it, whatever it is called, and a refusal never repeats a value")
    func neverTaken() async {
        let store = storeHoldingPasswords()
        let spellings = ["password", "account_password", "smtp_password", "macp", "Password", "new_password", "accountPassword"]
        for tool in ToolCatalog.all() {
            for spelling in spellings {
                var arguments: [String: Value] = [spelling: .string(Self.secret)]
                if tool.name == ToolCatalog.updateAccountName { arguments["account"] = "Personal" }
                let result = await call(tool.name, arguments, store: store)
                #expect(result.isError, "\(tool.name) \(spelling)")
                #expect(result.text.hasPrefix("'\(spelling)' is not an argument of \(tool.name)"), "\(tool.name): \(result.text)")
                #expect(!result.text.contains(Self.secret), "\(tool.name) \(spelling)")
            }
        }
        #expect(store.written.isEmpty && store.mailRequests == 0)
    }

    @Test("Its property is in no specification, no schema, no enumeration and no code this server sends")
    func noBindingExists() {
        let everything: [PropertySpec] =
            Properties.application + Properties.everyAccountProperty + Properties.smtpServer + Properties.mailbox
            + Properties.messageFacts + Properties.attachment + Properties.rule + Properties.ruleCondition + Properties.signature
            + Properties.messageViewer + [Properties.messageSource, Properties.messageHeaders, Properties.outgoingSignature]
        #expect(everything.count > 100)
        #expect(!everything.contains { $0.code == "macp" || $0.name.lowercased().contains("password") || $0.argument.contains("password") })
        for object in [MailObject.account("a"), .smtpServer("s"), .application, .mailbox(account: "a", name: "b"), .rule("r"), .signature("s")] {
            #expect(!Properties.specs(for: object).contains { $0.code == "macp" })
        }
    }
}
