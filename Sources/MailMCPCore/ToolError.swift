import Foundation

public struct NameDifference: Sendable, Equatable {
    public let position: Int
    public let expected: String
    public let present: String

    public init(position: Int, expected: String, present: String) {
        self.position = position
        self.expected = expected
        self.present = present
    }
}

public enum ToolError: Error, Equatable {
    case nameMismatch(kind: String, expected: String, present: String, field: String)
    case namesMismatch(kind: String, differences: [NameDifference], total: Int)
    case expectedNamesCount(ids: Int, names: Int)
    case argumentMoved(name: String, tool: String, instead: String)
    case discardingDestination(mailbox: String)
    case notAvailable(MailAvailability)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case badDate(argument: String, value: String)
    case datesOutOfOrder(from: String, to: String)
    case badIdentifier(String)
    case notFound(id: String)
    case noRecipients
    case outgoingNotFound(id: Int)
    case tooManyIdentifiers(count: Int, limit: Int)
    case nothingToChange(tool: String)
    case writeNotKept(property: String)
    case batchStopped(processed: Int, total: Int, detail: String, handled: [EmailID] = [], handledNames: [String] = [])
    case notMailtoURL(String)
    case notAbsolutePath(String)
    case invalidAddress(String)
    case unknownSender(String, known: [String])
    case confirmationRequired(tool: String)
    case unknownTool(String)
    case unknownArgument(name: String, tool: String, taken: [String])
    case timedOut(tool: String, readOnly: Bool, seconds: Int)
    case sendOutcomeUnknown(tool: String, detail: String)
    case storeFailure(String)
    case mailEventFailed(number: Int, text: String, timedOut: Bool, mayHaveChanged: Bool)
    case emptyIdentifier(what: String)
    case readFailed(property: String, number: Int, detail: String?)
    case unexpectedReply(property: String, found: String)
    case notSettled(property: String)
    case notReadBack(property: String, number: Int)
    case attachmentsMissing(expected: Int, found: Int)
    case ambiguousMailbox(account: String, name: String, containers: [String])
    case notInMail(detail: String, listedBy: String)
    case propertiesStopped(applied: [String], detail: String)
    case notDownloaded
    case attachmentNotSaved
    case attachmentNotMoved(reason: String)
    case draftChanged
    case fileOutsideAllowedFolders(String, folders: [String])
    case attachmentMissing(String)
    case attachmentIsFolder(String)
    case notForAccountType(property: String, type: String)
    case notListed(what: String, listedBy: String)
    case stoppedAfter(done: String, detail: String)
    case alreadyExists(what: String, name: String)
    case aliasNotFollowed(FinderAlias.Problem)

