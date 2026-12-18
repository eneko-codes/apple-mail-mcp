import Foundation

public enum MessagePaging {

    public struct Fields: Sendable, Equatable {
        public var id: Int
        public var subject: String
        public var sender: String
        public var isRead: Bool
        public var dateReceived: Date

        public init(id: Int, subject: String, sender: String, isRead: Bool, dateReceived: Date) {
            self.id = id
            self.subject = subject
            self.sender = sender
            self.isRead = isRead
            self.dateReceived = dateReceived
        }
    }

    public struct MailboxShrank: Error, Equatable {
        public init() {}
    }

    public struct OpenedMailbox {
        public var count: Int
        public var dateReceived: (Int) async throws -> Date
        public var fields: (Int) async throws -> Fields

        public init(
            count: Int, dateReceived: @escaping (Int) async throws -> Date,
            fields: @escaping (Int) async throws -> Fields
        ) {
            self.count = count
            self.dateReceived = dateReceived
            self.fields = fields
        }
    }

    public static func listed<Item>(_ items: [Item], by name: (Item) -> String) -> [Item] {
        items.enumerated().sorted { lhs, rhs in
            let order = name(lhs.element).compare(name(rhs.element), options: [.caseInsensitive, .numeric])
            return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
        }.map(\.element)
    }

    public static func page(
        of mailbox: OpenedMailbox, account: String, name: String, offset: Int, limit: Int,
        isPastDeadline: () -> Bool
    ) async throws -> MessagePage {
        let count = mailbox.count
        guard count > 0, offset < count else { return MessagePage(rows: [], total: count) }

        var newestLast = false
        if count > 1 {
            do {
                let newest = try await mailbox.dateReceived(count - 1)
                let oldest = try await mailbox.dateReceived(0)
                newestLast = newest > oldest
            } catch is MailboxShrank {
                return MessagePage(rows: [], total: count, stopped: .mailboxChanged)
            }
        }

        var rows: [MessageSummary] = []
        var unreadable = 0
        var firstProblem: String?
        for position in offset..<min(count, offset + limit) {
            if isPastDeadline() {
                return MessagePage(
                    rows: rows, total: count, stopped: .timeLimit, unreadable: unreadable, firstProblem: firstProblem)
            }
            let fields: Fields
            do {
                fields = try await mailbox.fields(newestLast ? count - 1 - position : position)
            } catch is MailboxShrank {
                return MessagePage(
                    rows: rows, total: count, stopped: .mailboxChanged, unreadable: unreadable, firstProblem: firstProblem)
            } catch let problem as ToolError where problem.isOneRowUnreadable {
                unreadable += 1
                firstProblem = firstProblem ?? problem.brief
                continue
            }
            rows.append(
                MessageSummary(
                    id: EmailID(account: account, mailbox: name, messageID: fields.id),
                    subject: fields.subject.isEmpty ? "(no subject)" : fields.subject,
                    sender: fields.sender, dateReceived: fields.dateReceived, isRead: fields.isRead,
                    mailbox: name))
        }
        return MessagePage(rows: rows, total: count, unreadable: unreadable, firstProblem: firstProblem)
    }
}
