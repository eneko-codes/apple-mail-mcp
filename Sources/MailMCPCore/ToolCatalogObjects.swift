import Foundation

extension ToolCatalog {

    static func schema(for specs: [PropertySpec], help: (PropertySpec) -> String = { "Mail's '\($0.name)'." }) -> [String: Value] {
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

    static let accountHelp = "The account, exactly as mail_list_accounts names it."

    static let getAccount = Tool(
        name: getAccountName,
        title: "Read one account",
        description: """
            Reads the properties of one account that Mail's scripting dictionary names: its \
            type, addresses, server, port, user name, authentication, delivery account, trash \
            and junk settings, and for IMAP and POP accounts their own settings. No \
            credential is read.

            Returns one line per property, marking the ones mail_update_account can change.
            """,
        inputSchema: object(properties: ["account": string(accountHelp)], required: ["account"]),
        annotations: readOnly, effect: .read, on: "account")

    static let updateAccount: Tool = {
        var properties = schema(for: PropertySpec.writable(Properties.everyAccountProperty))
        properties["account"] = string(accountHelp)
        properties["name"] = string("The account's new name.")
        properties["confirm"] = boolean(
            "Must be true when the server, port, SSL, user name, authentication or delivery account changes, or when a setting turns on deleting messages by itself.")
        return Tool(
            name: updateAccountName,
            title: "Change one account's settings",
            description: """
                Changes settings of one account, each argument being a property of Mail's \
                scripting dictionary with its spaces written as underscores; 'name' is the \
                new name, which makes the ids of that account's messages stop resolving. Pass at \
                least one. A setting that belongs to another account type (a POP setting on an \
                IMAP account) is refused. Each property is read back and the call fails when \
                Mail did not keep it. No credential can be set here.

                Returns the properties as Mail holds them now.

                Refuses a call without confirm=true when it changes the server, port, SSL, user \
                name, authentication or delivery account, because Mail then sends the account's \
                stored credential to the new place, or when it turns on deleting messages by \
                itself: emptying Trash or Junk after a number of days or on quit, deleting from a \
                POP server, or not moving deleted messages to Trash.
                """,
            inputSchema: object(properties: properties, required: ["account"]),
            annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: true),
            effect: .update, on: "account",
            unconfirmedBecause: "Only a change of server, port, SSL, user name, authentication or delivery account, or a setting that makes Mail delete mail by itself, needs confirm=true, which the call refuses without it; other settings can be set back.")
    }()

    static let listSMTPServers = Tool(
        name: listSMTPServersName,
        title: "List SMTP servers",
        description: """
            Lists the SMTP servers Mail sends through, with their settings. No credential is \
            read.

            Returns \(Configuration.objectLimit) rows to a page in Mail's order, one line \
            each with the name, server, port, user name and whether it is enabled.
            """,
        inputSchema: object(properties: [
            "limit": limit("rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "SMTP server")

    static let createMailbox = Tool(
        name: createMailboxName,
        title: "Create a mailbox",
        description: """
            Creates a mailbox with Mail's make command, in an account or inside another \
            mailbox of it.

            Returns the mailbox's account and name as Mail holds them.
            """,
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "name": string("The new mailbox's name."),
                "container": string("A mailbox of that account to create it in. Omit for the top level."),
            ], required: ["account", "name"]),
        annotations: writes(), effect: .create, on: "mailbox")

    static let updateMailbox = Tool(
        name: updateMailboxName,
        title: "Rename a mailbox",
        description: """
            Renames a mailbox. The ids of its messages stop resolving, because they hold the \
            mailbox's name.

            Returns a line saying the mailbox was renamed, from its old account and name to the name Mail holds now.
            """,
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "mailbox": string("The mailbox, exactly as mail_list_mailboxes names it."),
                "name": string("The new name."),
            ], required: ["account", "mailbox", "name"]),
        annotations: writes(idempotent: true), effect: .update, on: "mailbox")