    public var message: String {
        switch self {
        case .notAvailable(let state):
            return Self.availabilityMessage(state)

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .nameMismatch(let kind, let expected, let present, let field):
            return """
                \(field) is '\(ToolStandard.echo(expected))', but Mail now holds '\(ToolStandard.echo(present))' as the \(kind), so \
                nothing was changed.

                \(field) is compared with the present one ignoring letter case and surrounding spaces. \
                \(present.count > ToolStandard.echoWidth ? "The present name is cut here; read it whole with the tool that shows this object." : "If this is the one meant, call again with \(field)='\(present)'; if not, look for the right one again.")
                """

        case .namesMismatch(let kind, let differences, let total):
            let shown = differences.prefix(Configuration.candidateCount).map {
                "\($0.position). expected '\(ToolStandard.echo($0.expected))', present '\(ToolStandard.echo($0.present))'"
            }
            let more = differences.count > shown.count ? "\n(and \(differences.count - shown.count) more)" : ""
            return """
                \(differences.count) of the \(total) \(kind)s are not called what expected_names says, so nothing was changed:

                \(shown.joined(separator: "\n"))\(more)

                expected_names holds the subjects in the order of ids, compared with the present ones ignoring \
                letter case and surrounding spaces. Search again and pass what Mail holds now.
                """

        case .expectedNamesCount(let ids, let names):
            return """
                \(ids) ids were given with \(names) expected_names, so nothing was changed.

                expected_names holds one subject for each id, in the same order.
                """

        case .argumentMoved(let name, let tool, let instead):
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool). \(instead) Nothing was changed."

        case .discardingDestination(let mailbox):
            return """
                '\(ToolStandard.echo(mailbox))' is a Trash or Junk mailbox, which Mail empties by itself, so \
                \(ToolCatalog.moveName) does not move into it. \(ToolCatalog.deleteName) moves messages to Trash and \
                \(ToolCatalog.junkName) marks them as junk. Nothing was moved.
                """

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .badDate(let argument, let value):
            return """
                Argument '\(argument)' is not a date this server accepts: '\(ToolStandard.echo(value))'

                Use \(Arguments.dateForms). A date that does not exist, such as 30 February, \
                is refused too.
                """

        case .datesOutOfOrder(let from, let to):
            return """
                to_date (\(ToolStandard.echo(to))) is before from_date (\(ToolStandard.echo(from))).

                Both are inclusive: pass a to_date on or after from_date, or leave one out \
                to run to the end.
                """

        case .badIdentifier(let raw):
            return """
                '\(ToolStandard.echo(raw))' is not a message id from this server.

                A message id is written 'account/mailbox/number' (a '/' or '%' inside a name is written %2F or %25) \
                and comes from the id field of mail_search, mail_get_message or mail_list_selected_messages. It cannot be \
                carried over from another tool.
                """

        case .notFound(let id):
            return """
                No message found for id '\(ToolStandard.echo(id))'.

                The id names a mailbox and Mail's number for a message in it. A message that has been moved or \
                deleted since the search, or whose mailbox or account was renamed or removed, no longer \
                resolves, and the id is refused. Run mail_search again.
                """

        case .noRecipients:
            return """
                The outgoing message has no recipient, so nothing was sent.

                Add at least one address with mail_update_outgoing_message.
                """

        case .outgoingNotFound(let id):
            return """
                Mail holds no outgoing message with id \(id).

                An outgoing message is gone once it is sent or its window is closed. \
                \(ToolCatalog.listOutgoingName) lists the ones Mail still holds.
                """

        case .tooManyIdentifiers(let count, let limit):
            return """
                \(count) ids were given and one call takes at most \(limit). Nothing was \
                changed. Split the list over several calls.
                """

        case .nothingToChange(let tool):
            return "\(tool) was given nothing to change. Pass at least one of the arguments it takes."

        case .writeNotKept(let property):
            return """
                Mail accepted the change to '\(ToolStandard.echo(property))' but reads back another \
                value, so it was not kept as given; Mail may have normalised it. Read the object again to see what is set now.
                """

        case .batchStopped(let processed, let total, let detail, let handled, let handledNames):
            let done =
                handledNames.isEmpty
                ? (handled.isEmpty ? "" : "\nDone: " + handled.prefix(Configuration.receiptNames).map { "id=\($0.encoded)" }.joined(separator: "; ") + ".")
                : "\nDone: " + Format.namesInLine(handledNames) + "."
            return """
                Mail answered with an error after \(processed) of \(total) messages: \
                \(Self.clipped(detail, to: Configuration.failureDetailWidth))\(done)

                The \(processed) done stay done and the rest were not touched. Message ids of \
                what was moved or deleted no longer resolve: search again before repeating anything.
                """

        case .notMailtoURL(let value):
            return """
                '\(ToolStandard.echo(value))' is not a mailto URL.

                Pass one that starts with mailto:, for example mailto:user@example.com?subject=Hello.
                """

        case .notAbsolutePath(let value):
            return """
                '\(ToolStandard.echo(value))' is not an absolute path.

                Pass a path that starts with / or ~/.
                """

        case .invalidAddress(let address):
            return """
                '\(ToolStandard.echo(address))' does not look like an email address.

                An address needs exactly one @, something before it, and after it a domain \
                with a dot that neither starts nor ends it, and no spaces. "Name \
                <address>" is accepted, and then only the part inside the brackets is \
                checked and used. Nothing was sent.
                """

        case .unknownSender(let address, let known):
            return """
                '\(ToolStandard.echo(address))' is not one of this Mail installation's own \
                addresses, so nothing was sent.

                Available: \(Self.candidates(known))

                Use mail_list_accounts to see them with the account each belongs to.
                """

        case .confirmationRequired(let tool):
            if tool == ToolCatalog.sendName {
                return """
                    mail_send requires confirm=true.

                    Sending is irreversible: there is no recall and no undo. Show the \
                    recipients, subject and body to the person first, then call again with \
                    confirm=true.
                    """
            }
            if tool == ToolCatalog.createRuleName || tool == ToolCatalog.updateRuleName {
                return """
                    \(tool) requires confirm=true when a rule forwards, redirects, replies, deletes or moves \
                    messages to a Trash or Junk mailbox, and when a change makes such a rule act on more mail.

                    Such a rule acts on mail by itself whenever it matches, and nothing here can \
                    recall it. Show the person the rule first, then call again with confirm=true.
                    """
            }
            if tool == ToolCatalog.updateAccountName {
                return """
                    mail_update_account requires confirm=true when it changes the server, the port, \
                    SSL, the user name, the authentication or the delivery account, or turns on a setting that \
                    makes Mail delete messages by itself (emptying Trash or Junk after some days or on quit, \
                    deleting from a POP server, not moving deleted messages to Trash).

                    A new server receives the account's stored credential, and deleted mail cannot be \
                    brought back from here. Show the person the change first, then call again with confirm=true.
                    """
            }
            if tool == ToolCatalog.junkName {
                return """
                    mail_junk_messages requires confirm=true, because Mail moves the messages to Junk, which it \
                    empties by itself. Show the person which messages are marked first, then call again with \
                    confirm=true. Nothing was changed.
                    """
            }
            if tool == ToolCatalog.updateApplicationName {
                return """
                    mail_update_application requires confirm=true when it turns on always_bcc_myself or \
                    always_cc_myself, because Mail then sends a copy of every message it sends to the person's own \
                    address. Show the person the change first, then call again with confirm=true. Nothing was changed.
                    """
            }
            return """
                \(tool) requires confirm=true.

                Deleting cannot be undone from here. Show the person what will be deleted \
                first, then call again with confirm=true.
                """

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArgument(let name, let tool, let taken):
            let list = taken.isEmpty ? "It takes no arguments." : "It takes: \(taken.joined(separator: ", "))."
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool). \(list)"

