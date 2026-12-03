import Foundation
import Testing

@testable import MailMCPCore

/// Drives the tool layer end to end against `FakeMailStore`. No test in this file sends
/// an Apple event, so the suite runs with Mail closed and no mailbox touched — which is
/// the point.
@Suite("Tool dispatch")
struct MailToolsTests {

    // MARK: Catalogue

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    /// A received message is a record. Mail's dictionary offers delete, move, bounce,
    /// redirect, forward and reply; none of them may ever appear in this catalogue.
    @Test("No tool can delete, move or alter a received message")
    func mailboxIsAppendOnly() {
        let forbidden = ["delete", "move", "bounce", "redirect", "forward", "reply", "flag", "mark"]
        for tool in ToolCatalog.all() {
            for verb in forbidden {
                #expect(!tool.name.contains(verb), "\(tool.name) exposes '\(verb)'")
            }
        }
        let writes = ToolCatalog.all().filter { $0.annotations.readOnlyHint != true }
        #expect(writes.map(\.name) == [ToolCatalog.sendName], "mail_send must be the only write tool")
    }

    @Test("Annotations match what each tool actually does")
    func annotationsAreHonest() {
        for tool in ToolCatalog.all() {
            let isRead = tool.name != ToolCatalog.sendName
            #expect(tool.annotations.readOnlyHint == isRead, "\(tool.name)")
        }
        // A union `type` such as ["string", "null"] is dropped wholesale by Claude
        // Desktop's schema sanitiser, which hands the model a bare {} and turns an array
        // argument into a string on the way out. Found in the sibling contacts server,
        // where it made every list field unusable; kept here so it cannot arrive.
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

        // Sending is irreversible and outward-facing, which is what a client needs to
        // surface even though nothing is being deleted.
        #expect(ToolCatalog.send.annotations.destructiveHint == true)
    }

    // MARK: Identifiers

    @Test("A message id round-trips, including awkward mailbox names")
    func identifierRoundTrips() {
        for (account, mailbox) in [
            ("Work | Old", "Archive/2024"),
            ("Account ñ", "Old inbox ü"),
        ] {
            let id = EmailID(account: account, mailbox: mailbox, messageID: 42)
            let decoded = EmailID.decode(id.encoded)
            #expect(decoded == id, "\(account)/\(mailbox)")
        }
    }

    @Test("A hand-typed id is refused rather than misread")
    func handTypedIdentifierIsRefused() async {
        let result = await call("mail_get", ["id": .string("INBOX-101")])
        #expect(result.isError)
        #expect(result.text.hasPrefix("'INBOX-101' is not a message id from this server."))
    }

    // MARK: Availability

    @Test("Mail not running is reported, not treated as an empty mailbox")
    func notRunningIsExplained() async {
        let store = FakeMailStore(state: .notRunning)
        let result = await call("mail_search", store: store)
        #expect(result.isError)
        #expect(result.text.contains("not running"))
        // Launching an app on the owner's behalf is a side effect they did not ask for.
        #expect(result.text.contains("does not launch"))
    }

    @Test("Denied automation names the switch and where to find it")
    func deniedAutomationExplainsItself() async {
        let result = await call("mail_list_accounts", store: FakeMailStore(state: .automationDenied))
        #expect(result.isError)
        #expect(result.text.contains("Automation"))
        #expect(result.text.contains("apple-mail-mcp"))
    }

