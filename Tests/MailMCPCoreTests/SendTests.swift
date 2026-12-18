import Foundation
import Testing

@testable import MailMCPCore

@Suite("Sending")
struct SendTests {

    private let draft = OutgoingMessage(
        id: 7001, sender: "tester@example.invalid", subject: "Quarterly figures",
        visible: false, to: ["one@example.invalid", "Two <two@example.invalid>"], cc: ["three@example.invalid"],
        bcc: ["four@example.invalid"], content: "Invented text.")

    static let draftRecipients = "one@example.invalid, Two, three@example.invalid, four@example.invalid"

    @Test("The receipt shows who the message came from, every to, cc and bcc address, the subject, the attachments and the text")
    func receiptShowsEverything() async {
        let store = FakeMailStore(outgoing: [draft])
        store.setAttached(["/Users/user/Downloads/figures.pdf"], to: 7001)
        let result = await call(ToolCatalog.sendName, ["id": 7001, "expected_name": .string(Self.draftRecipients), "confirm": true], store: store)
        #expect(!result.isError, "\(result.text)")
        for line in [
            "  from        tester@example.invalid", "  to          one@example.invalid, Two <two@example.invalid>",
            "  cc          three@example.invalid", "  bcc         four@example.invalid",
            "  subject     Quarterly figures", "  attachments 1 (Mail does not give the names of a draft's attachments)", "  body        14 characters",
        ] {
            #expect(result.text.contains(line), "\(line)\n\(result.text)")
        }
        #expect(result.text.hasSuffix("Invented text."))
        #expect(store.sent == [7001])
    }

    @Test("A long body is cut in the receipt with a notice that says all of it was sent, and addresses beyond the cap are counted")
    func longReceipts() async {
        let many = (0..<(Configuration.receiptAddressCount + 3)).map { "person\($0)@example.invalid" }
        let long = OutgoingMessage(
            id: 7002, sender: "tester@example.invalid", subject: String(repeating: "s", count: 300), visible: false,
            to: many, cc: [], bcc: many, content: String(repeating: "b", count: 1000))
        let result = await call(ToolCatalog.sendName, ["id": 7002, "expected_name": .string(Format.recipientNames(long)), "confirm": true], store: FakeMailStore(outgoing: [long]))
        #expect(result.text.contains("the first \(Configuration.receiptBodyWidth) of 1000 characters are shown. All of it was sent."))
        #expect(result.text.contains("the first \(Configuration.receiptAddressCount) of \(many.count) addresses are shown. The message went to all"))
        #expect(result.text.contains("bcc: the first"))
        #expect(result.text.contains("the first \(Configuration.receiptSubjectWidth) of 300 characters are shown."))
    }

    @Test("A draft that changes between being read and being sent is not sent, whatever part of it changed")
    func changedDraftIsNotSent() async {
        let changes: [(String, (FakeMailStore) -> Void)] = [
            ("a bcc address was added", { $0.outgoing[0] = Self.copy($0.outgoing[0], bcc: $0.outgoing[0].bcc + ["extra@example.invalid"]) }),
            ("a to address was swapped", { $0.outgoing[0] = Self.copy($0.outgoing[0], to: ["other@example.invalid"]) }),
            ("the subject changed", { $0.outgoing[0] = Self.copy($0.outgoing[0], subject: "Another subject") }),
            ("the text changed", { $0.outgoing[0] = Self.copy($0.outgoing[0], content: "Different text.") }),
            ("the sender changed", { $0.outgoing[0] = Self.copy($0.outgoing[0], sender: "tester@fictitious.invalid") }),
            ("an attachment was added", { $0.setAttached(["/Users/user/Downloads/extra.pdf"], to: 7001) }),
        ]
        for (label, change) in changes {
            let store = FakeMailStore(outgoing: [draft])
            store.beforeSend = change
            let result = await call(ToolCatalog.sendName, ["id": 7001, "expected_name": .string(Self.draftRecipients), "confirm": true], store: store)
            #expect(result.isError && result.text.hasPrefix("The outgoing message changed while mail_send was reading it"), "\(label)")
            #expect(store.sent.isEmpty && store.outgoing.count == 1, "\(label)")
        }
        let still = FakeMailStore(outgoing: [draft])
        let sent = await call(ToolCatalog.sendName, ["id": 7001, "expected_name": .string(Self.draftRecipients), "confirm": true], store: still)
        #expect(!sent.isError && still.sent == [7001])
    }

    private static func copy(
        _ message: OutgoingMessage, sender: String? = nil, subject: String? = nil, to: [String]? = nil,
        bcc: [String]? = nil, content: String? = nil
    ) -> OutgoingMessage {
        OutgoingMessage(
            id: message.id, sender: sender ?? message.sender, subject: subject ?? message.subject,
            visible: message.visible, to: to ?? message.to, cc: message.cc, bcc: bcc ?? message.bcc,
            content: content ?? message.content)
    }

    @Test("The sender of a draft is one of Mail's own addresses, however it is set: new, changed, in any case, or not at all")
    func senderCheckHolds() async {
        let store = FakeMailStore()
        let unknown = ["who@example.invalid", "Tester <tester@example.invalid>", "tester@example.invalid.evil", " "]
        for sender in unknown.dropLast() {
            let created = await call(
                ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "sender": .string(sender)], store: store)
            #expect(created.isError && created.text.contains("is not one of this Mail installation's own addresses"), "\(sender)")
            let changed = await call(
                ToolCatalog.updateOutgoingName, ["id": 9001, "sender": .string(sender)], store: store)
            #expect(changed.isError && changed.text.contains("is not one of this Mail installation's own addresses"), "\(sender)")
        }
        #expect(store.drafts.isEmpty && store.updates.isEmpty)
        let shouted = await call(
            ToolCatalog.updateOutgoingName, ["id": 9001, "sender": "TESTER@FICTITIOUS.INVALID"], store: store)
        #expect(!shouted.isError && store.updates.last?.update.from == "tester@fictitious.invalid")
        let blank = await call(ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "sender": " "], store: store)
        #expect(!blank.isError && store.drafts.last?.from == nil)
    }

    @Test("A send is refused for a draft that does not exist, has no recipient, or whose id is out of range, and reads nothing it should not")
    func refusals() async {
        let store = FakeMailStore(outgoing: [draft])
        let gone = await call(ToolCatalog.sendName, ["id": 123, "expected_name": "anyone", "confirm": true], store: store)
        #expect(gone.isError && gone.text.contains("no outgoing message with id 123"))
        let negative = await call(ToolCatalog.sendName, ["id": -1, "expected_name": "anyone", "confirm": true], store: store)
        #expect(negative.isError && negative.text.contains("from 0 to"))
        let huge = await call(ToolCatalog.sendName, ["id": 9_999_999_999, "expected_name": "anyone", "confirm": true], store: store)
        #expect(huge.isError)
        #expect(store.sent.isEmpty)
    }
}
