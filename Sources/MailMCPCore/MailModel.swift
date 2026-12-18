import Foundation

public struct EmailID: Sendable, Equatable, Hashable {
    public let account: String
    public let mailbox: String
    public let messageID: Int

    public init(account: String, mailbox: String, messageID: Int) {
        self.account = account
        self.mailbox = mailbox
        self.messageID = messageID
    }

    public var encoded: String {
        [account, mailbox].map(Self.escaped).joined(separator: "/") + "/" + String(messageID)
    }

    private static func escaped(_ name: String) -> String {
        name.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "/", with: "%2F")
    }

    private static func unescaped(_ text: Substring) -> String? {
        var result = ""
        var rest = text[...]
        while let mark = rest.firstIndex(of: "%") {
            result += rest[..<mark]
            let code = rest[rest.index(after: mark)...].prefix(2)
            switch code {
            case "25": result += "%"
            case "2F": result += "/"
            default: return nil
            }
            rest = rest[rest.index(mark, offsetBy: 3)...]
        }
        return result + rest
    }

    public static func decode(_ raw: String) -> EmailID? {
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[2].isEmpty, parts[2].allSatisfy({ $0.isASCII && $0.isNumber }),
            let number = Int(parts[2]), number > 0,
            let account = unescaped(parts[0]), let mailbox = unescaped(parts[1]),
            !account.isEmpty, !mailbox.isEmpty
        else { return nil }
        return EmailID(account: account, mailbox: mailbox, messageID: number)
    }
}

public struct AccountInfo: Sendable, Equatable {
    public let name: String
    public let addresses: [String]

    public init(name: String, addresses: [String]) {
        self.name = name
        self.addresses = addresses
    }
}

public struct MailboxInfo: Sendable, Equatable, Hashable {
    public let account: String
    public let name: String
    public let unreadCount: Int

    public init(account: String, name: String, unreadCount: Int) {
        self.account = account
        self.name = name
        self.unreadCount = unreadCount
    }
}

public struct MessageSummary: Sendable, Equatable {
    public let id: EmailID
    public let subject: String
    public let sender: String
    public let dateReceived: Date
    public let isRead: Bool
    public let mailbox: String

    public init(
        id: EmailID, subject: String, sender: String, dateReceived: Date, isRead: Bool,
        mailbox: String
    ) {
        self.id = id
        self.subject = subject
        self.sender = sender
        self.dateReceived = dateReceived
        self.isRead = isRead
        self.mailbox = mailbox
    }
}

public struct MessageDetail: Sendable, Equatable {
    public let id: EmailID
    public let subject: String
    public let sender: String
    public let recipients: [String]
    public let ccRecipients: [String]
    public let replyTo: String?
    public let dateSent: Date
    public let dateReceived: Date
    public let isRead: Bool
    public let mailbox: String
    public let account: String
    public let rfcMessageID: String?
    public let body: String
    public let unreadable: [String: Int]

    public init(
        id: EmailID, subject: String, sender: String, recipients: [String],
        ccRecipients: [String], replyTo: String?, dateSent: Date, dateReceived: Date,
        isRead: Bool, mailbox: String, account: String, rfcMessageID: String?, body: String,
        unreadable: [String: Int] = [:]
    ) {
        self.unreadable = unreadable
        self.id = id
        self.subject = subject
        self.sender = sender
        self.recipients = recipients
        self.ccRecipients = ccRecipients
        self.replyTo = replyTo
        self.dateSent = dateSent
        self.dateReceived = dateReceived
        self.isRead = isRead
        self.mailbox = mailbox
        self.account = account
        self.rfcMessageID = rfcMessageID
        self.body = body
    }
}

public struct MessageQuery: Sendable, Equatable {
    public var account: String
    public var mailbox: String
    public var subject: String?
    public var sender: String?
    public var from: Date?
    public var to: Date?
    public var readStatus: Bool?

    public init(
        account: String, mailbox: String, subject: String? = nil, sender: String? = nil,
        from: Date? = nil, to: Date? = nil, readStatus: Bool? = nil
    ) {
        self.account = account
        self.mailbox = mailbox
        self.subject = subject
        self.sender = sender
        self.from = from
        self.to = to
        self.readStatus = readStatus
    }
}

public struct MessagePage: Sendable, Equatable {

    public enum Stop: Sendable, Equatable {
        case timeLimit
        case mailboxChanged
    }

    public let rows: [MessageSummary]
    public let total: Int
    public let stopped: Stop?
    public let unreadable: Int
    public let firstProblem: String?