    @Test("mail_status reports while everything else is refusing")
    func statusWorksWhileDenied() async {
        let store = FakeMailStore(state: .automationDenied)
        let result = await call("mail_status", store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Mail automation: DENIED.\n"))
        #expect(result.text.contains("System Settings → Privacy & Security → Automation"))
        #expect(store.mailRequests == 0)
    }

    @Test("mail_status reports a ready Mail and the fixed sizes without asking Mail for anything")
    func statusReadsNoMail() async {
        let store = FakeMailStore()
        let result = await call("mail_status", store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Mail: RUNNING, automation permitted.\n"))
        #expect(result.text.contains(ScriptingBridgeMailStore.bundleIdentifier))
        #expect(store.mailRequests == 0, "mail_status must not send Mail an Apple event")
    }

    @Test("mail_status says what to do in every state that blocks a call")
    func statusExplainsEveryState() async {
        for state in [MailAvailability.notInstalled, .notRunning, .automationDenied, .consentNotGranted] {
            let result = await call("mail_status", store: FakeMailStore(state: state))
            #expect(!result.isError)
            #expect(result.text.hasSuffix(ToolError.availabilityMessage(state)), "\(state)")
        }
    }

    // MARK: Search

    @Test("Search lists newest first with unread marked")
    func searchListsNewestFirst() async {
        let result = await call("mail_search")
        #expect(!result.isError)
        let lines = result.text.split(separator: "\n").filter { $0.contains("id=") }
        #expect(lines.count == 3)
        #expect(lines[0].hasPrefix("   ") && lines[0].contains("Quarterly review agenda"))
        #expect(lines[1].hasPrefix("•  ") && lines[1].contains("Lunch on Friday?"))
        #expect(lines[2].hasPrefix("•  ") && lines[2].contains("Invoice for July"))
        #expect(result.text.contains("all mail"), "a search with no filter says it covers all mail")
    }

    @Test("Search echoes the filters it applied, and applies them")
    func searchEchoesScope() async {
        let result = await call(
            "mail_search",
            ["query": .string("invoice"), "mailbox": .string("INBOX"), "unread_only": .bool(true)])
        #expect(result.text.hasPrefix("1 message · 'invoice' · in INBOX · unread only\n"))
        #expect(result.text.contains("Invoice for July"))
    }

    @Test("A query matches the sender as well as the subject, ignoring case")
    func queryMatchesSender() async {
        let result = await call("mail_search", ["query": .string("AURORA")])
        #expect(result.text.contains("Lunch on Friday?"))
        #expect(!result.text.contains("Invoice for July"))
    }

    @Test("Bodies are not searched: a query found only in a body matches nothing")
    func bodyIsNotSearched() async {
        #expect(Fixtures.messages[0].body.contains("Long body"))
        let result = await call("mail_search", ["query": .string("Long body")])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("No messages match 'Long body'."))
    }

    @Test("An account must be written exactly as Mail names it")
    func accountNameIsExact() async {
        let result = await call("mail_search", ["account": .string("work")])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("No mailbox matches account work."))
    }

    @Test("unread_only narrows what is looked at, not only what is shown")
    func unreadOnlyNarrowsTheScan() async {
        let result = await call("mail_search", ["unread_only": .bool(true)])
        #expect(result.text.contains("Looked at 2 messages in 3 of 3 mailboxes."))
        #expect(!result.text.contains("Quarterly review agenda"))
    }

    @Test("An account filter keeps the search to that account")
    func accountFilterNarrows() async {
        let result = await call("mail_search", ["account": .string("Work")])
        #expect(result.text.contains("Quarterly review agenda"))
        #expect(!result.text.contains("Invoice for July") && !result.text.contains("Lunch on Friday?"))
        #expect(result.text.contains("in 1 of 1 mailbox."))
    }

