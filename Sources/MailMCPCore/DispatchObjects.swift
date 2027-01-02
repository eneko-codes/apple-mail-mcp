import Foundation

extension MailTools {

    private func object(_ found: [String: PropertyValue]?, _ what: String, _ listedBy: String) throws -> [String: PropertyValue] {
        guard let found else { throw ToolError.notListed(what: what, listedBy: listedBy) }
        return found
    }

    private func requireChange(_ values: [String: PropertyValue], _ tool: String) throws {
        guard !values.isEmpty else { throw ToolError.nothingToChange(tool: tool) }
    }

    private func needConfirm(_ arguments: Arguments, _ tool: String) throws {
        guard try arguments.bool("confirm") else { throw ToolError.confirmationRequired(tool: tool) }
    }

    private func accountObject(_ name: String) -> TouchedObject { TouchedObject(name: name) }
    private func ruleObject(_ name: String) -> TouchedObject { TouchedObject(name: name) }
    private func signatureObject(_ name: String) -> TouchedObject { TouchedObject(name: name) }
    private func viewerObject(_ id: Int) -> TouchedObject {
        TouchedObject(name: "Message viewer window \(id)", identifier: String(id))
    }

    private func presentName(_ values: [String: PropertyValue]?, what: String, listedBy: String) throws -> String {
        guard let values else { throw ToolError.notListed(what: what, listedBy: listedBy) }
        return try values.required("name").shown
    }

    private func goneAfterDelete(_ object: MailObject) async throws -> String {
        let spec = Properties.specs(for: object).first { $0.name == "name" } ?? Properties.signature[0]
        let still = try await store.values(of: object, [spec]) != nil
        return still
            ? "Mail still lists it after the delete, so it is not known to be gone."
            : "Read back from Mail: it is no longer listed."
    }

    func getAccount(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("account")
        concerning([accountObject(name)])
        let kind = try object(
            try await store.values(of: .account(name), [Properties.accountCommon[2]]), "account", ToolCatalog.accountsName)
        let type = try kind.required("account type").shown
        let specs = Properties.account(ofType: type)
        let values = try object(try await store.values(of: .account(name), specs), "account", ToolCatalog.accountsName)
        return ToolReply(format.properties("Account \(Format.oneLine(name))", specs, values), objects: [accountObject(name)])
    }

    static let accountSettingsThatLeaveTheMac: Set = [
        "server name", "port", "uses ssl", "user name", "authentication", "delivery account",
    ]

    static func accountSettingsDeleteMail(_ values: [String: PropertyValue]) -> Bool {
        let turnedOn = [
            "empty trash on quit", "empty junk messages on quit", "delete mail on server",
            "delete messages when moved from inbox",
        ]
        if turnedOn.contains(where: { values[$0] == .boolean(true) }) { return true }
        if values["move deleted messages to trash"] == .boolean(false) { return true }
        if case .integer(let days)? = values["delayed message deletion interval"], days >= 0 { return true }
        return ["empty trash frequency", "empty junk messages frequency"].contains { name in
            if case .integer(let days)? = values[name] { return days >= 0 }
            return false
        }
    }

