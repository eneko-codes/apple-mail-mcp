import Foundation
import Testing

@testable import MailMCPCore

@Suite("Messages are named before they are touched, and what Mail did is read back")
struct ReadBackTests {

    private func inbox(_ identifier: Int) -> EmailID { EmailID(account: "Personal", mailbox: "INBOX", messageID: identifier) }

    private func prepareMessage(_ connection: FakeMailConnection, source: Specifier, id: Int, subject: String, sender: String) {
        let reference = Invented.prepareMessage(connection, id: id, in: source)
        let values: [(Code, EventValue)] = [
            ("ID  ", .integer(id)), ("subj", .text(subject)), ("sndr", .text(sender)), ("isrd", .boolean(true)),
            ("rdrc", .date(Date(timeIntervalSince1970: 1_800_000_000))),
        ]
        for (code, value) in values { connection.answer("get \(describe(reference)).\(code)", value) }
    }

    @Test("A message is named by its subject, sender and date, and one that is gone is nil, never an invented name")
    func summaries() async throws {
        let connection = FakeMailConnection()
        let source = Invented.prepareMailbox(connection)
        prepareMessage(connection, source: source, id: 1, subject: "Quarterly figures", sender: "Ana Example <ana@example.invalid>")
        connection.answer(Invented.whoseID(MailTerms.message, 2, in: source), .list([]))
        let found = try await Invented.store(connection).summaries(of: [inbox(1), inbox(2)])
        #expect(found.count == 2)
        let first = try #require(found[0])
        #expect(first.subject == "Quarterly figures" && first.sender == "Ana Example <ana@example.invalid>" && first.id == inbox(1))
        #expect(first.dateReceived == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(found[1] == nil)
    }

    @Test("A mailbox that does not exist names none of its messages, and nothing is sent that changes anything")
    func absentMailbox() async throws {
        let connection = FakeMailConnection()
        _ = Invented.prepareMailbox(connection)
        let other = EmailID(account: "Personal", mailbox: "Nowhere", messageID: 1)
        let found = try await Invented.store(connection).summaries(of: [other])
        #expect(found == [nil])
        #expect(connection.sentVerbs(["move", "delete", "duplicate", "set", "make"]).isEmpty)
    }

    private func prepareMove(_ connection: FakeMailConnection) -> (source: Specifier, destination: Specifier) {
        let source = Invented.prepareMailbox(connection)
        let destination = Invented.prepareMailbox(connection, name: "Archive")
        for identifier in [1, 2] { _ = Invented.prepareMessage(connection, id: identifier, in: source) }
        return (source, destination)
    }

    @Test("A move is read back from the message counts of both mailboxes")
    func moveIsReadBack() async throws {
        let connection = FakeMailConnection()
        let (source, destination) = prepareMove(connection)
        connection.answers("count \(describe(source))", [.integer(5), .integer(3)])
        connection.answers("count \(describe(destination))", [.integer(2), .integer(4)])
        let outcome = try await Invented.store(connection).moveMessages(
            [inbox(1), inbox(2)], toAccount: "Personal", toMailbox: "Archive")
        #expect(outcome.processed == 2)
        #expect(outcome.readBack == ReadBack(settled: true, removedFromSource: 2, addedToDestination: 2))
    }

    @Test("A copy is read back from the destination alone, and a delete from the source alone")
    func copyAndDeleteAreReadBack() async throws {
        let connection = FakeMailConnection()
        let (source, destination) = prepareMove(connection)
        connection.answers("count \(describe(source))", [.integer(5), .integer(3)])
        connection.answers("count \(describe(destination))", [.integer(2), .integer(4)])
        let store = Invented.store(connection)
        let copied = try await store.duplicateMessages([inbox(1), inbox(2)], toAccount: "Personal", toMailbox: "Archive")
        #expect(copied.readBack == ReadBack(settled: true, removedFromSource: nil, addedToDestination: 2))
        connection.answers("count \(describe(source))", [.integer(5), .integer(4)])
        let deleted = try await store.deleteMessages([inbox(1)])
        #expect(deleted.readBack == ReadBack(settled: true, removedFromSource: 1, addedToDestination: nil))
    }

    @Test("A count that never shows the change is not claimed: the read-back says it did not settle, after the time allowed and no longer")
    func unsettledReadBack() async throws {
        let connection = FakeMailConnection()
        let (source, destination) = prepareMove(connection)
        connection.answers("count \(describe(source))", [.integer(5)])
        connection.answers("count \(describe(destination))", [.integer(2)])
        let outcome = try await Invented.store(connection, settleLimit: .milliseconds(40)).moveMessages(
            [inbox(1), inbox(2)], toAccount: "Personal", toMailbox: "Archive")
        #expect(outcome.processed == 2)
        #expect(outcome.readBack == ReadBack(settled: false, removedFromSource: 0, addedToDestination: 0))
    }

    @Test("A count Mail will not give leaves the outcome without a read-back, and the move is still reported")
    func unreadableReadBack() async throws {
        let connection = FakeMailConnection()
        _ = prepareMove(connection)
        let outcome = try await Invented.store(connection).moveMessages(
            [inbox(1)], toAccount: "Personal", toMailbox: "Archive")
        #expect(outcome.processed == 1 && outcome.readBack == nil)
    }

    @Test("A move into the mailbox the message is in is not read back, because its count cannot change")
    func sameMailbox() async throws {
        let connection = FakeMailConnection()
        let source = Invented.prepareMailbox(connection)
        _ = Invented.prepareMessage(connection, id: 1, in: source)
        connection.answers("count \(describe(source))", [.integer(5)])
        let outcome = try await Invented.store(connection).moveMessages([inbox(1)], toAccount: "Personal", toMailbox: "INBOX")
        #expect(outcome.processed == 1 && outcome.readBack == nil)
    }

    @Test("A row Mail will not read is counted and the other rows come back")
    func oneRowNeverTakesThePageDown() async throws {
        let box = MessagePaging.OpenedMailbox(
            count: 3,
            dateReceived: { Date(timeIntervalSince1970: Double($0)) },
            fields: { position in
                if position == 1 { throw ToolError.readFailed(property: "subject", number: -10000, detail: nil) }
                return MessagePaging.Fields(
                    id: position + 1, subject: "S\(position)", sender: "a@example.invalid", isRead: true,
                    dateReceived: Date(timeIntervalSince1970: Double(position)))
            })
        let page = try await MessagePaging.page(of: box, account: "Personal", name: "INBOX", offset: 0, limit: 3, isPastDeadline: { false })
        #expect(page.rows.count == 2 && page.unreadable == 1 && page.firstProblem == "subject (error -10000)")
        #expect(page.stopped == nil)
    }
}
