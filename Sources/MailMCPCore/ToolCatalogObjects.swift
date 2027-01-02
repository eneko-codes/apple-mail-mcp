import Foundation

extension ToolCatalog {

    static func schema(for specs: [PropertySpec], help: (PropertySpec) -> String = { _ in "Mail's property of this name." }) -> [String: Value] {
        var properties: [String: Value] = [:]
        for spec in specs {
            let text = help(spec)
            switch spec.kind {
            case .boolean: properties[spec.argument] = boolean(text)
            case .integer: properties[spec.argument] = integer(text, range: spec.integerRange)
            case .real: properties[spec.argument] = number(text, range: Configuration.fontSizeRange)
            case .text, .named, .file: properties[spec.argument] = string(text)
            case .textList: properties[spec.argument] = stringArray(text)
            case .choice(let enumeration): properties[spec.argument] = describedEnumeration(text, enumeration.names)
            case .choices(let enumeration):
                properties[spec.argument] = .object([
                    "type": .string("array"),
                    "items": .object(["type": .string("string"), "enum": .array(enumeration.names.map { .string($0) })]),
                    "description": .string(text),
                ])
            case .mailbox:
                properties[spec.argument] = .object([
                    "type": .string("object"), "description": .string("\(text) An object with 'account' and 'mailbox'."),
                    "properties": .object(["account": string("Account name."), "mailbox": string("Mailbox name.")]),
                    "required": .array([.string("account"), .string("mailbox")]),
                    "additionalProperties": .bool(false),
                ])
            }
        }
        return properties
    }

    static func describedEnumeration(_ description: String, _ cases: [String]) -> Value {
        enumeration("\(description) One of Mail's values.", cases)
    }

    static let accountHelp = "The name of the account."

    static let getAccount = Tool(
        name: getAccountName,
        title: "Read one account",
        description: "Reads the properties of one mail account.",
        inputSchema: object(properties: ["account": string(accountHelp)], required: ["account"]),
        annotations: readOnly, effect: .read, on: "account")

