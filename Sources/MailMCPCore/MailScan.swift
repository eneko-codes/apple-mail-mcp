import Foundation

/// The policy of one search: which mailboxes to open, in what order to read them, what
/// matches, and where to stop.
///
/// It sends no Apple event. Each mailbox is reached through an `OpenedMailbox`, so the real
/// store hands in the bridge and the tests hand in invented mailboxes, and both run the
/// same rules.
public enum MailScan {

    /// An account and the names of its mailboxes, all a search needs to choose where to look.
    public struct Account: Sendable, Equatable {
        public var name: String
        public var mailboxes: [String]

        public init(name: String, mailboxes: [String]) {
            self.name = name
            self.mailboxes = mailboxes
        }
    }

    /// One mailbox of one account.
    public struct Target: Sendable, Hashable {
        public var account: String
        public var mailbox: String

        public init(account: String, mailbox: String) {
            self.account = account
            self.mailbox = mailbox
        }
    }

    /// The fields of one message a search reads besides its date.
    public struct Fields: Sendable, Equatable {
        public var id: Int
        public var subject: String
        public var sender: String
        public var isRead: Bool

        public init(id: Int, subject: String, sender: String, isRead: Bool) {
            self.id = id
            self.subject = subject
            self.sender = sender
            self.isRead = isRead
        }
    }

    /// Thrown by a read when the mailbox no longer holds a message at that index: it lost
    /// messages after it was counted. The walk of that mailbox ends there.
    public struct MailboxShrank: Error, Equatable {
        public init() {}
    }

    /// One mailbox, already narrowed by the store to the dates and the read state asked
    /// for, read one index at a time. Indexes run from 0 in Mail's order, which may put the
    /// newest message at either end.
    public struct OpenedMailbox {
        public var count: Int
        public var dateReceived: (Int) throws -> Date
        public var fields: (Int) throws -> Fields

        public init(count: Int, dateReceived: @escaping (Int) throws -> Date, fields: @escaping (Int) throws -> Fields) {
            self.count = count
            self.dateReceived = dateReceived
            self.fields = fields
        }
    }

    /// "Archive 2" before "Archive 10", ignoring case: the order `mail_list_accounts` lists
    /// accounts and mailboxes in, and the order a search opens them. Names that differ only
    /// in case, or not at all, keep the order Mail gave them in.
    public static func listed<Item>(_ items: [Item], by name: (Item) -> String) -> [Item] {
        items.enumerated().sorted { lhs, rhs in
            let order = name(lhs.element).compare(name(rhs.element), options: [.caseInsensitive, .numeric])
            return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
        }.map(\.element)
    }

    /// Where one opened mailbox is in its walk from the newest end.
    private struct Cursor {
        var target: Target
        var mailbox: OpenedMailbox
        var index: Int
        var step: Int
        var remaining: Int
        var date: Date
    }

