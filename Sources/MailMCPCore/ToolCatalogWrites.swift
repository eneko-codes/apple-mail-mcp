import Foundation

extension ToolCatalog {

    static let destinationProperties: [String: Value] = [
        "to_account": string("The account of the destination mailbox."),
        "to_mailbox": string("The destination mailbox."),
    ]

    static let move = Tool(
        name: moveName,
        title: "Move messages to a mailbox",
        description: "Moves received messages to another mailbox.",
        inputSchema: object(
            properties: ["ids": messageIDs, "expected_names": expectedSubjects]
                .merging(destinationProperties) { first, _ in first },
            required: ["ids", "expected_names", "to_account", "to_mailbox"]),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .update, on: "message")

    static let duplicate = Tool(
        name: duplicateName,
        title: "Copy messages to a mailbox",
        description: "Copies received messages to another mailbox.",
        inputSchema: object(
            properties: ["ids": messageIDs].merging(destinationProperties) { first, _ in first },
            required: ["ids", "to_account", "to_mailbox"]),
        annotations: writes(), effect: .create, on: "message")

    static let delete = Tool(
        name: deleteName,
        title: "Delete messages",
        description: "Deletes received messages.",
        inputSchema: object(
            properties: [
                "ids": messageIDs, "expected_names": expectedSubjects,
                "confirm": boolean("True when the person agreed to delete these messages."),
            ], required: ["ids", "expected_names", "confirm"]),
        annotations: destroys, effect: .delete, on: "message")

    static let junk = Tool(
        name: junkName,
        title: "Mark messages as junk",
        description: "Marks received messages as junk, which moves them to the Junk mailbox.",
        inputSchema: object(
            properties: [
                "ids": messageIDs, "expected_names": expectedSubjects,
                "confirm": boolean("True when the person agreed to mark these messages as junk."),
            ], required: ["ids", "expected_names", "confirm"]),
        annotations: destroys, effect: .update, on: "message")