    /// A ceiling that goes unmentioned reads as "this is everything". The fixture has
    /// more messages than `Configuration.scanCeiling`, so the fixed ceiling is what
    /// bites here — nothing in the test lowers it.
    @Test("Hitting the scan ceiling is announced before the data")
    func scanCeilingIsAnnounced() async {
        let result = await call("mail_search", store: FakeMailStore(messages: Fixtures.manyMessages))
        #expect(
            result.text.hasPrefix(
                "The scan stopped after \(Configuration.scanCeiling) messages; more may exist. Narrow by account, mailbox, from_date or to_date.\n"))
    }

    /// The empty case needs the notice too: "no matches" alone would imply the mailbox
    /// was exhausted, when the search actually stopped early.
    @Test("An empty result that hit the ceiling says so too")
    func emptyResultStillWarnsAboutCeiling() async {
        let result = await call(
            "mail_search", ["query": .string("nothingmatches")],
            store: FakeMailStore(messages: Fixtures.manyMessages))
        #expect(result.text.hasPrefix("The scan stopped after \(Configuration.scanCeiling) messages; more may exist."))
        #expect(result.text.contains("No messages match 'nothingmatches'."))
    }

    // MARK: Read

    @Test("A message longer than its window says so before the text")
    func longMessageIsAnnounced() async {
        let id = Fixtures.messages[0].id.encoded
        let result = await call("mail_get", ["id": .string(id), "max_characters": .int(200)])
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Message text: characters 1–200 of "))
        #expect(result.text.contains("Pass character_offset=200 for the rest."))
    }

    @Test("A message is returned with its facts, headers and body, and reading it asks Mail for that message only")
    func messageIsReadWhole() async {
        let message = MessageDetail(
            id: EmailID(account: "Personal", mailbox: "INBOX", messageID: 7), subject: "Invented subject",
            sender: "Aurora <aurora@madeup.invalid>", recipients: ["tester@example.invalid"],
            ccRecipients: ["basil@fictitious.invalid"], replyTo: "replies@fictitious.invalid",
            dateSent: Fixtures.date(2026, 8, 3, 9, 0), dateReceived: Fixtures.date(2026, 8, 3, 9, 15),
            isRead: false, mailbox: "INBOX", account: "Personal", rfcMessageID: "<7@fictitious.invalid>",
            body: "Invented body.")
        let store = FakeMailStore(messages: [message])
        let result = await call("mail_get", ["id": .string(message.id.encoded)], store: store)
        #expect(!result.isError)
        for line in [
            "  id       \(message.id.encoded)\n", "  mailbox  Personal / INBOX\n",
            "  sent     03 Aug 2026, 09:00\n", "  received 03 Aug 2026, 09:15\n", "  read     no\n",
            "\n\nInvented subject\n", "  from       Aurora <aurora@madeup.invalid>\n",
            "  to         tester@example.invalid\n", "  cc         basil@fictitious.invalid\n",
            "  reply-to   replies@fictitious.invalid\n", "  message-id <7@fictitious.invalid>\n",
        ] {
            #expect(result.text.contains(line), "\(line)")
        }
        #expect(result.text.hasSuffix("\n\nInvented body."))
        #expect(store.mailRequests == 1)
    }

    @Test("A message that fits its window carries no notice")
    func shortMessageIsNotFlagged() async {
        let id = Fixtures.messages[1].id.encoded
        let result = await call("mail_get", ["id": .string(id)])
        #expect(result.text.hasPrefix("Message\n"))
        #expect(!result.text.contains("Message text: characters"))
        #expect(result.text.contains("Invented body text."))
    }

    @Test("An id that no longer resolves explains why")
    func missingMessageIsExplained() async {
        let id = EmailID(account: "Personal", mailbox: "INBOX", messageID: 9999).encoded
        let result = await call("mail_get", ["id": .string(id)])
        #expect(result.isError)
        #expect(result.text.hasPrefix("No message found for id '\(id)'."))
    }

    // MARK: Send — the irreversible one

    @Test("Send without confirm=true delivers nothing")
    func sendRequiresConfirmation() async {
        let store = FakeMailStore()
        let result = await call(
            "mail_send",
            [
                "to": .array([.string("someone@example.invalid")]),
                "subject": .string("Hello"), "body": .string("Text"),
            ], store: store)
        #expect(result.isError)
        #expect(result.text.hasPrefix("mail_send requires confirm=true."))
        #expect(store.sent.isEmpty, "nothing may leave the machine without confirm")

        let declined = await call(
            "mail_send",
            [
                "to": .array([.string("someone@example.invalid")]),
                "subject": .string("Hello"), "body": .string("Text"), "confirm": .bool(false),
            ], store: store)
        #expect(declined.isError && declined.text.hasPrefix("mail_send requires confirm=true."))
        #expect(store.sent.isEmpty)
    }

    @Test("Send with no recipients delivers nothing")
    func sendNeedsRecipients() async {
        let store = FakeMailStore()
        let result = await call(
            "mail_send",
            [
                "to": .array([]), "subject": .string("Hello"), "body": .string("Text"),
                "confirm": .bool(true),
            ], store: store)
        #expect(result.isError)
        #expect(result.text == "mail_send needs at least one address in 'to'.")
        #expect(store.sent.isEmpty)
    }

    /// The mistake worth catching before an irreversible send: a name where an address
    /// was meant.
    @Test("An implausible address is refused before anything is sent")
    func badAddressStopsTheSend() async {
        for bad in [
            "Aurora Fakeperson", "aurora@", "@madeup.invalid", "a@@madeup.invalid", "aurora@invalid",
            "aurora@.madeup.invalid", "aurora@madeup.invalid.", "au rora@madeup.invalid", "Aurora <aurora@invalid>",
        ] {
            let store = FakeMailStore()
            let result = await call(
                "mail_send",
                [
                    "to": .array([.string(bad)]), "subject": .string("Hello"),
                    "body": .string("Text"), "confirm": .bool(true),
                ], store: store)
            #expect(result.isError, "\(bad) should be refused")
            #expect(result.text.hasPrefix("'\(bad)' does not look like an email address."), "\(bad)")
            #expect(result.text.contains("exactly one @"), "\(bad)")
            #expect(store.sent.isEmpty, "\(bad) must not be sent")
        }
    }

    /// Mail accepts an unknown `sender` and quietly substitutes the default account, so
    /// an unvalidated typo would send under the wrong identity and report success.
    @Test("A from address Mail does not own is refused before anything is sent")
    func unknownSenderStopsTheSend() async {
        let store = FakeMailStore()
        let result = await call(
            "mail_send",
            [
                "from": .string("someone.else@example.invalid"),
                "to": .array([.string("someone@example.invalid")]),
                "subject": .string("Hello"), "body": .string("Text"), "confirm": .bool(true),
            ], store: store)
        #expect(result.isError)
        #expect(result.text.contains("tester@example.invalid"), "it must list the real addresses")
        #expect(store.sent.isEmpty)
    }

    @Test("A known from address is passed through in the spelling Mail knows")
    func knownSenderIsCarried() async {
        let store = FakeMailStore()
        let result = await call(
            "mail_send",
            [
                "from": .string("TESTER@Example.Invalid"),
                "to": .array([.string("someone@example.invalid")]),
                "subject": .string("Hello"), "body": .string("Text"), "confirm": .bool(true),
            ], store: store)
        #expect(!result.isError)
        #expect(store.sent.first?.from == "tester@example.invalid")
    }

    @Test("Omitting from leaves the choice to Mail")
    func absentSenderStaysAbsent() async {
        let store = FakeMailStore()
        _ = await call(
            "mail_send",
            [
                "to": .array([.string("someone@example.invalid")]),
                "subject": .string("Hello"), "body": .string("Text"), "confirm": .bool(true),
            ], store: store)
        #expect(store.sent.first?.from == nil)
    }

    @Test("Plausible address forms are accepted")
    func goodAddressesPass() {
        for good in ["a@b.invalid", "Aurora Fakeperson <aurora@madeup.invalid>"] {
            #expect(Arguments.isPlausibleAddress(good), "\(good) should be accepted")
        }
    }

    /// A bad address must be reported even when confirm was forgotten, so the caller
    /// does not fix one problem and then discover the other.
    @Test("Validation runs before the confirm check")
    func validationPrecedesConfirmation() async {
        let result = await call(
            "mail_send",
            [
                "to": .array([.string("not an address")]), "subject": .string("Hello"),
                "body": .string("Text"),
            ])
        #expect(result.text.contains("does not look like an email address"))
    }

    @Test("A confirmed send reports every address it went to, including bcc")
    func sendReceiptIsComplete() async {
        let store = FakeMailStore()
        let result = await call(
            "mail_send",
            [
                "to": .array([.string("aurora@madeup.invalid")]),
                "cc": .array([.string("basil@fictitious.invalid")]),
                "bcc": .array([.string("cecily@madeup.invalid")]),
                "subject": .string("Subject line"), "body": .string("Body text"),
                "confirm": .bool(true),
            ], store: store)
        #expect(!result.isError)
        #expect(store.sent.count == 1)
        #expect(result.text.contains("cannot be recalled"))
        #expect(result.text.contains("aurora@madeup.invalid"))
        #expect(result.text.contains("basil@fictitious.invalid"))
        #expect(result.text.contains("cecily@madeup.invalid"), "bcc must appear in the receipt")
    }

    @Test("Sending is refused outright when Mail is unavailable")
    func sendRefusedWhenUnavailable() async {
        let store = FakeMailStore(state: .automationDenied)
        let result = await call(
            "mail_send",
            [
                "to": .array([.string("aurora@madeup.invalid")]), "subject": .string("S"),
                "body": .string("B"), "confirm": .bool(true),
            ], store: store)
        #expect(result.isError)
        #expect(result.text == ToolError.availabilityMessage(.automationDenied))
        #expect(store.sent.isEmpty)
    }

    @Test("An unknown tool name is refused")
    func unknownToolIsRefused() async {
        let result = await call("delete_mailbox")
        #expect(result.isError)
        #expect(result.text == "'delete_mailbox' is not a tool of this server.")
    }

    /// A misspelt filter that were ignored would widen the search and look like an answer.
    @Test("An argument a tool does not take is refused with the ones it takes, before Mail is asked")
    func unknownArgumentIsRefused() async {
        let store = FakeMailStore()
        let search = await call("mail_search", ["mailbx": .string("INBOX")], store: store)
        #expect(search.isError)
        #expect(
            search.text
                == "'mailbx' is not an argument of mail_search. It takes: account, from_date, limit, mailbox, offset, query, to_date, unread_only.")
        let status = await call("mail_status", ["verbose": .bool(true)], store: store)
        #expect(status.isError && status.text == "'verbose' is not an argument of mail_status. It takes no arguments.")
        let send = await call(
            "mail_send",
            ["to": ["someone@example.invalid"], "subject": "Hello", "body": "Text", "confirm": true, "attachments": ["a"]],
            store: store)
        #expect(send.isError && send.text.hasPrefix("'attachments' is not an argument of mail_send."))
        #expect(store.mailRequests == 0 && store.sent.isEmpty)
    }

    /// Observed live: refusing while consent is merely pending meant the Automation
    /// dialog never appeared, because macOS only shows it when a real Apple event is
    /// sent — so the permission could never be granted at all.
    @Test("A pending consent lets the call through so the dialog can appear")
    func pendingConsentDoesNotBlock() {
        #expect(MailAvailability.consentNotGranted.blocksCalls == false)
        #expect(MailAvailability.ready.blocksCalls == false)
    }

    /// Everything that cannot be fixed by showing a dialog must still be refused,
    /// notably "not running": sending an event would launch Mail on the owner's behalf.
    @Test("States a dialog cannot resolve still block")
    func unresolvableStatesBlock() {
        for state in [
            MailAvailability.notInstalled, .notRunning, .automationDenied,
        ] {
            #expect(state.blocksCalls, "\(state) must block")
        }
    }
}
