import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot be
/// called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop. Names follow one rule across the owner's servers: the app, then the
/// verb, then the object when it is not the app's own thing, so a write is never spelled
/// like a read.
///
/// Mail's dictionary also exposes `delete`, `move`, `bounce` and `redirect`. None of
/// them is listed here, and none should be: a received message is a record, and this
/// server does not rewrite records.
public enum ToolCatalog {

    /// The names as constants, so that the dispatcher, the error messages and the tests
    /// refer to one spelling of each.
    public static let statusName = "mail_status"
    public static let accountsName = "mail_list_accounts"
    public static let searchName = "mail_search"
    public static let getName = "mail_get"
    public static let sendName = "mail_send"

    public static func all() -> [Tool] { [status, accounts, search, get, send] }

    // MARK: Schema helpers

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"), "properties": .object(properties),
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func stringArray(_ description: String) -> Value {
        .object([
            "type": .string("array"), "items": .object(["type": .string("string")]),
            "description": .string(description),
        ])
    }

    /// A `default` is advertised only where omitting the argument really means that value.
    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(def),
        ])
    }

    private static func boolean(_ description: String, default def: Bool? = nil) -> Value {
        var schema: [String: Value] = [
            "type": .string("boolean"), "description": .string(description),
        ]
        if let def { schema["default"] = .bool(def) }
        return .object(schema)
    }

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer("Maximum number of \(things) in one page.", range: range, default: def)
    }

    private static let offset = integer(
        """
        Number of rows to skip. A result that does not hold every row says, in its first \
        lines, the offset to pass for the next page.
        """, range: Configuration.offsetRange, default: 0)

    private static let dateHelp =
        "Accepts \(Arguments.dateForms); the first two are local time."

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    // MARK: Reads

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
        annotations: readOnly)

    static let accounts = Tool(
        name: accountsName,
        title: "List mail accounts and mailboxes",
        description: """
            Lists the mail accounts with their addresses and mailboxes. It reads no message \
            content.

            Returns \(Configuration.accountLimit) rows to a page, ordered by account name \
            and then mailbox name: one row for an account, one more for every \
            \(Configuration.addressesPerRow) addresses past its first \
            \(Configuration.addressesPerRow), and one for each mailbox with its unread \
            count.
            """,
        inputSchema: object(properties: [
            "limit": limit(
                "rows", range: Configuration.accountLimitRange,
                default: Configuration.accountLimit),
            "offset": offset,
        ]),
        annotations: readOnly)

    static let search = Tool(
        name: searchName,
        title: "Search mail",
        description: """
            Finds messages by sender or subject; bodies are not searched. It asks Mail to \
            walk the mailboxes, which is slow and is done again for every page: one call \
            looks at no more than \(Configuration.scanCeiling) messages, for no longer than \
            \(Configuration.scanTimeLimit.components.seconds) seconds, and mailboxes later \
            in the list may not be opened at all. 'account', 'mailbox', 'from_date' and \
            'to_date' narrow what is walked; the two dates are both included, and one \
            alone runs to the end.

            Returns \(Configuration.searchLimit) messages to a page, newest first, one line \
            each with date received, sender, subject, mailbox and an opaque id. The sender \
            is cut to \(Configuration.senderWidth) characters and the subject to \
            \(Configuration.subjectWidth).
            """,
        inputSchema: object(properties: [
            "query": string("Text to match against sender and subject, ignoring case."),
            "account": string("Restrict to one account, exactly as mail_list_accounts names it."),
            "mailbox": string("Restrict to mailboxes of this name, ignoring case, for example \"INBOX\"."),
            "from_date": string("Only messages received on or after this. \(dateHelp)"),
            "to_date": string(
                "Only messages received on or before this, including all of the day, minute or second it names. \(dateHelp)"),
            "unread_only": boolean("Only unread messages.", default: false),
            "limit": limit(
                "messages", range: Configuration.searchLimitRange, default: Configuration.searchLimit),
            "offset": offset,
        ]),
        annotations: readOnly)

    static let get = Tool(
        name: getName,
        title: "Read one message",
        description: """
            Reads one message by its id, which is opaque and cannot be typed by hand. \
            Reading it does not mark it as read.

            Returns its id, mailbox, dates and read state, then its text (subject, sender, \
            to and cc recipients, reply-to, message-id and plain-text body, without \
            attachments) in a window of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(
            properties: [
                "id": string("Identifier returned by mail_search."),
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
        annotations: readOnly)

    // MARK: Write

    static let send = Tool(
        name: sendName,
        title: "Send an email",
        description: """
            Sends one email from the Mail app. It cannot be undone: there is no recall and \
            no draft, and the message leaves the machine at once, always whole. When 'from' \
            is left out Mail picks its default address, and one account can own several. \
            Recipients in 'cc' see each other; recipients in 'bcc' do not. If Mail has not \
            answered after \(Configuration.callTimeLimit.components.seconds) seconds the \
            call ends with an error, and the message may still go out.

            Returns a receipt: the sender, every recipient list including bcc, the subject, \
            the first \(Configuration.receiptBodyWidth) characters of the body and the first \
            \(Configuration.receiptAddressCount) addresses of each list.

            Refuses a call without confirm=true, which states that the person has seen the \
            recipients, the subject and the body and agreed to send them.
            """,
        inputSchema: object(
            properties: [
                "from": string(
                    """
                    Send from this address. Must be one of this Mail installation's own \
                    addresses, as listed by mail_list_accounts. Omit to use Mail's default.
                    """),
                "to": stringArray("Recipient addresses. At least one is required."),
                "cc": stringArray("Cc addresses. Everyone can see these."),
                "bcc": stringArray("Bcc addresses. Hidden from other recipients."),
                "subject": string("Subject line."),
                "body": string("Plain-text body."),
                "confirm": boolean("Must be true. Without it nothing is sent."),
            ],
            required: ["to", "subject", "body", "confirm"]),
        annotations: .init(
            readOnlyHint: false,
            // Not "destructive" in the delete sense, but it is irreversible and
            // outward-facing, which is the property a client should surface.
            destructiveHint: true,
            idempotentHint: false,
            openWorldHint: true)
    )
}
