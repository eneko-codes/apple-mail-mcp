# apple-mail-mcp

A local MCP server, written in Swift, that gives Claude the macOS **Mail** app through Apple events. It ships as a Claude extension.

Mail has no framework a separate process can use, so this server builds Apple events in its own process and sends them to Mail.app, with the names of Mail's scripting dictionary (`sdef /System/Applications/Mail.app`): accounts, mailboxes, messages, attachments, outgoing messages, rules, signatures and viewer windows, and the commands `move`, `duplicate`, `delete`, `reply`, `forward`, `redirect`, `send`, `save`, `check for new mail`, `synchronize`, `import Mail mailbox` and `mailto`. A search is a native filter ("whose") that Mail evaluates. Mail must be running, and this server never launches it. There is no network, no credential and no cloud API.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `mail_status` | Reports whether Mail is running, whether this server may control it, and the chosen folders. |
| `mail_choose_folder` | Opens the macOS folder panel, where the person picks the folders this server may use. |
| `mail_get_application` | Reads the properties of the Mail application itself. |
| `mail_update_application` | Changes the properties of the Mail application itself. |
| `mail_list_accounts` | Lists the mail accounts with their addresses. |
| `mail_get_account` | Reads the properties of one mail account. |
| `mail_update_account` | Changes the settings of one mail account. |
| `mail_rename_account` | Renames one mail account. |
| `mail_list_smtp_servers` | Lists the SMTP servers Mail sends through. |
| `mail_list_mailboxes` | Lists the mailboxes of every account or of one, with their unread counts. |
| `mail_create_mailbox` | Creates a mailbox in an account or inside another mailbox. |
| `mail_rename_mailbox` | Renames one mailbox. |
| `mail_delete_mailbox` | Deletes one mailbox and the messages in it. |
| `mail_search` | Finds messages in one mailbox by subject, sender, date received or read status. |
| `mail_get_message` | Reads one message: its state, recipients and plain-text body. |
| `mail_get_message_source` | Reads the raw source or all the headers of one message. |
| `mail_update_message` | Sets the read status, flag or background color of received messages. |
| `mail_list_attachments` | Lists the attachments of one received message. |
| `mail_save_attachment` | Saves one attachment of a received message into the folder the person chose last. |
| `mail_list_selected_messages` | Lists the messages selected in Mail or in one message viewer window. |
| `mail_move_messages` | Moves received messages to another mailbox. |
| `mail_copy_messages` | Copies received messages to another mailbox. |
| `mail_delete_messages` | Deletes received messages. |
| `mail_junk_messages` | Marks received messages as junk, which moves them to the Junk mailbox. |
| `mail_list_outgoing_messages` | Lists the outgoing messages Mail holds, such as drafts and replies not yet sent. |
| `mail_get_outgoing_message` | Reads one outgoing message. |
| `mail_create_outgoing_message` | Creates an outgoing message in Mail without sending it. |
| `mail_update_outgoing_message` | Changes an outgoing message that has not been sent. |
| `mail_reply` | Creates a reply to a received message as an outgoing message without sending it. |
| `mail_forward` | Creates a forward of a received message as an outgoing message without sending it. |
| `mail_redirect` | Creates a redirected copy of a received message as an outgoing message without sending it. |
| `mail_send` | Sends one outgoing message from Mail to its recipients. |
| `mail_check_for_new_mail` | Asks Mail to check for new mail in one account or in all of them. |
| `mail_synchronize` | Asks Mail to synchronize one IMAP account with its server. |
| `mail_import_mailbox` | Imports a mailbox exported by Mail, or a folder of them. |
| `mail_open_mailto` | Opens a mailto URL in Mail as a new message window. |
| `mail_list_rules` | Lists Mail's message rules. |
| `mail_get_rule` | Reads one rule: its actions, settings and conditions. |
| `mail_create_rule` | Creates a message rule with the given settings and conditions. |
| `mail_update_rule` | Changes the settings of a rule and adds conditions to it. |
| `mail_delete_rule` | Deletes one rule. |
| `mail_delete_rule_condition` | Deletes one condition of a rule. |
| `mail_list_signatures` | Lists Mail's signatures by name. |
| `mail_get_signature` | Reads the content of one signature. |
| `mail_create_signature` | Creates a signature with the given name and content. |
| `mail_update_signature` | Changes a signature's name or content. |
| `mail_delete_signature` | Deletes one signature. |
| `mail_list_message_viewers` | Lists Mail's message viewer windows. |
| `mail_update_message_viewer` | Changes how a message viewer window looks. |

Each tool is its own permission switch in Claude, so reading, changing, deleting and sending are chosen separately.

Every result and receipt names what it touched. A message is named by its subject, sender and date, and addressed by its id, written `account/mailbox/number`: the number is Mail's own `id` of the message in that mailbox, a `/` or `%` inside a name is written `%2F` or `%25`, and the id comes from the `id=` of a line of `mail_search` or `mail_list_selected_messages`. An id is refused once it no longer resolves to a message. A mailbox is named by its account and name, an outgoing message by its subject and recipients, and accounts, rules and signatures by name. A receipt lists up to 10 names, then the count.