    public init(
        rows: [MessageSummary], total: Int, stopped: Stop? = nil, unreadable: Int = 0, firstProblem: String? = nil
    ) {
        self.rows = rows
        self.total = total
        self.stopped = stopped
        self.unreadable = unreadable
        self.firstProblem = firstProblem
    }
}

public struct ReadBack: Sendable, Equatable {
    public let settled: Bool
    public let removedFromSource: Int?
    public let addedToDestination: Int?

    public init(settled: Bool, removedFromSource: Int?, addedToDestination: Int?) {
        self.settled = settled
        self.removedFromSource = removedFromSource
        self.addedToDestination = addedToDestination
    }
}

public struct BatchOutcome: Sendable, Equatable {
    public let processed: Int
    public let missing: [EmailID]
    public let readBack: ReadBack?

    public init(processed: Int, missing: [EmailID], readBack: ReadBack? = nil) {
        self.processed = processed
        self.missing = missing
        self.readBack = readBack
    }
}

public struct OutgoingMessage: Sendable, Equatable {
    public let id: Int
    public let sender: String
    public let subject: String
    public let visible: Bool
    public let to: [String]
    public let cc: [String]
    public let bcc: [String]
    public let content: String?

    public init(
        id: Int, sender: String, subject: String, visible: Bool, to: [String], cc: [String],
        bcc: [String], content: String?
    ) {
        self.id = id
        self.sender = sender
        self.subject = subject
        self.visible = visible
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.content = content
    }
}

public struct OutgoingDraft: Sendable, Equatable {
    public var to: [String]
    public var cc: [String]
    public var bcc: [String]
    public var subject: String
    public var body: String
    public var from: String?
    public var visible: Bool
    public var save: Bool

    public init(
        to: [String] = [], cc: [String] = [], bcc: [String] = [], subject: String, body: String,
        from: String? = nil, visible: Bool = false, save: Bool = false
    ) {
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.body = body
        self.from = from
        self.visible = visible
        self.save = save
    }
}

public struct OutgoingUpdate: Sendable, Equatable {
    public var from: String?
    public var subject: String?
    public var content: String?
    public var visible: Bool?
    public var addTo: [String]
    public var addCc: [String]
    public var addBcc: [String]

    public init(
        from: String? = nil, subject: String? = nil, content: String? = nil, visible: Bool? = nil,
        addTo: [String] = [], addCc: [String] = [], addBcc: [String] = []
    ) {
        self.from = from
        self.subject = subject
        self.content = content
        self.visible = visible
        self.addTo = addTo
        self.addCc = addCc
        self.addBcc = addBcc
    }

    public var isEmpty: Bool {
        from == nil && subject == nil && content == nil && visible == nil && addTo.isEmpty
            && addCc.isEmpty && addBcc.isEmpty
    }
}

public enum ComposeCommand: Sendable, Equatable {
    case reply
    case replyToAll
    case forward
    case redirect
}

public struct SentReceipt: Sendable, Equatable {
    public let to: [String]
    public let cc: [String]
    public let bcc: [String]
    public let subject: String
    public let sender: String
    public let body: String
    public let attachmentCount: Int

    public init(_ message: OutgoingMessage, attachmentCount: Int) {
        self.init(
            to: message.to, cc: message.cc, bcc: message.bcc, subject: message.subject,
            sender: message.sender.isEmpty ? "(default account)" : message.sender,
            body: message.content ?? "", attachmentCount: attachmentCount)
    }

    public func ensureUnchanged(since expected: SentReceipt) throws {
        guard self == expected else { throw ToolError.draftChanged }
    }

    public init(
        to: [String], cc: [String], bcc: [String], subject: String, sender: String,
        body: String, attachmentCount: Int = 0
    ) {
        self.attachmentCount = attachmentCount
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.subject = subject
        self.sender = sender
        self.body = body
    }
}

public struct MessageListing: Sendable, Equatable {
    public let total: Int
    public let rows: [MessageSummary]
    public let unreadable: Int
    public let firstProblem: String?

    public init(total: Int, rows: [MessageSummary], unreadable: Int = 0, firstProblem: String? = nil) {
        self.total = total
        self.rows = rows
        self.unreadable = unreadable
        self.firstProblem = firstProblem
    }
}

public struct OutgoingListing: Sendable, Equatable {
    public let rows: [OutgoingMessage]
    public let unreadable: Int
    public let firstProblem: String?

    public init(rows: [OutgoingMessage], unreadable: Int = 0, firstProblem: String? = nil) {
        self.rows = rows
        self.unreadable = unreadable
        self.firstProblem = firstProblem
    }
}