        case .timedOut(let tool, let readOnly, let seconds):
            return Self.timeoutMessage(tool: tool, readOnly: readOnly, seconds: seconds)

        case .sendOutcomeUnknown(let tool, let detail):
            return """
                Mail answered \(tool)'s send command with an error: \
                \(Self.clipped(detail, to: Configuration.failureDetailWidth)) \
                IT IS NOT KNOWN WHETHER THE MESSAGE WAS SENT: Mail may still send it.

                \(Self.neverResend(tool))
                """

        case .notDownloaded:
            return "Mail has not downloaded that attachment, so it cannot be saved. Open the message in Mail first."

        case .attachmentNotSaved:
            return """
                Mail answered the save command but no file appeared in the Downloads folder. \
                Nothing was overwritten. Look in Downloads before trying again.
                """

        case .attachmentNotMoved(let reason):
            return """
                Mail saved the attachment under a temporary name in the Downloads folder, but it could not be given \
                its own name: \(Self.clipped(reason, to: Configuration.failureDetailWidth)) The temporary file was \
                removed, nothing was saved and nothing was overwritten.
                """

        case .draftChanged:
            return """
                The outgoing message changed while mail_send was reading it, so nothing was sent.

                Read it again with mail_get_outgoing_message, show the person what it holds now, and call mail_send again.
                """

        case .fileOutsideAllowedFolders(let path, let folders):
            return """
                '\(ToolStandard.echo(path))' is not inside one of the folders this server may pass to Mail \
                (\(folders.joined(separator: ", ")) of the home folder); a folder itself does not count.

                Only a file or folder inside one of them is taken. Another server can write one there, \
                or the person can move it there.
                """