Moving, deleting and junking messages require `expected_names`, the subjects in the order of `ids`, and renaming an account or a mailbox, and deleting a mailbox, a rule, a signature or a condition, require `expected_name`. Sending requires `expected_name`, the recipients as Mail holds them (to, cc, bcc, a person's name where Mail has one and the address otherwise); Mail is read again just before the send and nothing is sent when the message changed. A name is compared with the present one ignoring letter case and surrounding spaces, and a call whose names differ changes nothing and answers with both. `confirm=true` is required to delete, to send, to mark messages as Junk, to turn on `always_bcc_myself` or `always_cc_myself`, for a rule that forwards, redirects, replies, deletes or moves to Trash or Junk, and for an account change that points the account elsewhere or makes Mail delete mail by itself. An account's password, and an SMTP server's, are never read, returned or set.

Moving, copying and deleting messages are read back from the message counts of the mailboxes: the receipt says what Mail showed and, when it did not show the change within 3 seconds, says that and claims nothing.

## What it can reach

It controls Mail.app and no other application. The first call that sends Mail an Apple event makes macOS ask "apple-mail-mcp wants to control Mail"; the grant is kept under System Settings → Privacy & Security → Automation. `mail_status` reports the state without sending an event and without asking. If Mail is not running, a tool says so; with the tool `workspace_open_application` available, call it with bundleIdentifier `com.apple.mail` and repeat the call.

It reaches only the folders you choose, in the macOS folder panel that `mail_choose_folder` opens; no folder is written into its code or its entitlements. A chosen folder is open to the server with everything inside it, for reading and for new files, so choose the narrowest one that holds what you need. The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-mail-mcp/Data/Library/Application Support` and restart Claude.

Mail can use only a path whose access this server holds: an attachment to compose or a mailbox to import must be inside a chosen folder. An attachment of a received message is saved in the folder chosen last. A call for a file outside the chosen folders (links and `..` resolved) is refused before an event is sent, and says to call `mail_choose_folder`, which opens the panel at that file's folder. A Finder alias in such a path is followed to its original, which has to be in a chosen folder too, and the result says so.

The server never reads a file's content. It cannot use the network. It runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`, which hold Apple events to Mail, the folders you choose and the log folder.

## Log

Every call is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-mail-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the tool, its effect, the kind of object, the name and id of each object touched (a name is cut to 60 characters), how many there were, the outcome, the kind of error and the duration. Names are subjects, mailbox and account names, and people's names: an address appears only where Mail holds no name. A call that deletes or sends is written once before it acts and once after. It never holds the body of a message, a password, a search text or the value of any argument.

## Install and build

Requirements: macOS 27.0 or later, Swift 6.0 or later (Xcode 27 ships it) and a code signing identity.

Run `./scripts/pack.sh` from the repository folder. It checks that Scripting Bridge is not used, builds the release binary for Apple silicon, takes the icon from the Mail.app installed on this Mac (the icon is never committed), signs the binary with the entitlements, checks the sandbox and the tools, and writes `dist/apple-mail-mcp.mcpb`. Set `MCPB_SIGN_IDENTITY` to the name or hash of your Developer ID Application certificate; unset, it signs ad hoc and macOS asks for permission again after every rebuild. Then open `dist/apple-mail-mcp.mcpb` with Claude Desktop.

Open Mail first, then call `mail_list_accounts` and approve the permission dialog.

```bash
swift build --build-tests
swift test
```

The tests run against an in-memory fake of Mail's replies and need no permission and no running Mail, apart from `SdefTests`, which compares every class, property, access, type, enumerator and command code the server uses with the installed `Mail.sdef` (read as a file; no Apple event is sent) and is skipped where Mail is not installed. Every fixture address uses the reserved `.invalid` top-level domain.

## Known limits

- **What was run against a live Mail (macOS 27.3) and what was not.** Two probes were run by the owner, before the names, the read-backs and the folders of this version existed. The read-only one: every account with its name and addresses, an account by name and the error for an absent name, the mailboxes of an account with names and unread counts in one event each, a mailbox by position with its account and container, by position in its container, with `whose name is X` and by name inside its direct container (all read back equal), the six special mailboxes, message counts with and without `each`, every `whose` shape the search uses, a message by position inside a `whose` clause and the error past the end, every property of a message with its recipients, mailbox and account, a message by id, attachment ids and names of received messages, signatures, an SMTP server and a message viewer. The draft probe made one invisible outgoing message and showed that its id, subject, visibility and content read; that `make` of an attachment answers a missing value but the attachment is there, and `count each attachment` of its content (and of the draft) then says 1; that the file name of an attachment of a draft answers -1728 and the list of them -10000; and that `close` with saving no and `delete` both answer a missing value and leave the outgoing message in place. **Not run:** sending, replying, forwarding and redirecting, moving, duplicating and deleting messages, deleting mailboxes, creating and changing rules, signatures, mailboxes, accounts and settings, importing, the read-back after a change, reading a message's subject, sender and date before a change, counting the messages of a mailbox after a move, and Mail's use of a file in a chosen folder.
- **Mail refuses some properties by itself,** with error -10000: the application's `primary email`, `background activity count` and `fetches automatically`, the `authentication` of an account and of an SMTP server, and a viewer's `sort column` and `visible columns`. The tools list them as not read, with the number, and never as empty.
- **Mail refuses a range of elements** (`1 thru 25`) with -1708 or -1728, so no range is ever sent: a page is read by index, one message at a time, from a `whose` clause. A search with no filter asks for "message N of the mailbox"; "message N of every message of the mailbox" is refused with -1728.
- **Looking a mailbox up by name inside its account answers -1728,** so mailboxes are found by reading the names once and taking the element by position.
- **Drafts cannot be removed from here.** Closing and deleting an outgoing message were measured to leave it in place, so no tool claims to do either and the store refuses to try: a draft stays in Mail until it is sent or removed by hand in Mail, and every tool that creates one says so.
- **Attachments of a draft are counted, never named.** Mail gives the count and nothing else. After attaching, the count is read until it has grown, for at most 3 seconds, and otherwise the call says it is not known whether the file was attached. `mail_send` reads the count; when this server added files to that draft in this process and Mail now counts fewer, or the count cannot be read, nothing is sent. A draft made elsewhere is sent, and the receipt states its count.
- **Two mailboxes of one name are never chosen between.** The tools address a mailbox by account and name alone, so when a name matches more than one mailbox of an account every tool that looks it up refuses before anything is sent and names the containers; rename one in Mail. A mailbox's name is the name Mail gives it, not a path through its containers.
- **Errors from Mail are never read as empty answers.** The server checks the error number of every reply. A property that cannot be read is an error that names the property and the number; only the missing-value type is shown as none. A lookup that finds nothing (-1728, -1719) is "not found", and a `whose` that matches nothing is none. A call during which an event failed ends in an error that says so; for a write it says the change may have been made, and a time-out (-1712) is named as one. After a write the value is read until Mail reports what was set, for at most 3 seconds, and the call then says it did not settle instead of claiming a state. `mail_send` sends one event and never repeats it: a time-out, any failure or a reply that is not `true` is reported as "not known whether it was sent", with how to check, never as not sent.
- **One row Mail cannot read never takes a page down.** A search, a selection and the outgoing list return the other rows and say how many they could not read and why. The newest and oldest rows of a mailbox are read first to tell its order, and when one of those fails the call fails.
- **Search reads one mailbox per call**, matched by Mail itself. The dictionary has no order across mailboxes, so searching several means one call for each. Text matches as Mail's own `contains` does, and bodies are not searched. Reading a row costs Mail 6 Apple events, so a call reads rows for no longer than 60 seconds and says so when it stopped early.
- **Every page of a search asks Mail again.** Nothing is cached between calls, so mail that arrives between two pages shifts the rows by one.
- **Moving or deleting changes ids.** An id from before is not valid afterwards; search again.
- **A move, copy or delete is read back by counting.** The receipt compares the message counts of the mailboxes before and after; mail that arrives meanwhile can make the counts differ from what was done, and a move into the mailbox the message is in is not read back.
- **Moving or copying to another account** puts the message on that account's server. A copy needs no confirmation because the message is kept; a move never goes into a Trash or Junk mailbox: `mail_delete_messages` and `mail_junk_messages` do that, and always need confirmation.
- **Trash and Junk mailboxes are recognised** by the mailbox's name (English, Spanish, French, German, Italian, Portuguese, Dutch, Catalan and Basque names) and by the names Mail gives its own Trash and Junk mailboxes; a mailbox that holds discarded mail under another name is not recognised, in a move or in a rule. A move into a recognised one is refused with the tools that do it.
- **A save that times out** may still finish later and leave a hidden file named `.mail-attachment-` and a number in the chosen folder; it holds the attachment and can be deleted.
- **Names that are not unique.** Rules and signatures are found by name; Mail refuses a call when two have the same name.
- **A reply, forward or redirect takes no text from the command itself.** Change it afterwards with `mail_update_outgoing_message`; Mail takes the content back as plain text, so quoted formatting is lost.
- **No HTML.** Composing is plain text. `html content` and `vcard path` are deprecated no-ops in the dictionary, and so are `bounce`, the LDAP servers and the OLD message editors; none is exposed.
- **One rule type is left out.** `sender is VIP` shares its four-character code, `tsig`, with `sender is not member of group` in the dictionary (`SdefTests` checks it), so Mail cannot be told which one is meant and VIP is not offered. A condition that Mail reports with that code is shown as `sender is not member of group`, with a notice that it may be a VIP condition. A rule's `run script` can be read but not set.
- **Importing a mailbox needs Mail to be able to read the path.** Mail is sandboxed too, and uses only a path whose access this server passes on with the Apple event. Whether Mail can open a file in a chosen folder was not tried.

## Licence

MIT.