    static let updateAccount: Tool = {
        var properties = schema(for: PropertySpec.writable(Properties.accountSettings))
        properties["account"] = string(accountHelp)
        properties["confirm"] = boolean(
            "True when the person agreed to the change of server or login, or to Mail deleting messages by itself.")
        return Tool(
            name: updateAccountName,
            title: "Change one account's settings",
            description: "Changes the settings of one mail account.",
            inputSchema: object(properties: properties, required: ["account"]),
            annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: true),
            effect: .update, on: "account",
            unconfirmedBecause: "Only a change of server, port, SSL, user name, authentication or delivery account, or a setting that makes Mail delete mail by itself, needs confirm=true, which the call refuses without it; other settings can be set back.")
    }()

    static let renameAccount = Tool(
        name: renameAccountName,
        title: "Rename an account",
        description: "Renames one mail account.",
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "expected_name": string("The account's present name."),
                "name": string("The account's new name."),
            ], required: ["account", "expected_name", "name"]),
        annotations: writes(idempotent: true), effect: .update, on: "account")

    static let listSMTPServers = Tool(
        name: listSMTPServersName,
        title: "List SMTP servers",
        description: "Lists the SMTP servers Mail sends through.",
        inputSchema: object(properties: [
            "limit": limit("Rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "SMTP server")

    static let createMailbox = Tool(
        name: createMailboxName,
        title: "Create a mailbox",
        description: "Creates a mailbox in an account or inside another mailbox.",
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "name": string("The new mailbox's name."),
                "container": string("A mailbox of that account to create it in; omitted, the top level."),
            ], required: ["account", "name"]),
        annotations: writes(), effect: .create, on: "mailbox")

    static let renameMailbox = Tool(
        name: renameMailboxName,
        title: "Rename a mailbox",
        description: "Renames one mailbox.",
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "mailbox": string("The mailbox to rename."),
                "expected_name": string("The mailbox's present name."),
                "name": string("The new name."),
            ], required: ["account", "mailbox", "expected_name", "name"]),
        annotations: writes(idempotent: true), effect: .update, on: "mailbox")

    static let deleteMailbox = Tool(
        name: deleteMailboxName,
        title: "Delete a mailbox",
        description: "Deletes one mailbox and the messages in it.",
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "mailbox": string("The mailbox to delete."),
                "expected_name": string("The mailbox's present name."),
                "confirm": boolean("True when the person agreed to delete this mailbox and what it holds."),
            ], required: ["account", "mailbox", "expected_name", "confirm"]),
        annotations: destroys, effect: .delete, on: "mailbox")

    static let updateMessage: Tool = {
        var properties = schema(for: PropertySpec.writable(Properties.messageSettings))
        properties["ids"] = messageIDs
        properties["expected_names"] = expectedSubjects
        return Tool(
            name: updateMessageName,
            title: "Change the state of messages",
            description: "Sets the read status, flag or background color of received messages.",
            inputSchema: object(properties: properties, required: ["ids"]),
            annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false),
            effect: .update, on: "message")
    }()

    static let getMessageSource = Tool(
        name: getMessageSourceName,
        title: "Read a message's source or headers",
        description: "Reads the raw source or all the headers of one message.",
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "part": enumeration("What to read.", ["source", "all_headers"]),
                "character_offset": integer(
                    "Characters to skip.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "Characters to return.", range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ], required: ["id", "part"]),
        annotations: readOnly, effect: .read, on: "message")

    static let listAttachments = Tool(
        name: listAttachmentsName,
        title: "List a message's attachments",
        description: "Lists the attachments of one received message.",
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "limit": limit("Attachments", range: Configuration.objectLimitRange, default: Configuration.attachmentLimit),
                "offset": offset,
            ], required: ["id"]),
        annotations: readOnly, effect: .read, on: "attachment")

    static let saveAttachment = Tool(
        name: saveAttachmentName,
        title: "Save an attachment to a folder",
        description: "Saves one attachment of a received message into the folder the person chose last.",
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "attachment": string("The id of the attachment."),
            ], required: ["id", "attachment"]),
        annotations: writes(), effect: .create, on: "attachment")

    static let ruleHelp = "The name of the rule."

    static let conditionSchema: Value = .object([
        "type": .string("array"),
        "description": .string("Conditions to add."),
        "items": .object([
            "type": .string("object"),
            "properties": .object(schema(for: Properties.ruleCondition)),
            "required": .array([.string("rule_type")]),
            "additionalProperties": .bool(false),
        ]),
        "maxItems": .int(Configuration.conditionsPerCall),
    ])

    static let listRules = Tool(
        name: listRulesName,
        title: "List rules",
        description: "Lists Mail's message rules.",
        inputSchema: object(properties: [
            "limit": limit("Rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "rule")

    static let getRule = Tool(
        name: getRuleName,
        title: "Read one rule",
        description: "Reads one rule: its actions, settings and conditions.",
        inputSchema: object(
            properties: [
                "rule": string(ruleHelp),
                "limit": limit("Conditions", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
                "offset": offset,
            ], required: ["rule"]),
        annotations: readOnly, effect: .read, on: "rule")

    static let ruleActionProperties = PropertySpec.writable(Properties.rule).filter { $0.name != "run script" }

    static let createRule: Tool = {
        var properties = schema(for: ruleActionProperties)
        properties["name"] = string("The rule's name.")
        properties["conditions"] = conditionSchema
        properties["confirm"] = boolean(
            "True when the person agreed to the rule acting on mail by itself.")
        return Tool(
            name: createRuleName,
            title: "Create a rule",
            description: "Creates a message rule with the given settings and conditions.",
            inputSchema: object(properties: properties, required: ["name"]),
            annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
            effect: .create, on: "rule",
            unconfirmedBecause: "A rule that only colors, flags, marks, copies or moves messages to an ordinary mailbox loses nothing and sends nothing; one that forwards, redirects, replies, deletes or moves to Trash or Junk needs confirm=true, which the call refuses without it.")
    }()

    static let updateRule: Tool = {
        var properties = schema(for: ruleActionProperties)
        properties["rule"] = string(ruleHelp)
        properties["name"] = string("The rule's new name.")
        properties["conditions"] = conditionSchema
        properties["confirm"] = boolean(
            "True when the person agreed to the rule acting on mail by itself.")
        return Tool(
            name: updateRuleName,
            title: "Change a rule",
            description: "Changes the settings of a rule and adds conditions to it.",
            inputSchema: object(properties: properties, required: ["rule"]),
            annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
            effect: .update, on: "rule",
            unconfirmedBecause: "A change that leaves the rule acting only on how messages look, or off, loses nothing and sends nothing; one that makes it forward, redirect, reply, delete or move to Trash or Junk needs confirm=true, which the call refuses without it.")
    }()

    static let deleteRule = Tool(
        name: deleteRuleName,
        title: "Delete a rule",
        description: "Deletes one rule.",
        inputSchema: object(
            properties: [
                "rule": string(ruleHelp),
                "expected_name": string("The rule's present name."),
                "confirm": boolean("True when the person agreed to delete this rule."),
            ],
            required: ["rule", "expected_name", "confirm"]),
        annotations: destroys, effect: .delete, on: "rule")

    static let deleteRuleCondition = Tool(
        name: deleteRuleConditionName,
        title: "Delete a rule's condition",
        description: "Deletes one condition of a rule.",
        inputSchema: object(
            properties: [
                "rule": string(ruleHelp),
                "expected_name": string("The present name of the rule the condition belongs to."),
                "index": integer("The condition's number, counted from 1.", range: 1...Configuration.conditionRange),
                "confirm": boolean("True when the person agreed to delete this condition."),
            ], required: ["rule", "expected_name", "index", "confirm"]),
        annotations: destroys, effect: .delete, on: "rule condition")

    static let signatureHelp = "The name of the signature."

    static let listSignatures = Tool(
        name: listSignaturesName,
        title: "List signatures",
        description: "Lists Mail's signatures by name.",
        inputSchema: object(properties: [
            "limit": limit("Rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "signature")

    static let getSignature = Tool(
        name: getSignatureName,
        title: "Read one signature",
        description: "Reads the content of one signature.",
        inputSchema: object(
            properties: [
                "signature": string(signatureHelp),
                "character_offset": integer(
                    "Characters to skip.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "Characters to return.", range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ], required: ["signature"]),
        annotations: readOnly, effect: .read, on: "signature")

    static let createSignature = Tool(
        name: createSignatureName,
        title: "Create a signature",
        description: "Creates a signature with the given name and content.",
        inputSchema: object(
            properties: ["name": string("The signature's name."), "content": string("Its content, as plain text.")],
            required: ["name", "content"]),
        annotations: writes(), effect: .create, on: "signature")

    static let updateSignature = Tool(
        name: updateSignatureName,
        title: "Change a signature",
        description: "Changes a signature's name or content.",
        inputSchema: object(
            properties: [
                "signature": string(signatureHelp), "name": string("The new name."),
                "content": string("The new content, as plain text."),
            ], required: ["signature"]),
        annotations: writes(idempotent: true), effect: .update, on: "signature")

    static let deleteSignature = Tool(
        name: deleteSignatureName,
        title: "Delete a signature",
        description: "Deletes one signature.",
        inputSchema: object(
            properties: [
                "signature": string(signatureHelp),
                "expected_name": string("The signature's present name."),
                "confirm": boolean("True when the person agreed to delete this signature."),
            ], required: ["signature", "expected_name", "confirm"]),
        annotations: destroys, effect: .delete, on: "signature")

    static let listViewers = Tool(
        name: listViewersName,
        title: "List message viewer windows",
        description: "Lists Mail's message viewer windows.",
        inputSchema: object(properties: [
            "limit": limit("Rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "message viewer")

    static let updateViewer: Tool = {
        var properties = schema(for: PropertySpec.writable(Properties.messageViewer))
        properties["id"] = integer("The viewer's id.", range: Configuration.outgoingIdentifierRange)
        return Tool(
            name: updateViewerName,
            title: "Change a message viewer window",
            description: "Changes how a message viewer window looks.",
            inputSchema: object(properties: properties, required: ["id"]),
            annotations: writes(idempotent: true), effect: .update, on: "message viewer")
    }()

    static let listSelected = Tool(
        name: listSelectedName,
        title: "List the selected messages",
        description: "Lists the messages selected in Mail or in one message viewer window.",
        inputSchema: object(properties: [
            "message_viewer": integer("The id of a viewer window; omitted, Mail's own selection.",
                range: Configuration.outgoingIdentifierRange),
            "limit": limit("Messages", range: Configuration.searchLimitRange, default: Configuration.searchLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "message")
}