        case .attachmentMissing(let path):
            return "'\(ToolStandard.echo(path))' does not exist. Nothing was created."

        case .attachmentIsFolder(let path):
            return "'\(ToolStandard.echo(path))' is a folder, and a file is needed here. Nothing was created."

        case .notForAccountType(let property, let type):
            return """
                '\(ToolStandard.echo(property))' is not a setting of an account of type \(type). \
                Nothing was changed. mail_get_account lists the settings this account has.
                """

        case .stoppedAfter(let done, let detail):
            return """
                Mail answered with an error after \(done): \(Self.clipped(detail, to: Configuration.failureDetailWidth))

                Read the object again to see what Mail holds before repeating anything.
                """

        case .alreadyExists(let what, let name):
            return """
                Mail already holds a \(what) named '\(ToolStandard.echo(name))', and two with one name \
                cannot be told apart afterwards. Nothing was created. Pass another name, or \
                change the existing one.
                """

        case .notListed(let what, let listedBy):
            return "Mail holds no \(what) like that. \(listedBy) lists what exists."

        case .propertiesStopped(let applied, let detail):
            let done = applied.isEmpty ? "none were changed" : "already changed: \(applied.joined(separator: ", "))"
            return """
                Mail answered with an error while its properties were being set: \
                \(Self.clipped(detail, to: Configuration.failureDetailWidth))

                \(done.prefix(1).uppercased() + done.dropFirst()). The rest were not touched. Read the object again to see what is set now.
                """

        case .notInMail(let detail, let listedBy):
            return "\(Self.clipped(detail, to: Configuration.failureDetailWidth)) \(listedBy) lists what exists."

        case .mailEventFailed(let number, let text, let timedOut, let mayHaveChanged):
            let what =
                timedOut
                ? "Mail did not answer an Apple event in time (error \(number))."
                : "Mail failed an Apple event (error \(number)\(text.isEmpty ? "" : ": " + Self.clipped(text, to: Configuration.failureDetailWidth)))."
            let effect =
                mayHaveChanged
                ? "The change may still have been made: read the object again before repeating anything. mail_status says whether Mail still answers."
                : "Nothing was changed: this call only reads. mail_status says whether Mail still answers. For \(ToolCatalog.searchName), narrow by subject, sender, from_date or to_date; for a listing that takes a limit, lower it."
            return "\(what)\n\n\(effect)"

        case .emptyIdentifier(let what):
            return """
                Mail returned no \(what) where one must exist, so the answer was refused instead of being shown \
                with an empty value. Nothing was changed by this call. Mail may be busy or the object may have \
                gone: try again, or look with the list tools.
                """

        case .readFailed(let property, let number, let detail):
            let reason = detail.flatMap { $0.isEmpty ? nil : ": " + Self.clipped($0, to: Configuration.failureDetailWidth) } ?? ""
            return """
                Mail could not read '\(ToolStandard.echo(property))' (error \(number))\(reason).

                The read failed, so the value is neither empty nor missing: it is unknown. A read changes \
                nothing; if this followed a change, the change may have been made, so read the object again \
                before repeating it.
                """

        case .unexpectedReply(let property, let found):
            return """
                Mail answered '\(ToolStandard.echo(property))' with \(ToolStandard.echo(found)) where another type was expected, so \
                the answer was refused instead of being guessed at. Nothing was changed by this call.
                """

        case .attachmentsMissing(let expected, let found):
            return """
                Nothing was sent. This server attached files to the draft so that it should hold \(expected), and Mail \
                now counts \(found). Look at the draft in Mail, then attach what is missing with \
                \(ToolCatalog.updateOutgoingName).
                """

        case .ambiguousMailbox(let account, let name, let containers):
            return """
                Account '\(ToolStandard.echo(account))' holds \(containers.count) mailboxes named \
                '\(ToolStandard.echo(name))': \(Self.candidates(containers)). Every tool here addresses a mailbox by \
                its account and name alone, so no argument can tell them apart, and nothing was done. Rename one of \
                them in Mail.
                """

