import Foundation

public enum ToolCatalog {

    public static let statusName = "mail_status"
    public static let getApplicationName = "mail_get_application"
    public static let updateApplicationName = "mail_update_application"
    public static let accountsName = "mail_list_accounts"
    public static let mailboxesName = "mail_list_mailboxes"
    public static let searchName = "mail_search"
    public static let getName = "mail_get_message"
    public static let moveName = "mail_move_messages"
    public static let duplicateName = "mail_copy_messages"
    public static let deleteName = "mail_delete_messages"
    public static let listOutgoingName = "mail_list_outgoing_messages"
    public static let getOutgoingName = "mail_get_outgoing_message"
    public static let createOutgoingName = "mail_create_outgoing_message"
    public static let updateOutgoingName = "mail_update_outgoing_message"
    public static let replyName = "mail_reply"
    public static let forwardName = "mail_forward"
    public static let redirectName = "mail_redirect"
    public static let sendName = "mail_send"
    public static let checkName = "mail_check_for_new_mail"
    public static let synchronizeName = "mail_synchronize"
    public static let importName = "mail_import_mailbox"
    public static let mailtoName = "mail_open_mailto"
    public static let getAccountName = "mail_get_account"
    public static let updateAccountName = "mail_update_account"
    public static let listSMTPServersName = "mail_list_smtp_servers"
    public static let createMailboxName = "mail_create_mailbox"
    public static let updateMailboxName = "mail_update_mailbox"
    public static let deleteMailboxName = "mail_delete_mailbox"
    public static let updateMessageName = "mail_update_message"
    public static let getMessageSourceName = "mail_get_message_source"
    public static let saveAttachmentName = "mail_save_attachment"
    public static let listRulesName = "mail_list_rules"
    public static let getRuleName = "mail_get_rule"
    public static let createRuleName = "mail_create_rule"
    public static let updateRuleName = "mail_update_rule"
    public static let deleteRuleName = "mail_delete_rule"
    public static let deleteRuleConditionName = "mail_delete_rule_condition"
    public static let listSignaturesName = "mail_list_signatures"
    public static let getSignatureName = "mail_get_signature"
    public static let createSignatureName = "mail_create_signature"
    public static let updateSignatureName = "mail_update_signature"
    public static let deleteSignatureName = "mail_delete_signature"
    public static let listViewersName = "mail_list_message_viewers"
    public static let updateViewerName = "mail_update_message_viewer"
    public static let listAttachmentsName = "mail_list_attachments"
    public static let listSelectedName = "mail_list_selected_messages"

    public static func all() -> [Tool] {
        [
            status, getApplication, updateApplication, accounts, getAccount, updateAccount,
            listSMTPServers, mailboxes, createMailbox, updateMailbox, deleteMailbox, search, get,
            getMessageSource, updateMessage, listAttachments, saveAttachment, listSelected, move, duplicate, delete,
            listOutgoing, getOutgoing, createOutgoing, updateOutgoing, reply, forward, redirect, send,
            check, synchronize, importMailbox, mailto, listRules, getRule, createRule, updateRule,
            deleteRule, deleteRuleCondition, listSignatures, getSignature, createSignature,
            updateSignature, deleteSignature, listViewers, updateViewer,
        ]
    }

    static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"), "properties": .object(properties),
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    static func stringArray(_ description: String) -> Value {
        .object([
            "type": .string("array"), "items": .object(["type": .string("string")]),
            "description": .string(description),
        ])
    }

    static func integer(_ description: String, range: ClosedRange<Int>, default def: Int? = nil)
        -> Value
    {
        var schema: [String: Value] = [
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
        ]
        if let def { schema["default"] = .int(def) }
        return .object(schema)
    }

    static func number(_ description: String, range: ClosedRange<Double>) -> Value {
        .object([
            "type": .string("number"), "description": .string(description),
            "minimum": .double(range.lowerBound), "maximum": .double(range.upperBound),
        ])
    }

