import Foundation

public struct CommandTerm: Sendable {
    public let name: String
    public let eventClass: Code
    public let eventID: Code
    public let parameters: [String: Code]

    init(_ name: String, _ eventClass: Code, _ eventID: Code, parameters: [String: Code] = [:]) {
        self.name = name
        self.eventClass = eventClass
        self.eventID = eventID
        self.parameters = parameters
    }

    public func parameter(_ parameterName: String) -> Code {
        guard let code = parameters[parameterName] else {
            preconditionFailure("the command '\(name)' has no parameter '\(parameterName)'")
        }
        return code
    }

    public func event(
        direct: EventValue? = nil, _ fields: [(String, EventValue)] = [], subject: Specifier? = nil
    ) -> ScriptEvent {
        ScriptEvent(
            eventClass, eventID, direct: direct, fields.map { RecordField(parameter($0.0), $0.1) }, subject: subject)
    }
}

public struct PropertyTerm: Sendable {

    public enum Kind: Sendable, Equatable {
        case text
        case textList
        case integer
        case boolean
        case date
        case file
        case richText
        case reference(String)
        case referenceList(String)
    }

    public let owner: String
    public let name: String
    public let code: Code
    public let kind: Kind
    public let writable: Bool

    init(_ owner: String, _ name: String, _ code: Code, _ kind: Kind, writable: Bool = true) {
        self.owner = owner
        self.name = name
        self.code = code
        self.kind = kind
        self.writable = writable
    }
}

public enum MailTerms {

    static let application = Code("capp")
    static let account = Code("mact")
    static let smtpServer = Code("dact")
    static let mailbox = Code("mbxp")
    static let message = Code("mssg")
    static let mailAttachment = Code("attc")
    static let attachment = Code("atts")
    static let outgoingMessage = Code("bcke")
    static let rule = Code("rule")
    static let ruleCondition = Code("rucr")
    static let signature = Code("situ")
    static let messageViewer = Code("mvwr")
    static let toRecipient = Code("trcp")
    static let ccRecipient = Code("crcp")
    static let bccRecipient = Code("brcp")
    static let richText = Code("ctxt")

    static let classes: [(name: String, code: Code)] = [
        ("application", application), ("account", account), ("smtp server", smtpServer),
        ("mailbox", mailbox), ("message", message), ("mail attachment", mailAttachment),
        ("attachment", attachment), ("outgoing message", outgoingMessage), ("rule", rule),
        ("rule condition", ruleCondition), ("signature", signature), ("message viewer", messageViewer),
        ("to recipient", toRecipient), ("cc recipient", ccRecipient), ("bcc recipient", bccRecipient),
        ("rich text", richText),
    ]

    static let endOfContainer = Code("end ")
    static let missingValue = Code("msng")

    enum Commands {
        static let get = CommandTerm("get", "core", "getd")
        static let set = CommandTerm("set", "core", "setd", parameters: ["to": "data"])
        static let count = CommandTerm("count", "core", "cnte", parameters: ["each": "kocl"])
        static let delete = CommandTerm("delete", "core", "delo")
        static let make = CommandTerm(
            "make", "core", "crel", parameters: ["new": "kocl", "at": "insh", "with properties": "prdt"])
        static let move = CommandTerm("move", "core", "move", parameters: ["to": "insh"])
        static let duplicate = CommandTerm("duplicate", "core", "clon", parameters: ["to": "insh"])
        static let save = CommandTerm("save", "core", "save", parameters: ["in": "kfil"])
        static let checkForNewMail = CommandTerm("check for new mail", "emal", "chma", parameters: ["for": "acna"])
        static let synchronize = CommandTerm("synchronize", "emal", "syac", parameters: ["with": "acna"])
        static let importMailMailbox = CommandTerm("import Mail mailbox", "emal", "immx", parameters: ["at": "mbpt"])
        static let mailto = CommandTerm("mailto", "emal", "emto")
        static let reply = CommandTerm(
            "reply", "emal", "rpms", parameters: ["opening window": "ropw", "reply to all": "rpal"])
        static let forward = CommandTerm("forward", "emal", "fwms", parameters: ["opening window": "ropw"])
        static let redirect = CommandTerm("redirect", "emal", "rdms", parameters: ["opening window": "ropw"])
        static let send = CommandTerm("send", "emsg", "send")

        static let all = [
            get, set, count, delete, make, move, duplicate, save, checkForNewMail, synchronize,
            importMailMailbox, mailto, reply, forward, redirect, send,
        ]
    }