    static let listOutgoing = Tool(
        name: listOutgoingName,
        title: "List outgoing messages",
        description: "Lists the outgoing messages Mail holds, such as drafts and replies not yet sent.",
        inputSchema: object(properties: [
            "limit": limit(
                "Outgoing messages", range: Configuration.outgoingLimitRange,
                default: Configuration.outgoingLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "outgoing message")

    static let getOutgoing = Tool(
        name: getOutgoingName,
        title: "Read one outgoing message",
        description: "Reads one outgoing message.",
        inputSchema: object(
            properties: [
                "id": integer(outgoingIDHelp, range: Configuration.outgoingIdentifierRange),
                "character_offset": integer(
                    "Characters of the text to skip.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "Characters of the text to return.",
                    range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ], required: ["id"]),
        annotations: readOnly, effect: .read, on: "outgoing message")

    static let outgoingIDHelp = "The id of the outgoing message."

    static let recipientProperties: [String: Value] = [
        "to_recipients": stringArray("To addresses; everyone can see these."),
        "cc_recipients": stringArray("Cc addresses; everyone can see these."),
        "bcc_recipients": stringArray("Bcc addresses; hidden from the other recipients."),
    ]

    static let senderHelp = "Address to send from, one of this Mail installation's own."

    static let attachmentsProperty = stringArray("Paths of the files to attach.", maxItems: Configuration.attachmentsPerCall)

    static let signatureProperty = string("The name of the signature to use.")

    static let createOutgoing = Tool(
        name: createOutgoingName,
        title: "Create an outgoing message",
        description: "Creates an outgoing message in Mail without sending it.",
        inputSchema: object(
            properties: [
                "sender": string(senderHelp),
                "subject": string("Subject line."),
                "content": string("Plain-text content."),
                "visible": boolean("Whether Mail shows the message's window.", default: false),
                "save": boolean("Whether Mail also saves the message as a draft.", default: false),
                "attachments": attachmentsProperty,
                "message_signature": signatureProperty,
            ].merging(recipientProperties) { first, _ in first },
            required: ["subject", "content"]),
        annotations: writes(), effect: .create, on: "outgoing message")

    static let updateOutgoing = Tool(
        name: updateOutgoingName,
        title: "Change an outgoing message",
        description: "Changes an outgoing message that has not been sent.",
        inputSchema: object(
            properties: [
                "id": integer(outgoingIDHelp, range: Configuration.outgoingIdentifierRange),
                "sender": string(senderHelp),
                "subject": string("The new subject line."),
                "content": string("Plain text to put in the content."),
                "content_mode": enumeration(
                    "How content joins what is there.",
                    ["replace", "prepend", "append"]),
                "visible": boolean("Whether Mail shows the message's window."),
                "attachments": attachmentsProperty,
                "message_signature": signatureProperty,
            ].merging(recipientProperties) { first, _ in first },
            required: ["id"]),
        annotations: writes(), effect: .update, on: "outgoing message")

    static func compose(_ name: String, _ title: String, _ verb: String, _ extra: [String: Value])
        -> Tool
    {
        Tool(
            name: name,
            title: title,
            description: "Creates \(verb) as an outgoing message without sending it.",
            inputSchema: object(
                properties: [
                    "id": string(messageIDHelp),
                    "opening_window": boolean(
                        "Whether Mail shows the new message's window.", default: false),
                ].merging(extra) { first, _ in first },
                required: ["id"]),
            annotations: writes(), effect: .create, on: "outgoing message")
    }

    static let reply = compose(
        replyName, "Reply to a message", "a reply to a received message",
        ["reply_to_all": boolean("Whether to reply to all recipients, not the sender only.", default: false)])

    static let forward = compose(forwardName, "Forward a message", "a forward of a received message", [:])

    static let redirect = compose(redirectName, "Redirect a message", "a redirected copy of a received message", [:])

    static let send = Tool(
        name: sendName,
        title: "Send an outgoing message",
        description: "Sends one outgoing message from Mail to its recipients.",
        inputSchema: object(
            properties: [
                "id": integer(outgoingIDHelp, range: Configuration.outgoingIdentifierRange),
                "expected_name": string("The recipients of the message as Mail holds them, to, cc, then bcc."),
                "confirm": boolean("True when the person agreed to send this message."),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
            effect: .send, on: "outgoing message")

    static let check = Tool(
        name: checkName,
        title: "Check for new mail",
        description: "Asks Mail to check for new mail in one account or in all of them.",
        inputSchema: object(properties: [
            "account": string("The account to check.")
        ]),
        annotations: writes(idempotent: true, openWorld: true), effect: .update, on: "account",
        unconfirmedBecause: "It only asks Mail to fetch the mail it would fetch by itself and changes nothing the person made or can lose.")

    static let synchronize = Tool(
        name: synchronizeName,
        title: "Synchronize an account",
        description: "Asks Mail to synchronize one IMAP account with its server.",
        inputSchema: object(
            properties: ["account": string("The account to synchronize.")],
            required: ["account"]),
        annotations: writes(idempotent: true, openWorld: true), effect: .update, on: "account",
        unconfirmedBecause: "It only asks Mail to bring an account and its server in line, the way Mail does by itself, and deletes nothing.")

    static let importMailbox = Tool(
        name: importName,
        title: "Import a Mail mailbox",
        description: "Imports a mailbox exported by Mail, or a folder of them.",
        inputSchema: object(
            properties: ["path": string("Path of the mailbox or of the folder of mailboxes.")],
            required: ["path"]),
        annotations: writes(), effect: .create, on: "mailbox")

    static let mailto = Tool(
        name: mailtoName,
        title: "Open a mailto URL in Mail",
        description: "Opens a mailto URL in Mail as a new message window.",
        inputSchema: object(
            properties: ["url": string("A URL starting with mailto:.")],
            required: ["url"]),
        annotations: writes(), effect: .create, on: "outgoing message")
}
