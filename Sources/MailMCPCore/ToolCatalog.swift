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
    public static let renameMailboxName = "mail_rename_mailbox"
    public static let renameAccountName = "mail_rename_account"
    public static let junkName = "mail_junk_messages"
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
            ChosenFolders.tool(prefix: "mail"),
            status, getApplication, updateApplication, accounts, getAccount, updateAccount, renameAccount,
            listSMTPServers, mailboxes, createMailbox, renameMailbox, deleteMailbox, search, get,
            getMessageSource, updateMessage, listAttachments, saveAttachment, listSelected, move, duplicate, delete, junk,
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

    static func stringArray(_ description: String, maxItems: Int? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("array"), "items": .object(["type": .string("string")]),
            "description": .string(description),
        ]
        if let maxItems { schema["maxItems"] = .int(maxItems) }
        return .object(schema)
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
        integer("\(things) to return.", range: range, default: def)
    }

    static let offset = integer("Rows to skip.", range: Configuration.offsetRange, default: 0)

    static let messageIDHelp = "The id of the message."

    static let messageIDs = stringArray("The ids of the messages.", maxItems: Configuration.messageBatchLimit)

    static let expectedSubjects = stringArray(
        "The subject of each message, in the order of ids.", maxItems: Configuration.messageBatchLimit)

    static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static func writes(idempotent: Bool = false, openWorld: Bool = false) -> Tool.Annotations {
        Tool.Annotations(
            readOnlyHint: false, destructiveHint: false, idempotentHint: idempotent,
            openWorldHint: openWorld)
    }

    static let destroys = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    static let redirectedArguments: [String: [String: String]] = [
        updateMessageName: [
            "junk_mail_status": "junk_mail_status moves messages to the Junk mailbox or back out of it. \(junkName) marks messages as junk; \(moveName) moves messages out of Junk."
        ],
        updateAccountName: [
            "name": "Renaming an account is \(renameAccountName), which takes expected_name."
        ],
    ]

    static let status = Tool(
        name: statusName,
        title: "Mail availability and permission",
        description: "Reports whether Mail is running, whether this server may control it, and the chosen folders.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let getApplication = Tool(
        name: getApplicationName,
        title: "Read Mail's application properties",
        description: "Reads the properties of the Mail application itself.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "application")

    static let updateApplication = Tool(
        name: updateApplicationName,
        title: "Change Mail's application properties",
        description: "Changes the properties of the Mail application itself.",
        inputSchema: object(
            properties: schema(for: PropertySpec.writable(Properties.application)).merging([
                "confirm": boolean("True when the person agreed to Mail sending a copy of every message to their own address.")
            ]) { first, _ in first }),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: true),
        effect: .update, on: "application",
        unconfirmedBecause: "Only turning on always_bcc_myself or always_cc_myself needs confirm=true, which the call refuses without it; every other setting changes how Mail looks or behaves here and can be set back.")

    static let accounts = Tool(
        name: accountsName,
        title: "List mail accounts",
        description: "Lists the mail accounts with their addresses.",
        inputSchema: object(properties: [
            "limit": limit(
                "Rows", range: Configuration.accountLimitRange, default: Configuration.accountLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "account")

    static let mailboxes = Tool(
        name: mailboxesName,
        title: "List mailboxes",
        description: "Lists the mailboxes of every account or of one, with their unread counts.",
        inputSchema: object(properties: [
            "account": string("The account to list the mailboxes of."),
            "limit": limit(
                "Rows", range: Configuration.mailboxLimitRange, default: Configuration.mailboxLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "mailbox")

    static let search = Tool(
        name: searchName,
        title: "Search one mailbox",
        description: "Finds messages in one mailbox by subject, sender, date received or read status.",
        inputSchema: object(
            properties: [
                "account": string("The account that holds the mailbox."),
                "mailbox": string("The mailbox to search."),
                "subject": string("Text the subject contains."),
                "sender": string("Text the sender contains."),
                "read_status": boolean("True for read messages only, false for unread ones only."),
                "from_date": string("Earliest date received, inclusive."),
                "to_date": string("Latest date received, inclusive."),
                "limit": limit(
                    "Messages", range: Configuration.searchLimitRange, default: Configuration.searchLimit),
                "offset": offset,
            ], required: ["account", "mailbox"]),
        annotations: readOnly, effect: .read, on: "message")

    static let get = Tool(
        name: getName,
        title: "Read one message",
        description: "Reads one message: its state, recipients and plain-text body.",
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "character_offset": integer(
                    "Characters of the message text to skip.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "Characters of the message text to return.",
                    range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ],
            required: ["id"]),
        annotations: readOnly, effect: .read, on: "message")
}