        case .notReadBack(let property, let number):
            return """
                Mail would not say what '\(ToolStandard.echo(property))' holds after the change (error \(number)), so \
                it is not known whether it was set. Read the object again to see what Mail holds.
                """

        case .notSettled(let property):
            return """
                Mail did not settle '\(ToolStandard.echo(property))' within \(Configuration.settleLimit.components.seconds) \
                seconds: it kept reading another value than the one set. Nothing is claimed about its state. \
                Read the object again later to see what Mail holds.
                """

        case .aliasNotFollowed(let problem):
            return problem.localizedDescription

        case .storeFailure(let detail):
            return "Mail returned an error: \(Self.clipped(detail, to: Configuration.failureDetailWidth))"
        }
    }

    var isOneRowUnreadable: Bool {
        switch self {
        case .readFailed, .emptyIdentifier, .unexpectedReply: return true
        default: return false
        }
    }

    var brief: String {
        switch self {
        case .readFailed(let property, let number, _): return "\(ToolStandard.echo(property)) (error \(number))"
        case .emptyIdentifier(let what): return "no \(what)"
        case .unexpectedReply(let property, _): return "an unexpected reply for \(ToolStandard.echo(property))"
        default: return message
        }
    }

    static func candidates(_ known: [String]) -> String {
        guard !known.isEmpty else { return "(none found)" }
        let shown = known.prefix(Configuration.candidateCount).map(ToolStandard.echo)
        let rest = known.count - shown.count
        return shown.joined(separator: ", ") + (rest > 0 ? ", and \(rest) more" : "")
    }

    static func clipped(_ text: String, to width: Int) -> String {
        text.count > width ? String(text.prefix(width)) + "…" : text
    }

    static func neverResend(_ tool: String) -> String {
        """
        Do not call \(tool) again for this message. Tell the person, and have them look in \
        Mail, or look for it with \(ToolCatalog.searchName) in the Sent mailbox, before \
        anything is sent a second time.
        """
    }

    static func timeoutMessage(tool: String, readOnly: Bool, seconds: Int) -> String {
        if tool == ToolCatalog.sendName {
            return """
                \(tool) did not finish within \(seconds) seconds and this call stopped \
                waiting. IT IS NOT KNOWN WHETHER THE MESSAGE WAS SENT: Mail may still send it.

                \(neverResend(tool))
                """
        }
        if !readOnly {
            return """
                \(tool) did not finish within \(seconds) seconds and this call stopped \
                waiting. Mail may still carry out what it was asked.

                Look at the result with a read tool before repeating the call.
                """
        }
        return """
            The call did not finish within \(seconds) seconds and was abandoned. Nothing \
            was changed: this tool only reads.

            Mail may be busy, syncing, or waiting on a dialog. mail_status says whether it \
            still answers. For \(ToolCatalog.searchName), narrow by subject, sender, from_date or \
            to_date; for a listing that takes a limit, lower it.
            """
    }

    static func availabilityMessage(_ state: MailAvailability) -> String {
        switch state {
        case .ready:
            return "Mail is running and automation is permitted."

        case .notInstalled:
            return """
                Mail.app was not found on this Mac.

                This server drives the Mail app through Apple events; without it there is
                nothing to talk to.
                """

        case .notRunning:
            return """
                Mail is not running.

                This server does not launch it. If the tool workspace_open_application is available, call it with
                bundleIdentifier com.apple.mail and repeat this call; otherwise ask the person to open Mail.
                """

        case .consentNotGranted:
            return """
                Automation permission for Mail has not been granted yet.

                macOS raises the dialog the first time this server sends an Apple event.
                Restart Claude Desktop, call a Mail tool, and approve
                "apple-mail-mcp wants to control Mail".
                """

        case .automationDenied:
            return """
                Automation permission for Mail is denied.

                Grant it in:
                  System Settings → Privacy & Security → Automation → apple-mail-mcp → enable Mail

                Then restart Claude Desktop. The grant is per target app: allowing Mail
                says nothing about any other app.
                """
        }
    }
}