    static let messageID = PropertyTerm("message", "id", "ID  ", .integer, writable: false)
    static let messageSubject = PropertyTerm("message", "subject", "subj", .text, writable: false)
    static let messageSender = PropertyTerm("message", "sender", "sndr", .text, writable: false)
    static let messageDateReceived = PropertyTerm("message", "date received", "rdrc", .date, writable: false)
    static let messageDateSent = PropertyTerm("message", "date sent", "drcv", .date, writable: false)
    static let messageReadStatus = PropertyTerm("message", "read status", "isrd", .boolean)
    static let messageRFCIdentifier = PropertyTerm("message", "message id", "meid", .text, writable: false)
    static let messageReplyTo = PropertyTerm("message", "reply to", "rpto", .text, writable: false)
    static let messageContent = PropertyTerm("message", "content", "ctnt", .richText, writable: false)
    static let messageMailbox = PropertyTerm("message", "mailbox", "mbxp", .reference("mailbox"))

    static let recipientAddress = PropertyTerm("recipient", "address", "radd", .text)
    static let recipientName = PropertyTerm("recipient", "name", "pnam", .text)

    static let outgoingID = PropertyTerm("outgoing message", "id", "ID  ", .integer, writable: false)
    static let outgoingSender = PropertyTerm("outgoing message", "sender", "sndr", .text)
    static let outgoingSubject = PropertyTerm("outgoing message", "subject", "subj", .text)
    static let outgoingVisible = PropertyTerm("outgoing message", "visible", "pvis", .boolean)
    static let outgoingContent = PropertyTerm("outgoing message", "content", "ctnt", .richText)

    static let mailboxName = PropertyTerm("mailbox", "name", "pnam", .text)
    static let mailboxUnreadCount = PropertyTerm("mailbox", "unread count", "mbuc", .integer, writable: false)
    static let mailboxAccount = PropertyTerm("mailbox", "account", "mact", .reference("account"), writable: false)

    static let accountName = PropertyTerm("account", "name", "pnam", .text)
    static let accountEmailAddresses = PropertyTerm("account", "email addresses", "emad", .textList)

    static let attachmentFileName = PropertyTerm("attachment", "file name", "atfn", .file)
    static let mailAttachmentID = PropertyTerm("mail attachment", "id", "ID  ", .text, writable: false)

    static let applicationSelection = PropertyTerm(
        "application", "selection", "slct", .referenceList("message"), writable: false)
    static let viewerSelection = PropertyTerm(
        "message viewer", "selected messages", "smgs", .referenceList("message"))

    static let ruleName = PropertyTerm("rule", "name", "pnam", .text)
    static let signatureName = PropertyTerm("signature", "name", "pnam", .text)
    static let smtpServerName = PropertyTerm("smtp server", "name", "pnam", .text, writable: false)
    static let messageViewerID = PropertyTerm("message viewer", "id", "ID  ", .integer, writable: false)

    static let propertyTerms: [PropertyTerm] = [
        messageID, messageSubject, messageSender, messageDateReceived, messageDateSent, messageReadStatus,
        messageRFCIdentifier, messageReplyTo, messageContent, messageMailbox,
        recipientAddress, recipientName,
        outgoingID, outgoingSender, outgoingSubject, outgoingVisible, outgoingContent,
        mailboxName, mailboxUnreadCount, mailboxAccount,
        accountName, accountEmailAddresses,
        attachmentFileName, mailAttachmentID,
        applicationSelection, viewerSelection,
        ruleName, signatureName, smtpServerName, messageViewerID,
    ]

    static let elementTerms: [(owner: String, element: String)] = [
        ("application", "account"), ("application", "smtp server"), ("application", "outgoing message"),
        ("application", "rule"), ("application", "signature"), ("application", "message viewer"),
        ("account", "mailbox"), ("mailbox", "mailbox"), ("mailbox", "message"),
        ("message", "mail attachment"), ("message", "to recipient"), ("message", "cc recipient"),
        ("outgoing message", "to recipient"), ("outgoing message", "cc recipient"),
        ("outgoing message", "bcc recipient"), ("rule", "rule condition"), ("rich text", "attachment"),
    ]

    static func recipientKind(for field: RecipientField) -> Code {
        switch field {
        case .to: return toRecipient
        case .cc: return ccRecipient
        case .bcc: return bccRecipient
        }
    }

    static let ruleClassesByObjectKind: [(kind: ObjectKind, code: Code)] = [
        (.rule, rule), (.signature, signature), (.mailbox, mailbox), (.ruleCondition, ruleCondition),
    ]

    static let referenceClasses: [String: Code] = [
        "mailbox": mailbox, "account": account, "signature": signature, "smtp": smtpServer,
    ]
}

enum RecipientField: CaseIterable {
    case to, cc, bcc
}
