import Foundation

public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    static func pad(_ text: String, to width: Int) -> String {
        let shortfall = width - text.count
        return shortfall > 0 ? text + String(repeating: " ", count: shortfall) : text
    }

    static func clip(_ text: String, to width: Int) -> String {
        guard text.count > width else { return text }
        return String(text.prefix(width - 1)) + "…"
    }

    static func block(_ rows: [(String, String?)]) -> String {
        let present = rows.compactMap { label, value -> (String, String)? in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return (label, value)
        }
        guard let width = present.map(\.0.count).max() else { return "" }
        let indent = String(repeating: " ", count: width + 3)
        return present.map { label, value in
            let wrapped = value.split(separator: "\n", omittingEmptySubsequences: false)
                .joined(separator: "\n" + indent)
            return "  \(pad(label, to: width)) \(wrapped)"
        }.joined(separator: "\n")
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func plural(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : (noun.hasSuffix("x") ? "es" : "s"))"
    }

    static let nothingAtThisOffset = "(nothing at this offset)"

    private static let months = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    func stamp(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let month = parts.month.map { Self.months[($0 - 1) % 12] } ?? "???"
        let day = String(format: "%02d %@", parts.day ?? 0, month)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        return "\(day) \(parts.year ?? 0), \(time)"
    }

    public enum AccountRow: Sendable, Equatable {
        case account(name: String, addresses: [String])
        case addresses(account: String, [String])
    }

    public func accounts(rows: [AccountRow], accountCount: Int) -> String {
        guard accountCount > 0 else { return "No mail accounts configured." }
        let heading =
            "\(Self.plural(accountCount, "account")), ordered by account name. "
            + "mail_list_mailboxes lists their mailboxes."
        guard !rows.isEmpty else { return heading + "\n\n  " + Self.nothingAtThisOffset }
        var lines = [heading, ""]
        func listed(_ addresses: [String]) -> String {
            "<" + addresses.map(Self.oneLine).joined(separator: ", ") + ">"
        }
        var current: String?
        for row in rows {
            switch row {
            case .account(let name, let addresses):
                current = name
                lines.append(Self.oneLine(name) + (addresses.isEmpty ? "" : "  " + listed(addresses)))
            case .addresses(let account, let addresses):
                if current != account {
                    current = account
                    lines.append("\(Self.oneLine(account)) (continued)")
                }
                lines.append("  more addresses  " + listed(addresses))
            }
        }
        return lines.joined(separator: "\n")
    }

    public func mailboxes(rows: [MailboxInfo], mailboxCount: Int, accountCount: Int) -> String {
        guard mailboxCount > 0 else { return "No mailboxes." }
        let heading =
            "\(Self.plural(mailboxCount, "mailbox")) in \(Self.plural(accountCount, "account")), "
            + "ordered by account name, then mailbox name. Pass 'account' and 'mailbox' to mail_search."
        guard !rows.isEmpty else { return heading + "\n\n  " + Self.nothingAtThisOffset }
        let width = min(rows.map { Self.oneLine($0.name).count }.max() ?? 0, 40)
        var lines = [heading, ""]
        var current: String?
        for row in rows {
            if current != row.account {
                current = row.account
                lines.append(Self.oneLine(row.account))
            }
            lines.append(
                "    "
                    + (row.unreadCount > 0
                        ? Self.pad(Self.oneLine(row.name), to: width) + "  \(row.unreadCount) unread"
                        : Self.oneLine(row.name)))
        }
        return lines.joined(separator: "\n")
    }

    static func clipNotices(for rows: [MessageSummary]) -> [String] {
        var notices: [String] = []
        if rows.contains(where: { oneLine($0.sender).count > Configuration.senderWidth }) {
            notices.append(
                Notice.clipped(field: "Sender", width: Configuration.senderWidth, tool: ToolCatalog.getName))
        }
        if rows.contains(where: { oneLine($0.subject).count > Configuration.subjectWidth }) {
            notices.append(
                Notice.clipped(field: "Subject", width: Configuration.subjectWidth, tool: ToolCatalog.getName))
        }
        return notices
    }

    public func searchResults(
        rows: [MessageSummary], total: Int, stopped: Bool = false, ordered: String = "Newest first",
        describing scope: String
    ) -> String {
        guard total > 0 else {
            return "No messages match \(scope). Only subject, sender, date received and read status are searched, not bodies."
        }
        var lines = [
            "\(Self.plural(total, "message")) · \(scope)",
            "\(ordered); • marks unread; times in \(calendar.timeZone.identifier).",
        ]
        guard !rows.isEmpty else {
            return lines.joined(separator: "\n") + "\n\n  " + (stopped ? "(no row was read)" : Self.nothingAtThisOffset)
        }
        lines.append("")
        let dateWidth = rows.map { stamp($0.dateReceived).count }.max() ?? 0
        let senderWidth = min(
            rows.map { Self.oneLine($0.sender).count }.max() ?? 0, Configuration.senderWidth)
        for message in rows {
            var line = message.isRead ? "   " : "•  "
            line += Self.pad(stamp(message.dateReceived), to: dateWidth)
            line += "  " + Self.pad(Self.clip(Self.oneLine(message.sender), to: senderWidth), to: senderWidth)
            line += "  " + Self.clip(Self.oneLine(message.subject), to: Configuration.subjectWidth)
            line += "  [\(Self.oneLine(message.mailbox))]"
            lines.append(line + "  id=\(message.id.encoded)")
        }
        return lines.joined(separator: "\n")
    }

    static func refusals(_ message: [String: Int], _ state: [(String, Int)]) -> String? {
        let all = message.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } + state
        guard !all.isEmpty else { return nil }
        return all.map { "\($0.0) (error \($0.1))" }.joined(separator: ", ") + ", refused by Mail; unknown, not empty"
    }

    static func valueLine(_ value: PropertyValue, longest: inout Int) -> String {
        let line = oneLine(value.shown)
        longest = max(longest, line.count)
        return clip(line, to: Configuration.propertyValueWidth)
    }

    public func properties(_ heading: String, _ specs: [PropertySpec], _ values: [String: PropertyValue]) -> String {
        var longest = 0
        let rows = specs.compactMap { spec -> (String, String?)? in
            guard let value = values[spec.name] else { return nil }
            return (spec.name + (spec.writable ? "" : " (read only)"), Self.valueLine(value, longest: &longest))
        }
        var text = heading + "\n" + Self.block(rows)
        let refused = values.unreadProperties.filter { entry in specs.contains { $0.name == entry.name } }
        if !refused.isEmpty {
            text += "\n\nNot read, because Mail refused: "
                + refused.map { "\($0.name) (error \($0.number))" }.joined(separator: ", ")
                + ". Their values are unknown, not empty."
        }
        guard longest > Configuration.propertyValueWidth else { return text }
        return ToolStandard.withNotices(
            [Notice.cutForGood(limit: Configuration.propertyValueWidth, total: longest)], text)
    }

    public func changed(_ heading: String, _ specs: [PropertySpec], _ values: [String: PropertyValue]) -> String {
        properties(heading, specs.filter { values[$0.name] != nil }, values)
    }

    public func attachments(_ page: ObjectPage, offset: Int) -> String {
        guard page.total > 0 else { return "The message has no attachments." }
        var lines = ["\(Self.plural(page.total, "attachment")). Save one with mail_save_attachment.", ""]
        guard !page.rows.isEmpty else { return lines[0] + "\n\n  " + Self.nothingAtThisOffset }
        for row in page.rows {
            lines.append(
                "id=\(row["id"]?.shown ?? "")  \(Self.oneLine(row["name"]?.shown ?? ""))  "
                    + "\(row["MIME type"]?.shown ?? "")  \(row["file size"]?.shown ?? "?") bytes  "
                    + row["downloaded"].flag("downloaded", "not downloaded"))
        }
        return lines.joined(separator: "\n")
    }

    public func objectList(
        _ things: String, _ page: ObjectPage, empty: String, line: ([String: PropertyValue]) -> String
    ) -> String {
        guard page.total > 0 else { return empty }
        guard !page.rows.isEmpty else {
            return "\(Self.plural(page.total, things)), in Mail's order.\n\n  " + Self.nothingAtThisOffset
        }
        return (["\(Self.plural(page.total, things)), in Mail's order.", ""] + page.rows.map(line)).joined(separator: "\n")
    }

    public func batch(
        _ outcome: BatchOutcome, did verb: String, requested: Int, destination: String?, names: [String],
        notFound: [String]
    ) -> String {
        var text = "\(verb) \(Self.plural(outcome.processed, "message")) of \(requested)"
        if let destination { text += " to \(Self.oneLine(destination))" }
        text += "."
        if !names.isEmpty { text += "\n\n" + Self.names(names, heading: "Messages") }
        if !notFound.isEmpty {
            text += "\n\nNot found, so left alone (the id no longer resolves): " + Self.namesInLine(notFound) + "."
        }
        if outcome.processed > 0, verb != "Changed" {
            text += "\n\n" + Self.readBack(outcome, verb: verb)
        }
        if verb == "Moved" || verb == "Deleted" {
            text += "\n\nThe ids of the \(verb.lowercased()) messages no longer resolve. Run mail_search again."
        }
        return text
    }

    static func namesInLine(_ names: [String]) -> String {
        let shown = names.prefix(Configuration.receiptNames).map { ToolStandard.echo(oneLine($0)) }
        let rest = names.count - shown.count
        return shown.joined(separator: "; ") + (rest > 0 ? "; and \(rest) more" : "")
    }

    static func names(_ names: [String], heading: String) -> String {
        let shown = names.prefix(Configuration.receiptNames).map { "  \(ToolStandard.echo(oneLine($0)))" }
        let rest = names.count - shown.count
        let count = "\(heading) (\(names.count)):"
        return ([count] + shown + (rest > 0 ? ["  and \(rest) more"] : [])).joined(separator: "\n")
    }

    static func readBack(_ outcome: BatchOutcome, verb: String) -> String {
        guard let back = outcome.readBack else {
            return "Not read back: Mail accepted the commands, but the mailboxes' message counts could not be read afterwards, so what Mail now holds is not known."
        }
        var seen: [String] = []
        if let removed = back.removedFromSource { seen.append("the source mailboxes hold \(removed) fewer messages") }
        if let added = back.addedToDestination { seen.append("the destination mailbox holds \(added) more messages") }
        let joined = seen.joined(separator: " and ")
        guard back.settled else {
            return "Read back, but not as expected after \(Configuration.settleLimit.components.seconds) seconds: \(joined), where \(outcome.processed) were expected. Mail may still be working, or may have refused part of it: look in Mail before repeating."
        }
        return "Read back from Mail: \(joined)."
    }

    private static func recipientCounts(_ message: OutgoingMessage) -> String {
        "to:\(message.to.count) cc:\(message.cc.count) bcc:\(message.bcc.count)"
    }

    public func outgoingList(rows: [OutgoingMessage], total: Int) -> String {
        guard total > 0 else { return "Mail holds no outgoing messages." }
        var lines = ["\(Self.plural(total, "outgoing message")), in Mail's order. Read one with mail_get_outgoing_message.", ""]
        guard !rows.isEmpty else { return lines[0] + "\n\n  " + Self.nothingAtThisOffset }
        for message in rows {
            lines.append(
                "id=\(message.id)  \(message.visible ? "visible" : "hidden ")  "
                    + "\(Self.clip(Self.oneLine(message.sender), to: Configuration.senderWidth))  "
                    + "\(Self.clip(Self.oneLine(message.subject), to: Configuration.subjectWidth))  "
                    + Self.recipientCounts(message))
        }
        return lines.joined(separator: "\n")
    }

    static func outgoingText(_ message: OutgoingMessage) -> String {
        oneLine(message.subject) + "\n"
            + block([
                ("recipients", oneLine(recipientNames(message))),
                ("to", message.to.map(oneLine).joined(separator: ", ")),
                ("cc", message.cc.map(oneLine).joined(separator: ", ")),
                ("bcc", message.bcc.map(oneLine).joined(separator: ", ")),
            ]) + "\n\n" + (message.content ?? "")
    }

    static func attachmentSummary(_ count: Int) -> String? {
        count > 0 ? "\(count) (Mail does not give the names of a draft's attachments)" : nil
    }

    static func facts(_ message: OutgoingMessage, signature: String? = nil, attachmentCount: Int = 0) -> String {
        block([
            ("id", String(message.id)),
            ("sender", message.sender),
            ("visible", message.visible ? "yes" : "no"),
            ("signature", signature),
            ("attachments", attachmentSummary(attachmentCount)),
        ])
    }

    static func outgoingClipNotices(for rows: [OutgoingMessage]) -> [String] {
        var notices: [String] = []
        if rows.contains(where: { oneLine($0.sender).count > Configuration.senderWidth }) {
            notices.append(
                Notice.clipped(field: "Sender", width: Configuration.senderWidth, tool: ToolCatalog.getOutgoingName))
        }
        if rows.contains(where: { oneLine($0.subject).count > Configuration.subjectWidth }) {
            notices.append(
                Notice.clipped(field: "Subject", width: Configuration.subjectWidth, tool: ToolCatalog.getOutgoingName))
        }
        return notices
    }

    public func outgoingDetail(
        _ message: OutgoingMessage, characterOffset: Int, maxCharacters: Int, notices: [String],
        heading: String = "Outgoing message", signature: String? = nil, attachmentCount: Int = 0
    ) -> String {
        let whole = Self.outgoingText(message)
        let window = ToolStandard.window(
            of: whole, characterOffset: characterOffset, maxCharacters: maxCharacters,
            label: "Outgoing message text")
        let text =
            heading + "\n" + Self.facts(message, signature: signature, attachmentCount: attachmentCount)
            + "\n  text     \(whole.count) characters of subject, recipients and content\n\n" + window.text
        return ToolStandard.withNotices(
            notices + [window.notice].compactMap { $0 }, text)
    }

    static func messageText(_ message: MessageDetail) -> String {
        oneLine(message.subject) + "\n"
            + block([
                ("from", oneLine(message.sender)),
                ("to", message.recipients.map(oneLine).joined(separator: ", ")),
                ("cc", message.ccRecipients.map(oneLine).joined(separator: ", ")),
                ("reply-to", message.replyTo.map(oneLine)),
                ("message-id", message.rfcMessageID.map(oneLine)),
            ]) + "\n\n" + message.body
    }

    public func detail(
        _ message: MessageDetail, characterOffset: Int, maxCharacters: Int, notices: [String],
        state: [String: PropertyValue] = [:], attachmentCount: Int = 0
    ) -> String {
        let whole = Self.messageText(message)
        let window = ToolStandard.window(
            of: whole, characterOffset: characterOffset, maxCharacters: maxCharacters,
            label: "Message text")
        var text = "Message\n"
        text += Self.block([
            ("id", message.id.encoded),
            ("mailbox", "\(Self.oneLine(message.account)) / \(Self.oneLine(message.mailbox))"),
            ("times", "in \(calendar.timeZone.identifier)"),
            ("sent", stamp(message.dateSent)),
            ("received", stamp(message.dateReceived)),
            ("read", message.isRead ? "yes" : "no"),
            ("flagged", state["flagged status"].map { $0 == .boolean(true) ? "yes (flag \(state["flag index"]?.shown ?? "?"))" : nil } ?? nil),
            ("junk", state["junk mail status"] == .boolean(true) ? "yes" : nil),
            ("color", state["background color"].flatMap { $0 == .choice("none") ? nil : $0.shown }),
            ("size", state["message size"].map { "\($0.shown) bytes" }),
            ("answered", [
                state["was replied to"] == .boolean(true) ? "replied" : nil,
                state["was forwarded"] == .boolean(true) ? "forwarded" : nil,
                state["was redirected"] == .boolean(true) ? "redirected" : nil,
            ].compactMap { $0 }.joined(separator: ", ")),
            ("attachments", attachmentCount > 0 ? "\(attachmentCount); \(ToolCatalog.listAttachmentsName) lists them and \(ToolCatalog.saveAttachmentName) saves one" : nil),
            ("not read", Self.refusals(message.unreadable, state.unreadProperties.map { ($0.name, $0.number) })),
            ("body", "plain text: images, buttons and QR codes appear as placeholders"),
            ("text", "\(whole.count) characters of subject, headers and body"),
        ])
        text += "\n\n" + window.text
        return ToolStandard.withNotices(notices + [window.notice].compactMap { $0 }, text)
    }

    private static func receiptAddresses(_ addresses: [String], field: String) -> (shown: String?, note: String?) {
        guard !addresses.isEmpty else { return (nil, nil) }
        let shown = addresses.prefix(Configuration.receiptAddressCount)
            .map { ToolStandard.echo(oneLine($0)) }.joined(separator: ", ")
        guard addresses.count > Configuration.receiptAddressCount else { return (shown, nil) }
        return (
            shown,
            "\(field): the first \(Configuration.receiptAddressCount) of \(addresses.count) addresses "
                + "are shown. The message went to all \(addresses.count)."
        )
    }

    private static func receiptExcerpt(_ text: String, field: String, width: Int, length: Int) -> (shown: String, note: String?) {
        guard text.count > width else { return (text, nil) }
        return (
            String(text.prefix(width)),
            "\(field): the first \(width) of \(length) characters are shown. All of it was sent."
        )
    }

    public func sent(_ receipt: SentReceipt) -> String {
        let to = Self.receiptAddresses(receipt.to, field: "to")
        let cc = Self.receiptAddresses(receipt.cc, field: "cc")
        let bcc = Self.receiptAddresses(receipt.bcc, field: "bcc")
        let subject = Self.receiptExcerpt(
            Self.oneLine(receipt.subject), field: "subject", width: Configuration.receiptSubjectWidth,
            length: receipt.subject.count)
        let body = Self.receiptExcerpt(
            receipt.body, field: "body", width: Configuration.receiptBodyWidth, length: receipt.body.count)

        var notes = [to.note, cc.note, bcc.note, subject.note, body.note].compactMap { $0 }
        if (receipt.to + receipt.cc + receipt.bcc).contains(where: { $0.count > ToolStandard.echoWidth }) {
            notes.append(
                "Addresses longer than \(ToolStandard.echoWidth) characters are shortened here. Each was used whole.")
        }

        var text = (["Sent. This cannot be recalled."] + notes).joined(separator: "\n") + "\n\n"
        text += Self.block([
            ("from", Self.oneLine(receipt.sender)),
            ("to", to.shown), ("cc", cc.shown), ("bcc", bcc.shown),
            ("subject", subject.shown),
            ("attachments", Self.attachmentSummary(receipt.attachmentCount)),
            ("body", "\(receipt.body.count) characters"),
        ])
        return text + "\n\n" + body.shown
    }

    public func status(_ state: MailAvailability, binaryPath: String, folders: ChosenFolders = .shared) -> String {
        let headline: String
        switch state {
        case .ready: headline = "Mail: RUNNING, automation permitted."
        case .notInstalled: headline = "Mail: NOT INSTALLED."
        case .notRunning: headline = "Mail: NOT RUNNING."
        case .automationDenied: headline = "Mail automation: DENIED."
        case .consentNotGranted: headline = "Mail automation: not requested yet."
        }

        var text = headline + "\n\n"
        text += Self.block([
            ("binary", binaryPath),
            ("target", SystemMailConnection.bundleIdentifier),
            ("process", "pid \(ProcessInfo.processInfo.processIdentifier)"),
            ("one search", "reads rows for up to \(Configuration.readTimeLimit.components.seconds) seconds"),
            (
                "search page",
                "\(Configuration.searchLimit) messages, up to \(Configuration.searchLimitRange.upperBound)"
            ),
            (
                "accounts page",
                "\(Configuration.accountLimit) rows, up to \(Configuration.accountLimitRange.upperBound)"
            ),
            (
                "mailboxes page",
                "\(Configuration.mailboxLimit) rows, up to \(Configuration.mailboxLimitRange.upperBound)"
            ),
            (
                "outgoing page",
                "\(Configuration.outgoingLimit) messages, up to \(Configuration.outgoingLimitRange.upperBound)"
            ),
            ("messages per call", "up to \(Configuration.messageBatchLimit) ids to move, copy or delete"),
            (
                "message window",
                "\(Configuration.defaultMaxCharacters) characters, up to "
                    + "\(Configuration.maxCharactersRange.upperBound)"
            ),
            ("call time limit", "\(Configuration.callTimeLimit.components.seconds) seconds"),
        ])
        text += "\n\n" + folders.summary + " mail_choose_folder lets the person choose one."
        if state != .ready {
            text += "\n\n" + ToolError.availabilityMessage(state)
        }
        return text
    }
}