    func updateAccount(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("account")
        let values = try arguments.propertyValues(Properties.accountSettings)
        try requireChange(values, ToolCatalog.updateAccountName)
        concerning([accountObject(name)])
        if !Self.accountSettingsThatLeaveTheMac.isDisjoint(with: values.keys) || Self.accountSettingsDeleteMail(values) {
            try needConfirm(arguments, ToolCatalog.updateAccountName)
        }
        let kind = try object(
            try await store.values(of: .account(name), [Properties.accountCommon[2]]), "account", ToolCatalog.accountsName)
        let type = try kind.required("account type").shown
        let allowed = Set(Properties.account(ofType: type).map(\.name))
        for property in values.keys.sorted() where !allowed.contains(property) {
            throw ToolError.notForAccountType(property: property, type: type)
        }
        let current = try await verified(values, of: .account(name), what: "account", listedBy: ToolCatalog.accountsName)
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, format.changed("Changed. Mail now holds:", Properties.accountSettings, current)),
            objects: [accountObject(name)])
    }

    func renameAccount(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.requiredString("account")
        let expected = try arguments.requiredString("expected_name")
        let name = try arguments.requiredString("name")
        concerning([accountObject(account)])
        let present = try presentName(
            try await store.values(of: .account(account), [Properties.accountCommon[0]]), what: "account",
            listedBy: ToolCatalog.accountsName)
        try requireName(expected, is: present, kind: "account")
        let current = try await verified(["name": .text(name)], of: .account(account), what: "account", listedBy: ToolCatalog.accountsName)
        let now = current["name"]?.shown ?? name
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices,
                "Renamed the account \(Format.oneLine(present)) to \(Format.oneLine(now)). The ids of its messages no longer resolve: run mail_search again."),
            objects: [accountObject(now)])
    }

    func listSMTPServers(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(defaultLimit: Configuration.objectLimit, limits: Configuration.objectLimitRange)
        let result = try await store.list(.smtpServer, in: nil, Properties.smtpServer, offset: page.offset, limit: page.limit)
        return paged(arguments, result, page, "SMTP servers", object: { TouchedObject(name: $0["name"]?.shown ?? "SMTP server") }) { shown in
            format.objectList("SMTP server", shown, empty: "No SMTP servers.") { row in
                "\(Format.oneLine(row["name"]?.shown ?? ""))  \(row["server name"]?.shown ?? ""):\(row["port"]?.shown ?? "")  "
                    + "user \(Format.oneLine(row["user name"]?.shown ?? ""))  "
                    + row["enabled"].flag("enabled", "disabled")
            }
        }
    }

    private func paged(
        _ arguments: Arguments, _ result: ObjectPage, _ page: (limit: Int, offset: Int), _ things: String,
        object: ([String: PropertyValue]) -> TouchedObject, render: (ObjectPage) -> String
    ) -> ToolReply {
        var shown: [[String: PropertyValue]] = []
        let text = ToolStandard.fitting(page.limit) { size in
            let rows = Array(result.rows.prefix(size))
            shown = rows
            let position = Notice.page(offset: page.offset, count: rows.count, total: result.total, things: things)
            return ToolStandard.withNotices(
                arguments.notices + [position].compactMap { $0 },
                render(ObjectPage(total: result.total, rows: rows)))
        }
        return ToolReply(text, objects: shown.map(object), count: result.total)
    }

    func createMailbox(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.requiredString("account")
        let name = try arguments.requiredString("name")
        let container = try arguments.optionalString("container")
        let parent: MailObject = container.map { .mailbox(account: account, name: $0) } ?? .account(account)
        concerning([accountObject(account)])
        let created = try await store.createObject(.mailbox, properties: ["name": .text(name)], in: parent)
        guard case .mailbox(let owner, let made) = created else {
            return ToolReply("Created.", objects: [accountObject(account)])
        }
        let shown = Names.mailbox(account: owner.isEmpty ? account : owner, name: made)
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, "Created mailbox \(Format.oneLine(shown))" + (container.map { " inside \(Format.oneLine($0))" } ?? "") + "."),
            objects: [Self.mailboxObject(account: owner.isEmpty ? account : owner, name: made)])
    }

    func renameMailbox(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.requiredString("account")
        let mailbox = try arguments.requiredString("mailbox")
        let expected = try arguments.requiredString("expected_name")
        let name = try arguments.requiredString("name")
        concerning([Self.mailboxObject(account: account, name: mailbox)])
        let target = MailObject.mailbox(account: account, name: mailbox)
        let present = try presentName(
            try await store.values(of: target, [Properties.mailbox[0]]), what: "mailbox", listedBy: ToolCatalog.mailboxesName)
        try requireName(expected, is: present, kind: "mailbox")
        let current = try await verified(["name": .text(name)], of: target, what: "mailbox", listedBy: ToolCatalog.mailboxesName)
        let now = current["name"]?.shown ?? name
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices,
                "Renamed \(Format.oneLine(Names.mailbox(account: account, name: mailbox))) to \(Format.oneLine(now)). The ids of its messages no longer resolve: run mail_search again."),
            objects: [Self.mailboxObject(account: account, name: now)])
    }

    func deleteMailbox(_ arguments: Arguments) async throws -> ToolReply {
        let account = try arguments.requiredString("account")
        let mailbox = try arguments.requiredString("mailbox")
        let expected = try arguments.requiredString("expected_name")
        try needConfirm(arguments, ToolCatalog.deleteMailboxName)
        let target = MailObject.mailbox(account: account, name: mailbox)
        let present = try presentName(
            try await store.values(of: target, [Properties.mailbox[0]]), what: "mailbox", listedBy: ToolCatalog.mailboxesName)
        let touched = Self.mailboxObject(account: account, name: present)
        concerning([touched])
        try requireName(expected, is: present, kind: "mailbox")
        try await store.deleteObject(target)
        let after = try await goneAfterDelete(target)
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, "Deleted mailbox \(Format.oneLine(Names.mailbox(account: account, name: present))) and the messages in it. \(after)"),
            objects: [touched])
    }

    func updateMessage(_ arguments: Arguments) async throws -> ToolReply {
        let values = try arguments.propertyValues(Properties.messageSettings)
        try requireChange(values, ToolCatalog.updateMessageName)
        let batch = try arguments.messageBatch(requiringNames: false)
        return try await changeMessages(batch, values: values, arguments)
    }

    func junk(_ arguments: Arguments) async throws -> ToolReply {
        let batch = try arguments.messageBatch(requiringNames: true)
        try needConfirm(arguments, ToolCatalog.junkName)
        return try await changeMessages(batch, values: ["junk mail status": .boolean(true)], arguments)
    }

    private func changeMessages(
        _ batch: [(id: EmailID, expected: String?)], values: [String: PropertyValue], _ arguments: Arguments
    ) async throws -> ToolReply {
        let present = try await presentMessages(batch)
        var processed = 0
        var missing: [EmailID] = []
        var leftTheMailbox = 0
        var changedNames: [String] = []
        for (index, entry) in batch.enumerated() {
            do {
                guard let current = try await store.setValues(values, of: .message(entry.id)) else {
                    missing.append(entry.id)
                    continue
                }
                for (name, wanted) in values {
                    if case .unread(let number)? = current[name] { throw ToolError.notReadBack(property: name, number: number) }
                    if let read = current[name], !Self.same(read, wanted) { throw ToolError.writeNotKept(property: name) }
                }
                processed += 1
                if current.isEmpty { leftTheMailbox += 1 }
                if let found = present[index] { changedNames.append(format.messageName(found)) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let moved = values["junk mail status"] != nil ? ", and they may have moved to Junk, so their ids are stale" : ""
                throw ToolError.stoppedAfter(
                    done: "\(processed) of \(batch.count) messages were changed\(moved)\(changedNames.isEmpty ? "" : " (" + Format.namesInLine(changedNames) + ")"); \(missing.count) were not found",
                    detail: (error as? ToolError)?.message ?? error.localizedDescription)
            }
        }
        var reply = messageReceipt(
            BatchOutcome(processed: processed, missing: missing), did: "Changed", batch: batch, present: present,
            destination: nil, notices: arguments.notices)
        let set = values.keys.sorted().map { "\($0) = \(values[$0]?.shown ?? "")" }.joined(separator: ", ")
        let readBack = processed - leftTheMailbox
        reply.text += "\n\nSet: \(set). Read back from Mail for \(Format.plural(readBack, "message"))"
            + (leftTheMailbox > 0 ? "; \(Format.plural(leftTheMailbox, "message")) had already left the mailbox, so their state could not be read back." : ".")
        if values["junk mail status"] != nil {
            reply.text += "\n\nMail may have moved the messages (to Junk): run mail_search again before using their ids."
        }
        return reply
    }

    func getMessageSource(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.messageID("id")
        guard let part = try arguments.choice("part", from: ["source", "all_headers"]) else {
            throw ToolError.missingArgument("part")
        }
        let window = try arguments.window()
        let spec = part == "source" ? Properties.messageSource : Properties.messageHeaders
        let values = try object(try await store.values(of: .message(id), [spec]), "message", ToolCatalog.searchName)
        let named = try await store.summaries(of: [id]).first ?? nil
        let touched = named.map { [format.touched($0)] } ?? []
        concerning(touched)
        let whole = values[spec.name]?.shown ?? ""
        let text = ToolStandard.fitting(window.maxCharacters) {
            let cut = ToolStandard.window(
                of: whole, characterOffset: window.characterOffset, maxCharacters: $0, label: "Message \(part.replacingOccurrences(of: "_", with: " "))")
            return ToolStandard.withNotices(arguments.notices + [cut.notice].compactMap { $0 }, cut.text)
        }
        return ToolReply(text, objects: touched)
    }

    func listAttachments(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.messageID("id")
        let page = try arguments.page(defaultLimit: Configuration.attachmentLimit, limits: Configuration.objectLimitRange)
        _ = try object(try await store.values(of: .message(id), [Properties.messageFacts[1]]), "message", ToolCatalog.searchName)
        let result = try await store.list(.attachment, in: .message(id), Properties.attachment, offset: page.offset, limit: page.limit)
        return paged(
            arguments, result, page, "attachments",
            object: { TouchedObject(name: $0["name"]?.shown ?? "attachment", identifier: $0["id"]?.shown) }
        ) { shown in
            format.attachments(shown, offset: page.offset)
        }
    }

    func saveAttachment(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.messageID("id")
        let attachment = try arguments.requiredString("attachment")
        let folder = try files.destination()
        let target = MailObject.attachment(message: id, id: attachment)
        let facts = try object(
            try await store.values(of: target, [Properties.attachment[1], Properties.attachment[4]]), "attachment",
            ToolCatalog.listAttachmentsName)
        guard try facts.required("downloaded") == .boolean(true) else { throw ToolError.notDownloaded }
        let name: String
        if case .text(let own)? = facts["name"], !own.isEmpty { name = own } else { name = "attachment" }
        concerning([TouchedObject(name: name, identifier: attachment)])
        let staged = MailFiles.stagingURL(for: name, in: folder)
        do {
            try await store.saveAttachment(target, toPath: staged.path)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        let saved = try MailFiles.settle(staged, as: name)
        let renamed =
            saved.url.lastPathComponent == name
            ? "" : " The attachment's own name in the message is '\(ToolStandard.echo(Format.oneLine(name)))'; it was saved under the name above."
        return ToolReply(
            ToolStandard.withNotices(arguments.notices, "Saved \(saved.byteCount) bytes to \(saved.url.path).\(renamed)"),
            objects: [TouchedObject(name: saved.url.lastPathComponent, identifier: saved.url.path)])
    }

    func listSelected(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(defaultLimit: Configuration.searchLimit, limits: Configuration.searchLimitRange)
        let viewer = try arguments.optionalIdentifier("message_viewer", in: Configuration.outgoingIdentifierRange)
        let source: MailObject = viewer.map { .messageViewer($0) } ?? .application
        let listing = try await store.messages(
            of: source, property: (viewer == nil ? MailTerms.applicationSelection : MailTerms.viewerSelection).code.description, offset: page.offset, limit: page.limit)
        let scope = viewer.map { "selected in message viewer \($0)" } ?? "selected in Mail"
        var rows: [MessageSummary] = []
        let text = ToolStandard.fitting(page.limit) { size in
            rows = Array(listing.rows.prefix(size))
            let everyRowShown = rows.count == listing.rows.count
            var notices = arguments.notices + Format.clipNotices(for: rows)
            if everyRowShown, let unread = unreadableNotice(listing.unreadable, first: listing.firstProblem, things: "messages") {
                notices.append(unread)
            }
            let covered = rows.count + (everyRowShown ? listing.unreadable : 0)
            let position = Notice.page(offset: page.offset, count: covered, total: listing.total, things: "messages")
            return ToolStandard.withNotices(
                notices + [position].compactMap { $0 },
                format.searchResults(rows: rows, total: listing.total, ordered: "In Mail's order", describing: scope))
        }
        return ToolReply(text, objects: rows.map(format.touched), count: listing.total)
    }

    func listRules(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(defaultLimit: Configuration.objectLimit, limits: Configuration.objectLimitRange)
        let specs = Array(Properties.rule.prefix(3))
        let result = try await store.list(.rule, in: nil, specs, offset: page.offset, limit: page.limit)
        return paged(arguments, result, page, "rules", object: { ruleObject($0["name"]?.shown ?? "rule") }) { shown in
            format.objectList("rule", shown, empty: "Mail has no rules.") { row in
                "\(Format.oneLine(row["name"]?.shown ?? ""))  \(row["enabled"].flag("enabled", "disabled"))  "
                    + row["all conditions must be met"].flag("all conditions", "any condition")
            }
        }
    }

    func getRule(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("rule")
        concerning([ruleObject(name)])
        let page = try arguments.page(defaultLimit: Configuration.objectLimit, limits: Configuration.objectLimitRange)
        let values = try object(try await store.values(of: .rule(name), Properties.rule), "rule", ToolCatalog.listRulesName)
        let conditions = try await store.list(
            .ruleCondition, in: .rule(name), Properties.ruleCondition, offset: page.offset, limit: page.limit)
        let heading = format.properties("Rule \(Format.oneLine(name))", Properties.rule, values)
        let text = ToolStandard.fitting(page.limit) { size in
            let rows = Array(conditions.rows.prefix(size))
            var text = heading + "\n\n" + (conditions.total == 0 ? "No conditions." : Format.plural(conditions.total, "condition") + ":")
            var longest = 0
            for (index, row) in rows.enumerated() {
                text += "\n  \(page.offset + index + 1)  \(row["rule type"]?.shown ?? "")  \(row["qualifier"]?.shown ?? "")  "
                    + "header \(Format.clip(Format.oneLine(row["header"]?.shown ?? ""), to: Configuration.propertyValueWidth))  "
                    + "expression \(Format.clip(Format.oneLine(row["expression"]?.shown ?? ""), to: Configuration.propertyValueWidth))"
                longest = max(longest, Format.oneLine(row["expression"]?.shown ?? "").count, Format.oneLine(row["header"]?.shown ?? "").count)
            }
            let position = Notice.page(offset: page.offset, count: rows.count, total: conditions.total, things: "conditions")
            let cut = longest > Configuration.propertyValueWidth
                ? Notice.cutForGood(limit: Configuration.propertyValueWidth, total: longest) : nil
            let shared = rows.contains { $0["rule type"] == .choice(Self.sharedRuleType) } ? Self.sharedRuleTypeNotice : nil
            return ToolStandard.withNotices(arguments.notices + [cut, shared, position].compactMap { $0 }, text)
        }
        return ToolReply(text, objects: [ruleObject(name)])
    }

    static let sharedRuleType = "sender is not member of group"

    static let sharedRuleTypeNotice =
        "A condition shown as 'sender is not member of group' may really be 'sender is VIP': "
        + "Mail's dictionary gives both the same code, tsig, so they cannot be told apart."

    private func conditionValues(_ arguments: Arguments) throws -> [[String: PropertyValue]] {
        try arguments.objects(
            "conditions", limit: Configuration.conditionsPerCall,
            allowed: Properties.ruleCondition.map(\.argument), required: ["rule_type"]
        ).map { try $0.propertyValues(Properties.ruleCondition) }
    }

    func createRule(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("name")
        concerning([ruleObject(name)])
        var values = try arguments.propertyValues(Properties.rule)
        values["name"] = .text(name)
        let conditions = try conditionValues(arguments)
        try await requireConfirmationForNewRule(values, arguments)
        if try await store.values(of: .rule(name), [Properties.rule[0]]) != nil {
            throw ToolError.alreadyExists(what: "rule", name: name)
        }
        let switchedOnLast = !conditions.isEmpty && values["enabled"] != .boolean(false)
        var created = values
        if switchedOnLast { created["enabled"] = .boolean(false) }
        _ = try await store.createObject(.rule, properties: created, in: nil)
        do {
            for condition in conditions { _ = try await store.createObject(.ruleCondition, properties: condition, in: .rule(name)) }
            if switchedOnLast {
                _ = try await verified(
                    ["enabled": .boolean(true)], of: .rule(name), what: "rule", listedBy: ToolCatalog.listRulesName)
            }
        } catch {
            let removed = (try? await store.deleteObject(.rule(name))) != nil
            let left = switchedOnLast ? "the half-made rule is still in Mail, switched off, and must be deleted" : "the half-made rule is still in Mail and must be deleted"
            throw ToolError.stoppedAfter(
                done: "creating rule \(ToolStandard.echo(name)) (\(removed ? "the half-made rule was removed again" : left))",
                detail: (error as? ToolError)?.message ?? error.localizedDescription)
        }
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, "Created rule \(Format.oneLine(name)) with \(Format.plural(conditions.count, "condition"))."),
            objects: [ruleObject(name)])
    }

    func updateRule(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("rule")
        concerning([ruleObject(name)])
        let values = try arguments.propertyValues(Properties.rule)
        let conditions = try conditionValues(arguments)
        guard !values.isEmpty || !conditions.isEmpty else { throw ToolError.nothingToChange(tool: ToolCatalog.updateRuleName) }
        try requireConfirmationForStaticRuleChange(values, arguments)
        let existing = try object(try await store.values(of: .rule(name), Properties.rule), "rule", ToolCatalog.listRulesName)
        try await requireConfirmationForRuleChange(
            existing: existing, values: values, addsConditions: !conditions.isEmpty, arguments)
        if case .text(let renamed)? = values["name"], renamed != name,
            try await store.values(of: .rule(renamed), [Properties.rule[0]]) != nil
        {
            throw ToolError.alreadyExists(what: "rule", name: renamed)
        }
        var current = name
        var done = "nothing was changed"
        do {
            if !values.isEmpty {
                done = "the settings were sent to Mail"
                let read = try await verified(values, of: .rule(name), what: "rule", listedBy: ToolCatalog.listRulesName)
                if case .text(let renamed)? = read["name"] { current = renamed }
                done = Format.plural(values.count, "setting") + " changed"
            }
            var added = 0
            for condition in conditions {
                _ = try await store.createObject(.ruleCondition, properties: condition, in: .rule(current))
                added += 1
                done = Format.plural(values.count, "setting") + " changed and " + Format.plural(added, "condition") + " added"
            }
        } catch {
            throw ToolError.stoppedAfter(
                done: done, detail: (error as? ToolError)?.message ?? error.localizedDescription)
        }
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices,
                "Changed rule \(Format.oneLine(current)): \(Format.plural(values.count, "setting")), \(Format.plural(conditions.count, "condition")) added."),
            objects: [ruleObject(current)])
    }

    func deleteRule(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("rule")
        let expected = try arguments.requiredString("expected_name")
        try needConfirm(arguments, ToolCatalog.deleteRuleName)
        let target = MailObject.rule(name)
        let present = try presentName(
            try await store.values(of: target, [Properties.rule[0]]), what: "rule", listedBy: ToolCatalog.listRulesName)
        concerning([ruleObject(present)])
        try requireName(expected, is: present, kind: "rule")
        try await store.deleteObject(target)
        let after = try await goneAfterDelete(target)
        return ToolReply(
            ToolStandard.withNotices(arguments.notices, "Deleted rule \(Format.oneLine(present)). \(after)"),
            objects: [ruleObject(present)])
    }

    func deleteRuleCondition(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("rule")
        let expected = try arguments.requiredString("expected_name")
        let index = try arguments.boundedIdentifier("index", in: 1...Configuration.conditionRange)
        try needConfirm(arguments, ToolCatalog.deleteRuleConditionName)
        let present = try presentName(
            try await store.values(of: .rule(name), [Properties.rule[0]]), what: "rule", listedBy: ToolCatalog.listRulesName)
        concerning([ruleObject(present)])
        try requireName(expected, is: present, kind: "rule")
        let before = try await store.list(.ruleCondition, in: .rule(name), Properties.ruleCondition, offset: index - 1, limit: 1)
        guard let row = before.rows.first else {
            concerning([ruleObject(present)])
            throw ToolError.notListed(what: "rule condition", listedBy: ToolCatalog.getRuleName)
        }
        let described =
            "\(row["rule type"]?.shown ?? "") \(row["qualifier"]?.shown ?? "") "
            + "\(Format.clip(Format.oneLine(row["expression"]?.shown ?? ""), to: Configuration.subjectWidth))"
        let touched = TouchedObject(name: "Condition \(index) of rule \(present)", identifier: String(index))
        concerning([touched])
        try await store.deleteObject(.ruleCondition(rule: name, index: index))
        let after = try await store.list(.ruleCondition, in: .rule(name), Properties.ruleCondition, offset: 0, limit: 0)
        let readBack =
            after.total == before.total - 1
            ? "Read back from Mail: the rule now has \(Format.plural(after.total, "condition"))."
            : "Mail reports \(Format.plural(after.total, "condition")) now, where \(before.total - 1) were expected: look at the rule before repeating."
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices,
                "Deleted condition \(index) of rule \(Format.oneLine(present)): \(Format.oneLine(described)). The conditions after it moved up by one. \(readBack)"),
            objects: [touched])
    }

    func listSignatures(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(defaultLimit: Configuration.objectLimit, limits: Configuration.objectLimitRange)
        let result = try await store.list(.signature, in: nil, [Properties.signature[0]], offset: page.offset, limit: page.limit)
        return paged(arguments, result, page, "signatures", object: { signatureObject($0["name"]?.shown ?? "signature") }) { shown in
            format.objectList("signature", shown, empty: "Mail has no signatures.") { row in
                Format.oneLine(row["name"]?.shown ?? "")
            }
        }
    }

    func getSignature(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("signature")
        concerning([signatureObject(name)])
        let window = try arguments.window()
        let values = try object(try await store.values(of: .signature(name), Properties.signature), "signature", ToolCatalog.listSignaturesName)
        let whole = values["content"]?.shown ?? ""
        let text = ToolStandard.fitting(window.maxCharacters) {
            let cut = ToolStandard.window(
                of: whole, characterOffset: window.characterOffset, maxCharacters: $0, label: "Signature content")
            return ToolStandard.withNotices(
                arguments.notices + [cut.notice].compactMap { $0 }, "Signature \(Format.oneLine(name))\n\n" + cut.text)
        }
        return ToolReply(text, objects: [signatureObject(name)])
    }

    func createSignature(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("name")
        guard let content = try arguments.optionalText("content") else { throw ToolError.missingArgument("content") }
        concerning([signatureObject(name)])
        if try await store.values(of: .signature(name), [Properties.signature[0]]) != nil {
            throw ToolError.alreadyExists(what: "signature", name: name)
        }
        _ = try await store.createObject(.signature, properties: ["name": .text(name), "content": .text(content)], in: nil)
        return ToolReply(
            ToolStandard.withNotices(arguments.notices, "Created signature \(Format.oneLine(name))."),
            objects: [signatureObject(name)])
    }

    func updateSignature(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("signature")
        concerning([signatureObject(name)])
        var values: [String: PropertyValue] = [:]
        if let renamed = try arguments.optionalString("name") { values["name"] = .text(renamed) }
        if let content = try arguments.optionalText("content") { values["content"] = .text(content) }
        try requireChange(values, ToolCatalog.updateSignatureName)
        if case .text(let renamed)? = values["name"], renamed != name,
            try await store.values(of: .signature(renamed), [Properties.signature[0]]) != nil
        {
            throw ToolError.alreadyExists(what: "signature", name: renamed)
        }
        let current = try await verified(values, of: .signature(name), what: "signature", listedBy: ToolCatalog.listSignaturesName)
        let now = current["name"]?.shown ?? name
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, "Changed signature \(Format.oneLine(now))" + (now == name ? "." : ", formerly \(Format.oneLine(name)).")),
            objects: [signatureObject(now)])
    }

    func deleteSignature(_ arguments: Arguments) async throws -> ToolReply {
        let name = try arguments.requiredString("signature")
        let expected = try arguments.requiredString("expected_name")
        try needConfirm(arguments, ToolCatalog.deleteSignatureName)
        let target = MailObject.signature(name)
        let present = try presentName(
            try await store.values(of: target, [Properties.signature[0]]), what: "signature", listedBy: ToolCatalog.listSignaturesName)
        concerning([signatureObject(present)])
        try requireName(expected, is: present, kind: "signature")
        try await store.deleteObject(target)
        let after = try await goneAfterDelete(target)
        return ToolReply(
            ToolStandard.withNotices(arguments.notices, "Deleted signature \(Format.oneLine(present)). \(after)"),
            objects: [signatureObject(present)])
    }

    func listViewers(_ arguments: Arguments) async throws -> ToolReply {
        let page = try arguments.page(defaultLimit: Configuration.objectLimit, limits: Configuration.objectLimitRange)
        let result = try await store.list(.messageViewer, in: nil, Properties.messageViewer, offset: page.offset, limit: page.limit)
        return paged(
            arguments, result, page, "message viewers",
            object: { row in
                let id = row["id"]?.shown ?? ""
                return TouchedObject(name: "Message viewer window \(id)", identifier: id)
            }
        ) { shown in
            format.objectList("message viewer", shown, empty: "No message viewer window is open.") { row in
                "Message viewer window \(row["id"]?.shown ?? "")  id=\(row["id"]?.shown ?? "")  sorted by \(row["sort column"]?.shown ?? "?")"
                    + " " + row["sorted ascending"].flag("ascending", "descending")
                    + "  mailbox list \(row["mailbox list visible"].flag("shown", "hidden"))"
                    + "  preview \(row["preview pane is visible"].flag("shown", "hidden"))"
                    + "  columns \(row["visible columns"]?.shown ?? "?")"
            }
        }
    }

    func updateViewer(_ arguments: Arguments) async throws -> ToolReply {
        let id = try arguments.identifier("id")
        let values = try arguments.propertyValues(Properties.messageViewer)
        try requireChange(values, ToolCatalog.updateViewerName)
        concerning([viewerObject(id)])
        let current = try await verified(values, of: .messageViewer(id), what: "message viewer", listedBy: ToolCatalog.listViewersName)
        return ToolReply(
            ToolStandard.withNotices(
                arguments.notices, format.changed("Changed. The viewer now has:", Properties.messageViewer, current)),
            objects: [viewerObject(id)])
    }

}