    /// Opens the mailboxes that `account` and `mailbox` select, in the order
    /// `mail_list_accounts` lists them, and reads their messages newest first across all
    /// of them, until every one is read, `scanCeiling` messages have been looked at or
    /// `isPastDeadline` answers true.
    ///
    /// Opening a mailbox is one count and, when it holds two or more messages, the date at
    /// each end, which says which end is the newest. Then the newest unread end of all the
    /// mailboxes is read, one message at a time, so the messages looked at are the newest
    /// of everything selected and no mailbox gets its own share of the ceiling. The deadline
    /// is checked before every read. A mailbox never opened, or a message never read,
    /// counts as stopped, because it may hold matches. A mailbox that lost messages after
    /// it was counted ends its own walk there, and the others go on.
    public static func run(
        accounts: [Account], query: String?, account: String?, mailbox: String?,
        scanCeiling: Int, isPastDeadline: () -> Bool,
        open: (Target) throws -> OpenedMailbox
    ) throws -> MessageScan {
        let selected = listed(accounts.filter { account == nil || $0.name == account }, by: \.name)
            .flatMap { entry in
                listed(entry.mailboxes, by: { $0 }).filter { name in
                    mailbox.map { name.localizedCaseInsensitiveCompare($0) == .orderedSame } ?? true
                }.map { Target(account: entry.name, mailbox: $0) }
            }

        var cursors: [Cursor] = []
        var opened = 0
        var stopped: MessageScan.Stop?
        // Set when a mailbox shrank; the others are still read, and the result says it is
        // not everything unless a ceiling or the deadline says so first.
        var changed = false

        opening: for target in selected {
            if isPastDeadline() {
                stopped = .timeLimit
                break
            }
            let box = try open(target)
            opened += 1
            guard box.count > 0 else { continue }
            var ends: [Date] = []
            for index in Set([0, box.count - 1]).sorted() {
                if isPastDeadline() {
                    stopped = .timeLimit
                    break opening
                }
                do {
                    ends.append(try box.dateReceived(index))
                } catch is MailboxShrank {
                    changed = true
                    continue opening
                }
            }
            if box.count == 1 {
                cursors.append(Cursor(target: target, mailbox: box, index: 0, step: 1, remaining: 1, date: ends[0]))
                continue
            }
            let newestLast = ends[1] > ends[0]
            cursors.append(
                Cursor(
                    target: target, mailbox: box, index: newestLast ? box.count - 1 : 0,
                    step: newestLast ? -1 : 1, remaining: box.count, date: max(ends[0], ends[1])))
        }

        var matches: [MessageSummary] = []
        var scanned = 0
        while stopped == nil, !cursors.isEmpty {
            // The newest end of all; a tie goes to the mailbox listed first.
            var next = 0
            for position in cursors.indices.dropFirst() where cursors[position].date > cursors[next].date {
                next = position
            }
            if scanned >= scanCeiling {
                stopped = .scanCeiling
                break
            }
            if isPastDeadline() {
                stopped = .timeLimit
                break
            }
            let cursor = cursors[next]
            let fields: Fields
            do {
                fields = try cursor.mailbox.fields(cursor.index)
            } catch is MailboxShrank {
                changed = true
                cursors.remove(at: next)
                continue
            }
            scanned += 1
            if Self.matches(fields, query: query) {
                matches.append(
                    MessageSummary(
                        id: EmailID(account: cursor.target.account, mailbox: cursor.target.mailbox, messageID: fields.id),
                        subject: fields.subject.isEmpty ? "(no subject)" : fields.subject,
                        sender: fields.sender, dateReceived: cursor.date, isRead: fields.isRead,
                        mailbox: cursor.target.mailbox))
            }

            guard cursor.remaining > 1 else {
                cursors.remove(at: next)
                continue
            }
            // The date of the next message is read only when one more message may still be
            // looked at, so a search that has spent its ceiling reads nothing more.
            if scanned >= scanCeiling {
                stopped = .scanCeiling
                break
            }
            if isPastDeadline() {
                stopped = .timeLimit
                break
            }
            cursors[next].index += cursor.step
            cursors[next].remaining -= 1
            do {
                cursors[next].date = try cursor.mailbox.dateReceived(cursors[next].index)
            } catch is MailboxShrank {
                changed = true
                cursors.remove(at: next)
            }
        }
        if stopped == nil, changed { stopped = .mailboxChanged }
        return MessageScan(
            matches: matches, scanned: scanned, stopped: stopped, mailboxesOpened: opened,
            mailboxesSelected: selected.count)
    }

    private static func matches(_ fields: Fields, query: String?) -> Bool {
        guard let query, !query.isEmpty else { return true }
        return fields.subject.localizedCaseInsensitiveContains(query)
            || fields.sender.localizedCaseInsensitiveContains(query)
    }

    /// Newest first. Two messages received in the same second are told apart by account,
    /// mailbox and Mail's own id, so the order has no ties and a page boundary falls in the
    /// same place on the next call.
    public static func precedes(_ lhs: MessageSummary, _ rhs: MessageSummary) -> Bool {
        if lhs.dateReceived != rhs.dateReceived { return lhs.dateReceived > rhs.dateReceived }
        return (lhs.id.account, lhs.id.mailbox, lhs.id.messageID)
            < (rhs.id.account, rhs.id.mailbox, rhs.id.messageID)
    }
}