    static let deleteMailbox = Tool(
        name: deleteMailboxName,
        title: "Delete a mailbox",
        description: """
            Deletes a mailbox with Mail's delete command, and the messages in it. Whether \
            they are kept in a Trash mailbox depends on the account and is not reported.

            Returns a line saying the mailbox was deleted, by its account and name, and whether Mail still \
            lists it afterwards.

            Refuses a call whose expected_name differs from the mailbox's present name, naming both, and a \
            call without confirm=true, which states that the person has agreed to delete this mailbox and \
            what it holds. Nothing is deleted in either case.
            """,
        inputSchema: object(
            properties: [
                "account": string(accountHelp),
                "mailbox": string("The mailbox, exactly as mail_list_mailboxes names it."),
                "expected_name": string(
                    "The mailbox's name as mail_list_mailboxes shows it, compared with the name Mail holds now, ignoring letter case and surrounding spaces."),
                "confirm": boolean("Must be true. Without it nothing is deleted."),
            ], required: ["account", "mailbox", "expected_name", "confirm"]),
        annotations: destroys, effect: .delete, on: "mailbox")

    static let updateMessage: Tool = {
        var properties = schema(for: PropertySpec.writable(Properties.messageState))
        properties["ids"] = messageIDs
        properties["expected_names"] = stringArray(
            """
            The subject of each message, in the same order as ids, exactly as the lines of mail_search show it \
            ("(no subject)" for an empty one). Required with junk_mail_status=true, optional otherwise. Each is \
            compared with the subject Mail holds now, ignoring letter case and surrounding spaces, before \
            anything is changed; a difference refuses the call and names both.
            """)
        properties["confirm"] = boolean("Must be true with junk_mail_status=true, because Mail moves the messages to Junk, which it empties by itself. Not needed for any other property.")
        return Tool(
            name: updateMessageName,
            title: "Change the state of messages",
            description: """
                Sets the read status, flagged status, flag index, junk mail status or \
                background color of received messages, with each property of Mail's scripting \
                dictionary named as an argument. Pass at least one. At most \
                \(Configuration.messageBatchLimit) ids a call; an id that no longer resolves \
                is skipped and listed. Each state is read back from Mail, except for a message that Mail has \
                already moved out of its mailbox: junk_mail_status=true makes Mail move the messages to \
                Junk, which empties itself, so their ids stop resolving and their state cannot be read back.

                Returns how many messages were changed, each by its subject, sender and date (the first \
                \(Configuration.receiptNames), then the count), the properties set and the ids that were not found.

                Refuses a call whose expected_names differ from the present subjects, naming both, and \
                junk_mail_status=true without expected_names and confirm=true. Nothing is changed in either case.
                """,
            inputSchema: object(properties: properties, required: ["ids"]),
            annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false),
            effect: .update, on: "message",
            unconfirmedBecause: "Read status, flags and color are ordinary edits that can be set back; only junk_mail_status=true, which moves the messages to Junk, needs expected_names and confirm=true, which the call refuses without.")
    }()

    static let getMessageSource = Tool(
        name: getMessageSourceName,
        title: "Read a message's source or headers",
        description: """
            Reads the raw source of one message, or all its headers, as Mail holds them. \
            Reading it does not mark the message as read.

            Returns the text in a window of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "part": enumeration("What to read.", ["source", "all_headers"]),
                "character_offset": integer(
                    "Number of characters to skip. A result that does not hold all of it says the value to pass for the rest.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "The most characters to return.", range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ], required: ["id", "part"]),
        annotations: readOnly, effect: .read, on: "message")

    static let listAttachments = Tool(
        name: listAttachmentsName,
        title: "List a message's attachments",
        description: """
            Lists the attachments of one received message.

            Returns \(Configuration.attachmentLimit) rows to a page in Mail's order, one line each with the \
            attachment's id, name, MIME type, approximate size and whether Mail has \
            downloaded it.
            """,
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "limit": limit("attachments", range: Configuration.objectLimitRange, default: Configuration.attachmentLimit),
                "offset": offset,
            ], required: ["id"]),
        annotations: readOnly, effect: .read, on: "attachment")

    static let saveAttachment = Tool(
        name: saveAttachmentName,
        title: "Save an attachment to Downloads",
        description: """
            Has Mail save one attachment of a received message into the Downloads folder, \
            under its own name, with a "/" or ":" or a control character turned into "-", a leading "." made visible and the name cut to \(Configuration.fileNameBytes) bytes: the name comes from the received message and is never trusted. Mail writes the file under a \
            temporary name nobody else has, and the file is then given its own name, so it never overwrites: a name that is taken gets a number \
            (\"report 2.pdf\"). The attachment must have been downloaded by Mail. The call fails if no file landed.

            Returns the path of the saved file and its size, and says so when the name it was saved under is not the attachment's own.
            """,
        inputSchema: object(
            properties: [
                "id": string(messageIDHelp),
                "attachment": string("The attachment's id, as mail_list_attachments lists it."),
            ], required: ["id", "attachment"]),
        annotations: writes(), effect: .create, on: "attachment")

    static let ruleHelp = "The rule, exactly as mail_list_rules names it."

    static let conditionSchema: Value = .object([
        "type": .string("array"),
        "description": .string(
            "Conditions to add, at most \(Configuration.conditionsPerCall): each an object with 'rule_type', and as the type needs 'qualifier', 'header' and 'expression'."),
        "items": .object([
            "type": .string("object"),
            "properties": .object(schema(for: Properties.ruleCondition)),
            "required": .array([.string("rule_type")]),
            "additionalProperties": .bool(false),
        ]),
    ])

    static let listRules = Tool(
        name: listRulesName,
        title: "List rules",
        description: """
            Lists Mail's message rules.

            Returns \(Configuration.objectLimit) rows to a page in Mail's order, one line each \
            with the name, whether it is enabled and whether all its conditions must be met.
            """,
        inputSchema: object(properties: [
            "limit": limit("rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "rule")

    static let getRule = Tool(
        name: getRuleName,
        title: "Read one rule",
        description: """
            Reads one rule: its actions, settings and conditions.

            Returns one line per property, each value cut at \(Configuration.propertyValueWidth) \
            characters, and \(Configuration.objectLimit) conditions to a page in Mail's order, \
            numbered from 1 as mail_delete_rule_condition counts them.
            """,
        inputSchema: object(
            properties: [
                "rule": string(ruleHelp),
                "limit": limit("conditions", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
                "offset": offset,
            ], required: ["rule"]),
        annotations: readOnly, effect: .read, on: "rule")

    static let ruleActionProperties = PropertySpec.writable(Properties.rule).filter { $0.name != "run script" }

    static let createRule: Tool = {
        var properties = schema(for: ruleActionProperties)
        properties["name"] = string("The rule's name.")
        properties["conditions"] = conditionSchema
        properties["confirm"] = boolean(
            "Must be true when the rule forwards, redirects, replies, deletes or moves messages to a Trash or Junk mailbox, because it then acts on mail by itself.")
        return Tool(
            name: createRuleName,
            title: "Create a rule",
            description: """
                Creates a message rule with Mail's make command, with the settings and the \
                conditions given. A rule that runs a script cannot be made here.

                Returns a line saying the rule was created, by name, with how many conditions it was given.

                Refuses a rule that forwards, redirects, replies, deletes or moves messages to a Trash or \
                Junk mailbox without confirm=true, which states that the person has agreed to mail being \
                acted on by itself whenever the rule matches.
                """,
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
            "Must be true when the rule, as it will be, forwards, redirects, replies, deletes or moves messages to a Trash or Junk mailbox, and the change switches it on, adds a condition, makes it match on any condition or sets one of those actions.")
        return Tool(
            name: updateRuleName,
            title: "Change a rule",
            description: """
                Changes the settings of a rule and adds conditions to it; a condition is \
                removed with mail_delete_rule_condition. Pass at least one. Each setting is \
                read back.

                Returns a line saying the rule was changed, by name, with how many settings and conditions were set.

                Refuses a change without confirm=true when the rule, as it will be, forwards, redirects, \
                replies, deletes or moves messages to a Trash or Junk mailbox and the change sets one \
                of those actions, switches the rule on, adds a condition or makes it match on any \
                condition, because the rule then acts on mail by itself.
                """,
            inputSchema: object(properties: properties, required: ["rule"]),
            annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: true),
            effect: .update, on: "rule",
            unconfirmedBecause: "A change that leaves the rule acting only on how messages look, or off, loses nothing and sends nothing; one that makes it forward, redirect, reply, delete or move to Trash or Junk needs confirm=true, which the call refuses without it.")
    }()

    static let deleteRule = Tool(
        name: deleteRuleName,
        title: "Delete a rule",
        description: """
            Deletes a rule with Mail's delete command. It cannot be undone from here.

            Returns a line saying the rule was deleted, by name, and whether Mail still lists it afterwards.

            Refuses a call whose expected_name differs from the rule's present name, naming both, and a call \
            without confirm=true. Nothing is deleted in either case.
            """,
        inputSchema: object(
            properties: [
                "rule": string(ruleHelp),
                "expected_name": string(
                    "The rule's name as mail_list_rules shows it, compared with the name Mail holds now, ignoring letter case and surrounding spaces."),
                "confirm": boolean("Must be true. Without it nothing is deleted."),
            ],
            required: ["rule", "expected_name", "confirm"]),
        annotations: destroys, effect: .delete, on: "rule")

    static let deleteRuleCondition = Tool(
        name: deleteRuleConditionName,
        title: "Delete a rule's condition",
        description: """
            Deletes one condition of a rule, which cannot be undone from here. The conditions \
            after it move up by one.

            Returns a line saying the condition was deleted, by its number, its rule, its type, qualifier \
            and expression (the expression cut to \(Configuration.subjectWidth) characters), and how many \
            conditions the rule holds afterwards.

            Refuses a call whose expected_name differs from the rule's present name, naming both, and a call \
            without confirm=true. Nothing is deleted in either case.
            """,
        inputSchema: object(
            properties: [
                "rule": string(ruleHelp),
                "expected_name": string(
                    "The name of the rule the condition belongs to, as mail_list_rules shows it, compared with the name Mail holds now, ignoring letter case and surrounding spaces."),
                "index": integer("The condition's number, counted from 1.", range: 1...Configuration.conditionRange),
                "confirm": boolean("Must be true. Without it nothing is deleted."),
            ], required: ["rule", "expected_name", "index", "confirm"]),
        annotations: destroys, effect: .delete, on: "rule condition")

    static let signatureHelp = "The signature, exactly as mail_list_signatures names it."

    static let listSignatures = Tool(
        name: listSignaturesName,
        title: "List signatures",
        description: """
            Lists Mail's signatures by name.

            Returns \(Configuration.objectLimit) rows to a page in Mail's order.
            """,
        inputSchema: object(properties: [
            "limit": limit("rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "signature")

    static let getSignature = Tool(
        name: getSignatureName,
        title: "Read one signature",
        description: """
            Reads one signature's content. Mail returns the styled version over the plain \
            text when there is one, as plain text here.

            Returns the content in a window of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(
            properties: [
                "signature": string(signatureHelp),
                "character_offset": integer(
                    "Number of characters to skip. A result that does not hold all of it says the value to pass for the rest.",
                    range: Configuration.characterOffsetRange, default: 0),
                "max_characters": integer(
                    "The most characters to return.", range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ], required: ["signature"]),
        annotations: readOnly, effect: .read, on: "signature")

    static let createSignature = Tool(
        name: createSignatureName,
        title: "Create a signature",
        description: """
            Creates a signature with Mail's make command.

            Returns the signature's name as Mail holds it.
            """,
        inputSchema: object(
            properties: ["name": string("The signature's name."), "content": string("Its content, as plain text.")],
            required: ["name", "content"]),
        annotations: writes(), effect: .create, on: "signature")

    static let updateSignature = Tool(
        name: updateSignatureName,
        title: "Change a signature",
        description: """
            Changes a signature's name or content. Pass at least one; the content is replaced \
            whole and Mail keeps it as plain text.

            Returns the signature as Mail holds it now.
            """,
        inputSchema: object(
            properties: [
                "signature": string(signatureHelp), "name": string("The new name."),
                "content": string("The new content, as plain text."),
            ], required: ["signature"]),
        annotations: writes(idempotent: true), effect: .update, on: "signature")

    static let deleteSignature = Tool(
        name: deleteSignatureName,
        title: "Delete a signature",
        description: """
            Deletes a signature with Mail's delete command. It cannot be undone from here.

            Returns a line saying the signature was deleted, by name, and whether Mail still lists it afterwards.

            Refuses a call whose expected_name differs from the signature's present name, naming both, and a \
            call without confirm=true. Nothing is deleted in either case.
            """,
        inputSchema: object(
            properties: [
                "signature": string(signatureHelp),
                "expected_name": string(
                    "The signature's name as mail_list_signatures shows it, compared with the name Mail holds now, ignoring letter case and surrounding spaces."),
                "confirm": boolean("Must be true. Without it nothing is deleted."),
            ], required: ["signature", "expected_name", "confirm"]),
        annotations: destroys, effect: .delete, on: "signature")

    static let listViewers = Tool(
        name: listViewersName,
        title: "List message viewer windows",
        description: """
            Lists Mail's message viewer windows with their sort column, sort direction, \
            visible panes and columns.

            Returns \(Configuration.objectLimit) rows to a page in Mail's order, each with its id.
            """,
        inputSchema: object(properties: [
            "limit": limit("rows", range: Configuration.objectLimitRange, default: Configuration.objectLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "message viewer")

    static let updateViewer: Tool = {
        var properties = schema(for: PropertySpec.writable(Properties.messageViewer))
        properties["id"] = integer("The viewer's id, as mail_list_message_viewers lists it.", range: Configuration.outgoingIdentifierRange)
        return Tool(
            name: updateViewerName,
            title: "Change a message viewer window",
            description: """
                Changes how a message viewer window looks: its sort column and direction, \
                whether the mailbox list and the preview pane are visible, and which columns \
                show. It changes what is on the person's screen. Pass at least one.

                Returns the viewer as Mail holds it now.
                """,
            inputSchema: object(properties: properties, required: ["id"]),
            annotations: writes(idempotent: true), effect: .update, on: "message viewer")
    }()

    static let listSelected = Tool(
        name: listSelectedName,
        title: "List the selected messages",
        description: """
            Lists the messages selected in Mail, or in one message viewer window. It reads \
            what is on the person's screen.

            Returns \(Configuration.searchLimit) messages to a page in Mail's order, one line \
            each with date received, sender, subject, mailbox and the id written account/mailbox/number; \
            sender and subject are cut to \(Configuration.senderWidth) and \(Configuration.subjectWidth) characters.
            """,
        inputSchema: object(properties: [
            "message_viewer": integer(
                "A viewer's id, as mail_list_message_viewers lists it. Omit for Mail's own selection.",
                range: Configuration.outgoingIdentifierRange),
            "limit": limit("messages", range: Configuration.searchLimitRange, default: Configuration.searchLimit),
            "offset": offset,
        ]),
        annotations: readOnly, effect: .read, on: "message")
}
