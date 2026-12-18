import Foundation

extension ToolCatalog {

    static let destinationProperties: [String: Value] = [
        "to_account": string("The account of the destination mailbox, exactly as mail_list_accounts names it."),
        "to_mailbox": string("The destination mailbox, exactly as mail_list_mailboxes names it."),
    ]

    static let move = Tool(
        name: moveName,
        title: "Move messages to a mailbox",
        description: """
            Moves received messages to another mailbox, with Mail's move command. The \
            messages get new ids, so the old ids stop resolving. \
            One call takes at most \(Configuration.messageBatchLimit) ids; an id that no \
            longer resolves is skipped and listed. Mail empties Trash and Junk mailboxes by \
            itself, so a move into one can lose the messages.

            Returns how many messages were moved and where to, each moved message by its subject, sender and \
            date (the first \(Configuration.receiptNames), then the count), the ids that were not found, and what \
            Mail's message counts showed afterwards: the source mailboxes holding fewer messages and the \
            destination more.

            Refuses a call whose expected_names differ from the present subjects, naming both, and a move into a \
            Trash or Junk mailbox without confirm=true. Nothing is moved in either case.
            """,
        inputSchema: object(
            properties: [
                "ids": messageIDs, "expected_names": expectedSubjects,
                "confirm": boolean(
                    "Must be true when the destination is a Trash or Junk mailbox, because Mail empties those by itself. Not needed for any other destination."),
            ].merging(destinationProperties) { first, _ in first },
            required: ["ids", "expected_names", "to_account", "to_mailbox"]),
        annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false),
        effect: .update, on: "message",
        unconfirmedBecause: "A move keeps the message in the destination mailbox, and only a move into a Trash or Junk mailbox needs confirm=true, which the call refuses without it.")

    static let duplicate = Tool(
        name: duplicateName,
        title: "Copy messages to a mailbox",
        description: """
            Copies received messages to another mailbox, with Mail's duplicate command; the \
            originals stay where they are. One call takes at most \
            \(Configuration.messageBatchLimit) ids; an id that no longer resolves is skipped \
            and listed. Copying twice makes two copies.

            Returns how many messages were copied and where to, each copied message by its subject, sender and \
            date (the first \(Configuration.receiptNames), then the count), the ids that were not found, and \
            whether the destination mailbox's message count grew by that many afterwards.
            """,
        inputSchema: object(
            properties: ["ids": messageIDs].merging(destinationProperties) { first, _ in first },
            required: ["ids", "to_account", "to_mailbox"]),
        annotations: writes(), effect: .create, on: "message")

    static let delete = Tool(
        name: deleteName,
        title: "Delete messages",
        description: """
            Deletes received messages with Mail's delete command, which Mail answers as the \
            Delete key does. Whether Mail keeps them in a Trash mailbox depends on the \
            account and is not reported. A draft or other outgoing message is not a received \
            message: no tool removes one. One call takes at most \
            \(Configuration.messageBatchLimit) ids; an id that no longer resolves is skipped \
            and listed.

            Returns how many messages were deleted, each by its subject, sender and date (the first \
            \(Configuration.receiptNames), then the count), the ids that were not found, and whether the \
            source mailboxes' message counts fell by that many afterwards.

            Refuses a call whose expected_names differ from the present subjects, naming both, and a call \
            without confirm=true, which states that the person has seen which messages will be deleted and \
            agreed. Nothing is deleted in either case.
            """,
        inputSchema: object(
            properties: [
                "ids": messageIDs, "expected_names": expectedSubjects,
                "confirm": boolean("Must be true. Without it nothing is deleted."),
            ], required: ["ids", "expected_names", "confirm"]),
        annotations: destroys, effect: .delete, on: "message")

    static let listOutgoing = Tool(
        name: listOutgoingName,
        title: "List outgoing messages",
        description: """
            Lists the outgoing messages Mail holds: drafts being composed and replies, \
            forwards and redirects not yet sent. Bodies are not listed.

            Returns \(Configuration.outgoingLimit) rows to a page, in Mail's order, one line \
            each with the id, whether its window is visible, the sender, the subject and how \
            many to, cc and bcc recipients it has.
            """,
        inputSchema: object(properties: [
            "limit": limit(
                "outgoing messages", range: Configuration.outgoingLimitRange,
                default: Configuration.outgoingLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "outgoing message")

    static let getOutgoing = Tool(
        name: getOutgoingName,
        title: "Read one outgoing message",
        description: """
            Reads one outgoing message.

            Returns its id, sender, visibility, signature and the count of its attachments (Mail does not \
            give their names), then its text (subject, the recipients in the form mail_send takes, every \
            recipient list and the content as plain text) in a window of \(Configuration.defaultMaxCharacters) \
            characters.
            """,
        inputSchema: object(
            properties: [
                "id": integer(outgoingIDHelp, range: Configuration.outgoingIdentifierRange),
                "character_offset": integer(
                    "Number of characters of the text to skip. A result that does not hold all of it says the value to pass for the rest.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "The most characters of the text to return.",
                    range: Configuration.maxCharactersRange, default: Configuration.defaultMaxCharacters),
            ], required: ["id"]),
        annotations: readOnly, effect: .read, on: "outgoing message")

    static let outgoingIDHelp = """
        The outgoing message's id, as mail_list_outgoing_messages, mail_create_outgoing_message, \
        mail_reply, mail_forward or mail_redirect returned it.
        """

    static let recipientProperties: [String: Value] = [
        "to_recipients": stringArray("To addresses; everyone can see these."),
        "cc_recipients": stringArray("Cc addresses; everyone can see these."),
        "bcc_recipients": stringArray("Bcc addresses; hidden from the other recipients."),
    ]

    static let senderHelp = """
        Send from this address. Must be one of this Mail installation's own addresses, as \
        listed by mail_list_accounts; Mail would otherwise send from its default account \
        without a word.
        """

    static let attachmentsProperty = stringArray(
        """
        Files to attach, as absolute paths or paths starting with ~/ inside the Desktop, Documents, Downloads or Code folder of the home folder, at most \
        \(Configuration.attachmentsPerCall) a call. Mail attaches them as they are.
        """)

    static let signatureProperty = string(
        "The name of the signature to use, exactly as mail_list_signatures names it.")

    static let createOutgoing = Tool(
        name: createOutgoingName,
        title: "Create an outgoing message",
        description: """
            Creates an outgoing message in Mail without sending it. Its window stays hidden \
            unless 'visible' is true. With save=true Mail also saves it as a draft, after the \
            attachments and the signature are added. The message stays in Mail until it is \
            sent or removed by hand in Mail: no tool removes it.

            Returns the new outgoing message's id, sender, recipients, the count of its \
            attachments (Mail does not give their names) and the start of its text.
            """,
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
        description: """
            Changes an outgoing message that has not been sent: its sender, subject, \
            content or visibility, adds recipients (none can be removed here), attachments and a signature. Pass at \
            least one. 'content' needs 'content_mode', and Mail takes the content back as \
            plain text, so a reply loses the formatting of its quoted text.

            Returns the outgoing message as Mail holds it now.
            """,
        inputSchema: object(
            properties: [
                "id": integer(outgoingIDHelp, range: Configuration.outgoingIdentifierRange),
                "sender": string(senderHelp),
                "subject": string("The new subject line."),
                "content": string("Plain text to put in the content, as 'content_mode' says."),
                "content_mode": enumeration(
                    "How 'content' joins what is there: replace it, or add it before or after.",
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
            description: """
                Creates \(verb) of a received message as an outgoing message with Mail's own \
                command, which fills in what Mail fills in. Nothing is sent. Mail does not \
                accept new text with the command itself. The message stays in Mail until it is \
                sent or removed by hand in Mail: no tool removes it.

                Returns the new outgoing message's id, sender, recipients, the count of its \
                attachments (Mail does not give their names) and the start of its text.
                """,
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
        replyName, "Reply to a message", "a reply",
        ["reply_to_all": boolean("Whether to reply to all recipients, not the sender only.", default: false)])

    static let forward = compose(forwardName, "Forward a message", "a forward", [:])

    static let redirect = compose(redirectName, "Redirect a message", "a redirected copy", [:])

    static let send = Tool(
        name: sendName,
        title: "Send an outgoing message",
        description: """
            Sends one outgoing message with Mail's send command. It cannot be undone: there \
            is no recall, and the message leaves the machine at once, always whole. If Mail \
            has not answered after \(Configuration.callTimeLimit.components.seconds) seconds \
            the call ends with an error, and the message may still go out.

            Reads the message from Mail just before it is sent, and sends nothing if it changed \
            between the two reads, or if the draft holds fewer attachments than this server \
            added to it.

            Returns a receipt of what was read: the sender, every recipient list including bcc, the subject, \
            the count of attachments (Mail does not give their names), the first \(Configuration.receiptBodyWidth) characters of the body and the first \
            \(Configuration.receiptAddressCount) addresses of each list.

            Refuses a call whose expected_name differs from the recipients Mail holds, naming both, and a call \
            without confirm=true, which states that the person has seen the recipients, the subject and the \
            body and agreed to send them. Nothing is sent in either case.
            """,
        inputSchema: object(
            properties: [
                "id": integer(outgoingIDHelp, range: Configuration.outgoingIdentifierRange),
                "expected_name": string(
                    """
                    The recipients of the message as Mail holds them, in the order to, cc, bcc, separated by \
                    ", ": a recipient's name where Mail holds one, otherwise the address (for example \
                    "Ana Example, ben@example.com"). mail_get_outgoing_message and the tools that create an outgoing \
                    message show them in this form on their "recipients" line. It is compared with what Mail holds \
                    ignoring letter case and surrounding spaces, and Mail is read again just before the send.
                    """),
                "confirm": boolean("Must be true. Without it nothing is sent."),
            ], required: ["id", "expected_name", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
            effect: .send, on: "outgoing message")

    static let check = Tool(
        name: checkName,
        title: "Check for new mail",
        description: """
            Asks Mail to check for new mail, in one account or in all of them. Mail does it in \
            the background and the call does not wait for it.

            Returns a line saying the check was triggered.
            """,
        inputSchema: object(properties: [
            "account": string("Only this account, exactly as mail_list_accounts names it.")
        ]),
        annotations: writes(idempotent: true, openWorld: true), effect: .update, on: "account",
        unconfirmedBecause: "It only asks Mail to fetch the mail it would fetch by itself and changes nothing the person made or can lose.")

    static let synchronize = Tool(
        name: synchronizeName,
        title: "Synchronize an account",
        description: """
            Asks Mail to synchronize one IMAP account with its server. Mail does it in the \
            background and the call does not wait for it.

            Returns a line saying the synchronization was triggered.
            """,
        inputSchema: object(
            properties: ["account": string("The account, exactly as mail_list_accounts names it.")],
            required: ["account"]),
        annotations: writes(idempotent: true, openWorld: true), effect: .update, on: "account",
        unconfirmedBecause: "It only asks Mail to bring an account and its server in line, the way Mail does by itself, and deletes nothing.")

    static let importMailbox = Tool(
        name: importName,
        title: "Import a Mail mailbox",
        description: """
            Imports a mailbox exported by Mail, or a folder of them, with Mail's import \
            command. The path must be inside the Desktop, Documents, Downloads or Code folder of the home folder. Importing twice imports twice.

            Returns a line saying the import was started.
            """,
        inputSchema: object(
            properties: ["path": string("Absolute path, or one starting with ~/, of the mailbox or the folder of mailboxes, inside the Desktop, Documents, Downloads or Code folder of the home folder.")],
            required: ["path"]),
        annotations: writes(), effect: .create, on: "mailbox")

    static let mailto = Tool(
        name: mailtoName,
        title: "Open a mailto URL in Mail",
        description: """
            Opens a mailto URL in Mail, which shows a new message window filled in from it. \
            It changes what is on the person's screen; nothing is sent.

            Returns a line saying the URL was opened.
            """,
        inputSchema: object(
            properties: ["url": string("A URL starting with mailto:, for example mailto:user@example.com?subject=Hello.")],
            required: ["url"]),
        annotations: writes(), effect: .create, on: "outgoing message")
}