    static func boolean(_ description: String, default def: Bool? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("boolean"), "description": .string(description),
        ]
        if let def { schema["default"] = .bool(def) }
        return .object(schema)
    }

    static func enumeration(_ description: String, _ cases: [String]) -> Value {
        .object([
            "type": .string("string"), "description": .string(description),
            "enum": .array(cases.map { .string($0) }),
        ])
    }

    static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer("Maximum number of \(things) in one page.", range: range, default: def)
    }

    static let offset = integer(
        """
        Number of rows to skip. A result that does not hold every row says, in its first \
        lines, the offset to pass for the next page.
        """, range: Configuration.offsetRange, default: 0)

    static let dateHelp = "Accepts \(Arguments.dateForms); the first two are local time."

    static let messageIDForm = """
        written account/mailbox/number, with a / or % inside a name written %2F or %25; the number is Mail's own for \
        a message in that mailbox
        """

    static let messageIDHelp = "A message id, \(messageIDForm), as the id= of a line of mail_search or mail_list_selected_messages gives it."

    static let messageIDs = stringArray(
        """
        Message ids, each \(messageIDForm), as the id= of the lines of mail_search or mail_list_selected_messages \
        give them; at most \(Configuration.messageBatchLimit) in one call.
        """)

    static let expectedSubjects = stringArray(
        """
        The subject of each message, in the same order as ids, exactly as the lines of mail_search show it \
        ("(no subject)" for an empty one). Each is compared with the subject Mail holds now, ignoring letter \
        case and surrounding spaces, before anything is changed; a difference refuses the call and names both.
        """)

    static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static func writes(idempotent: Bool = false, openWorld: Bool = false) -> Tool.Annotations {
        Tool.Annotations(
            readOnlyHint: false, destructiveHint: false, idempotentHint: idempotent,
            openWorldHint: openWorld)
    }

    static let destroys = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Mail availability and permission",
        description: """
            Checks whether Mail is running and whether this server may control it, without \
            sending Mail an Apple event. It reads no mail.

            Returns both states, exactly what to enable and where when control is missing, \
            and the fixed sizes this server works to.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let getApplication = Tool(
        name: getApplicationName,
        title: "Read Mail's application properties",
        description: """
            Reads the properties of the Mail application itself, named as Mail's scripting \
            dictionary names them: how often it fetches, how replies quote and in which \
            colors, the default message format, the fonts, the signature choice, always cc or \
            bcc myself, the primary email address and the names of the special mailboxes. It \
            reads no message.

            Returns one line per property, \(Properties.application.count) in all, marking \
            the ones mail_update_application can change.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let updateApplication = Tool(
        name: updateApplicationName,
        title: "Change Mail's application properties",
        description: """
            Changes Mail's own settings, the ones mail_get_application marks as changeable. \
            Each argument is one property of Mail's scripting dictionary, with its spaces \
            written as underscores. Pass at least one. A property is read back after it is \
            set, and the call fails when Mail does not keep it. A number outside its range is \
            moved to the nearest allowed value and the first lines say so.

            Returns the properties as Mail holds them now.

            Refuses always_bcc_myself=true and always_cc_myself=true without confirm=true, because Mail \
            then sends a copy of everything the person sends to their own address; nothing is changed.
            """,
        inputSchema: object(
            properties: schema(for: PropertySpec.writable(Properties.application)).merging([
                "confirm": boolean(
                    "Must be true when always_bcc_myself or always_cc_myself is set to true. Not needed for any other setting.")
            ]) { first, _ in first }),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: true),
        effect: .update, on: "application",
        unconfirmedBecause: "Only turning on always_bcc_myself or always_cc_myself needs confirm=true, which the call refuses without it; every other setting changes how Mail looks or behaves here and can be set back.")

    static let accounts = Tool(
        name: accountsName,
        title: "List mail accounts",
        description: """
            Lists the mail accounts with their addresses. It reads no message content and no \
            mailbox.

            Returns \(Configuration.accountLimit) rows to a page, ordered by account name: \
            one row for an account and one more for every \(Configuration.addressesPerRow) \
            addresses past its first \(Configuration.addressesPerRow).
            """,
        inputSchema: object(properties: [
            "limit": limit(
                "rows", range: Configuration.accountLimitRange, default: Configuration.accountLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "account")

    static let mailboxes = Tool(
        name: mailboxesName,
        title: "List mailboxes",
        description: """
            Lists the mailboxes of every account, or of one, with their unread counts. It reads \
            no message content.

            Returns \(Configuration.mailboxLimit) rows to a page, ordered by account name and \
            then mailbox name, one row for each mailbox.
            """,
        inputSchema: object(properties: [
            "account": string("Only this account, exactly as mail_list_accounts names it."),
            "limit": limit(
                "rows", range: Configuration.mailboxLimitRange, default: Configuration.mailboxLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "mailbox")

    static let search = Tool(
        name: searchName,
        title: "Search one mailbox",
        description: """
            Finds messages in one mailbox, by subject, sender, date received and read status; it \
            reads one mailbox per call. \
            Mail does the matching, with a whose clause, so bodies are not searched and a \
            text matches as Mail's own 'contains' does. Reading a row costs Mail \(Configuration.eventsPerSearchRow) Apple \
            events. One call stops reading after \
            \(Configuration.readTimeLimit.components.seconds) seconds.

            Returns \(Configuration.searchLimit) messages to a page, newest first, one line \
            each with date received, sender, subject, mailbox and the id written account/mailbox/number. The sender is \
            cut to \(Configuration.senderWidth) characters and the subject to \
            \(Configuration.subjectWidth).
            """,
        inputSchema: object(
            properties: [
                "account": string("The account, exactly as mail_list_accounts names it."),
                "mailbox": string("The mailbox, exactly as mail_list_mailboxes names it, for example \"INBOX\"."),
                "subject": string("Only messages whose subject contains this text."),
                "sender": string("Only messages whose sender contains this text."),
                "read_status": boolean("true for read messages only, false for unread ones only."),
                "from_date": string("Only messages received on or after this. \(dateHelp)"),
                "to_date": string(
                    "Only messages received on or before this, including all of the day, minute or second it names. \(dateHelp)"),
                "limit": limit(
                    "messages", range: Configuration.searchLimitRange, default: Configuration.searchLimit),
                "offset": offset,
            ], required: ["account", "mailbox"]),
        annotations: readOnly, effect: .read, on: "message")

    static let get = Tool(
        name: getName,
        title: "Read one message",
        description: """
            Reads one message by its id. Reading it does not mark it as read.

            Returns its id, mailbox, date sent and received, read state, flag and flag index, junk status, \
            color, size, whether it was replied to, forwarded or redirected, attachment count and the \
            properties Mail refused to read, then its text (subject, sender, to and cc recipients, reply-to, \
            message-id and plain-text body, without attachments) in a window of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "character_offset": integer(
                    """
                    Number of characters of the message text to skip. A result that does \
                    not hold all of it says, in its first lines, the value to pass for the \
                    rest.
                    """, range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "The most characters of the message text to return.",
                    range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ],
            required: ["id"]),
        annotations: readOnly, effect: .read, on: "message")
}
