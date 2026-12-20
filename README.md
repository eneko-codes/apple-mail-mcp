# apple-mail-mcp

A local MCP server, written in Swift, that gives Claude the macOS **Mail** app through Apple events. It ships as a Claude extension.

Mail has no framework a separate process can use, so this server builds Apple events in its own process and sends them to Mail.app, with the names of Mail's scripting dictionary (`sdef /System/Applications/Mail.app`): accounts, mailboxes, messages, attachments, outgoing messages, rules, signatures and viewer windows, and the commands `move`, `duplicate`, `delete`, `reply`, `forward`, `redirect`, `send`, `save`, `check for new mail`, `synchronize`, `import Mail mailbox` and `mailto`. A search is a native filter ("whose") that Mail evaluates. Mail must be running, and this server never launches it. There is no network, no credential and no cloud API.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `mail_status` | Checks whether Mail is running and whether this server may control it, without sending Mail an Apple event. It reads no mail. |
| `mail_get_application` | Reads the properties of the Mail application itself, named as Mail's scripting dictionary names them: how often it fetches, how replies quote and in which colors, the default message format, the fonts, the signature choice, always cc or bcc myself, the primary email address and the names of the special mailboxes. It reads no message. |
| `mail_update_application` | Changes Mail's own settings, the ones mail_get_application marks as changeable. Each argument is one property of Mail's scripting dictionary, with its spaces written as underscores. Pass at least one. A property is read back after it is set, and the call fails when Mail does not keep it. A number outside its range is moved to the nearest allowed value and the first lines say so. |
| `mail_list_accounts` | Lists the mail accounts with their addresses. It reads no message content and no mailbox. |
| `mail_get_account` | Reads the properties of one account that Mail's scripting dictionary names: its type, addresses, server, port, user name, authentication, delivery account, trash and junk settings, and for IMAP and POP accounts their own settings. No credential is read. |
| `mail_update_account` | Changes settings of one account, each argument being a property of Mail's scripting dictionary with its spaces written as underscores; 'name' is the new name, which makes the ids of that account's messages stop resolving. Pass at least one. A setting that belongs to another account type (a POP setting on an IMAP account) is refused. Each property is read back and the call fails when Mail did not keep it. No credential can be set here. |
| `mail_list_smtp_servers` | Lists the SMTP servers Mail sends through, with their settings. No credential is read. |
| `mail_list_mailboxes` | Lists the mailboxes of every account, or of one, with their unread counts. It reads no message content. |
| `mail_create_mailbox` | Creates a mailbox with Mail's make command, in an account or inside another mailbox of it. |
| `mail_update_mailbox` | Renames a mailbox. The ids of its messages stop resolving, because they hold the mailbox's name. |
| `mail_delete_mailbox` | Deletes a mailbox with Mail's delete command, and the messages in it. Whether they are kept in a Trash mailbox depends on the account and is not reported. |
| `mail_search` | Finds messages in one mailbox, by subject, sender, date received and read status; it reads one mailbox per call. Mail does the matching, with a whose clause, so bodies are not searched and a text matches as Mail's own 'contains' does. Reading a row costs Mail 6 Apple events. One call stops reading after 60 seconds. |
| `mail_get_message` | Reads one message by its id. Reading it does not mark it as read. |
| `mail_get_message_source` | Reads the raw source of one message, or all its headers, as Mail holds them. Reading it does not mark the message as read. |
| `mail_update_message` | Sets the read status, flagged status, flag index, junk mail status or background color of received messages, with each property of Mail's scripting dictionary named as an argument. Pass at least one. At most 100 ids a call; an id that no longer resolves is skipped and listed. Each state is read back from Mail, except for a message that Mail has already moved out of its mailbox: junk_mail_status=true makes Mail move the messages to Junk, which empties itself, so their ids stop resolving and their state cannot be read back. |
| `mail_list_attachments` | Lists the attachments of one received message. |
| `mail_save_attachment` | Has Mail save one attachment of a received message into the Downloads folder, under its own name, with a "/" or ":" or a control character turned into "-", a leading "." made visible and the name cut to 200 bytes: the name comes from the received message and is never trusted. Mail writes the file under a temporary name nobody else has, and the file is then given its own name, so it never overwrites: a name that is taken gets a number ("report 2.pdf"). The attachment must have been downloaded by Mail. The call fails if no file landed. |
| `mail_list_selected_messages` | Lists the messages selected in Mail, or in one message viewer window. It reads what is on the person's screen. |
| `mail_move_messages` | Moves received messages to another mailbox, with Mail's move command. The messages get new ids, so the old ids stop resolving. One call takes at most 100 ids; an id that no longer resolves is skipped and listed. Mail empties Trash and Junk mailboxes by itself, so a move into one can lose the messages. |
| `mail_copy_messages` | Copies received messages to another mailbox, with Mail's duplicate command; the originals stay where they are. One call takes at most 100 ids; an id that no longer resolves is skipped and listed. Copying twice makes two copies. |
| `mail_delete_messages` | Deletes received messages with Mail's delete command, which Mail answers as the Delete key does. Whether Mail keeps them in a Trash mailbox depends on the account and is not reported. A draft or other outgoing message is not a received message: no tool removes one. One call takes at most 100 ids; an id that no longer resolves is skipped and listed. |
| `mail_list_outgoing_messages` | Lists the outgoing messages Mail holds: drafts being composed and replies, forwards and redirects not yet sent. Bodies are not listed. |
| `mail_get_outgoing_message` | Reads one outgoing message. |
| `mail_create_outgoing_message` | Creates an outgoing message in Mail without sending it. Its window stays hidden unless 'visible' is true. With save=true Mail also saves it as a draft, after the attachments and the signature are added. The message stays in Mail until it is sent or removed by hand in Mail: no tool removes it. |
| `mail_update_outgoing_message` | Changes an outgoing message that has not been sent: its sender, subject, content or visibility, adds recipients (none can be removed here), attachments and a signature. Pass at least one. 'content' needs 'content_mode', and Mail takes the content back as plain text, so a reply loses the formatting of its quoted text. |
| `mail_reply` | Creates a reply of a received message as an outgoing message with Mail's own command, which fills in what Mail fills in. Nothing is sent. Mail does not accept new text with the command itself. The message stays in Mail until it is sent or removed by hand in Mail: no tool removes it. |
| `mail_forward` | Creates a forward of a received message as an outgoing message with Mail's own command, which fills in what Mail fills in. Nothing is sent. Mail does not accept new text with the command itself. The message stays in Mail until it is sent or removed by hand in Mail: no tool removes it. |
| `mail_redirect` | Creates a redirected copy of a received message as an outgoing message with Mail's own command, which fills in what Mail fills in. Nothing is sent. Mail does not accept new text with the command itself. The message stays in Mail until it is sent or removed by hand in Mail: no tool removes it. |
| `mail_send` | Sends one outgoing message with Mail's send command. It cannot be undone: there is no recall, and the message leaves the machine at once, always whole. If Mail has not answered after 120 seconds the call ends with an error, and the message may still go out. |
| `mail_check_for_new_mail` | Asks Mail to check for new mail, in one account or in all of them. Mail does it in the background and the call does not wait for it. |
| `mail_synchronize` | Asks Mail to synchronize one IMAP account with its server. Mail does it in the background and the call does not wait for it. |
| `mail_import_mailbox` | Imports a mailbox exported by Mail, or a folder of them, with Mail's import command. The path must be inside the Desktop, Documents, Downloads or Code folder of the home folder. Importing twice imports twice. |
| `mail_open_mailto` | Opens a mailto URL in Mail, which shows a new message window filled in from it. It changes what is on the person's screen; nothing is sent. |
| `mail_list_rules` | Lists Mail's message rules. |
| `mail_get_rule` | Reads one rule: its actions, settings and conditions. |
| `mail_create_rule` | Creates a message rule with Mail's make command, with the settings and the conditions given. A rule that runs a script cannot be made here. |
| `mail_update_rule` | Changes the settings of a rule and adds conditions to it; a condition is removed with mail_delete_rule_condition. Pass at least one. Each setting is read back. |
| `mail_delete_rule` | Deletes a rule with Mail's delete command. It cannot be undone from here. |
| `mail_delete_rule_condition` | Deletes one condition of a rule, which cannot be undone from here. The conditions after it move up by one. |
| `mail_list_signatures` | Lists Mail's signatures by name. |
| `mail_get_signature` | Reads one signature's content. Mail returns the styled version over the plain text when there is one, as plain text here. |
| `mail_create_signature` | Creates a signature with Mail's make command. |
| `mail_update_signature` | Changes a signature's name or content. Pass at least one; the content is replaced whole and Mail keeps it as plain text. |
| `mail_delete_signature` | Deletes a signature with Mail's delete command. It cannot be undone from here. |
| `mail_list_message_viewers` | Lists Mail's message viewer windows with their sort column, sort direction, visible panes and columns. |
| `mail_update_message_viewer` | Changes how a message viewer window looks: its sort column and direction, whether the mailbox list and the preview pane are visible, and which columns show. It changes what is on the person's screen. Pass at least one. |

Each tool is its own permission switch in Claude, so reading, changing, deleting and sending are chosen separately.

Every result and receipt names what it touched. A message is named by its subject, sender and date, and addressed by its id, written `account/mailbox/number`: the number is Mail's own `id` of the message in that mailbox, a `/` or `%` inside a name is written `%2F` or `%25`, and the id comes from the `id=` of a line of `mail_search` or `mail_list_selected_messages`. An id is refused once it no longer resolves to a message. A mailbox is named by its account and name, an outgoing message by its subject and recipients, and accounts, rules and signatures by name. A receipt lists up to 10 names, then the count.

Moving or deleting messages, and marking them as Junk, require `expected_names`, the subjects in the order of `ids`, and deleting a mailbox, a rule, a signature or a condition requires `expected_name`. Sending requires `expected_name`, the recipients as Mail holds them (to, cc, bcc, a person's name where Mail has one and the address otherwise); Mail is read again just before the send and nothing is sent when the message changed. A name is compared with the present one ignoring letter case and surrounding spaces, and a call whose names differ changes nothing and answers with both. `confirm=true` is required to delete, to send, to move messages into a Trash or Junk mailbox, to mark them as Junk, to turn on `always_bcc_myself` or `always_cc_myself`, for a rule that forwards, redirects, replies, deletes or moves to Trash or Junk, and for an account change that points the account elsewhere or makes Mail delete mail by itself. An account's password, and an SMTP server's, are never read, returned or set.

Moving, copying and deleting messages are read back from the message counts of the mailboxes: the receipt says what Mail showed and, when it did not show the change within 3 seconds, says that and claims nothing.

## What it can reach

It controls Mail.app and no other application. The first call that sends Mail an Apple event makes macOS ask "apple-mail-mcp wants to control Mail"; the grant is kept under System Settings → Privacy & Security → Automation. `mail_status` reports the state without sending an event and without asking. If Mail is not running, a tool says so; with the tool `workspace_open_application` available, call it with bundleIdentifier `com.apple.mail` and repeat the call.

It reads and writes `~/Downloads`, where Mail saves attachments, and reads `~/Desktop`, `~/Documents` and `~/Code`, and only to hand Mail a path: an attachment to compose or a mailbox to import must be a file inside one of those four folders (links and `..` resolved), because Mail can use only a path whose access this server holds, and any other path is refused before an event is sent. The server never reads a file's content. It cannot use the network. It runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`, which hold Apple events to Mail, those folders and the log folder.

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

- **What was run against a live Mail (macOS 27.3) and what was not.** Two probes were run by the owner, before the names, the read-backs and the folders of this version existed. The read-only one: every account with its name and addresses, an account by name and the error for an absent name, the mailboxes of an account with names and unread counts in one event each, a mailbox by position with its account and container, by position in its container, with `whose name is X` and by name inside its direct container (all read back equal), the six special mailboxes, message counts with and without `each`, every `whose` shape the search uses, a message by position inside a `whose` clause and the error past the end, every property of a message with its recipients, mailbox and account, a message by id, attachment ids and names of received messages, signatures, an SMTP server and a message viewer. The draft probe made one invisible outgoing message and showed that its id, subject, visibility and content read; that `make` of an attachment answers a missing value but the attachment is there, and `count each attachment` of its content (and of the draft) then says 1; that the file name of an attachment of a draft answers -1728 and the list of them -10000; and that `close` with saving no and `delete` both answer a missing value and leave the outgoing message in place. **Not run:** sending, replying, forwarding and redirecting, moving, duplicating and deleting messages, deleting mailboxes, creating and changing rules, signatures, mailboxes, accounts and settings, importing, the read-back after a change, reading a message's subject, sender and date before a change, counting the messages of a mailbox after a move, and Mail's use of a file in Desktop, Documents or `~/Code`.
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
- **Moving or copying to another account** puts the message on that account's server. A copy needs no confirmation because the message is kept; a move needs it only into a Trash or Junk mailbox, and deleting always.
- **Trash and Junk mailboxes are recognised** by the mailbox's name (English, Spanish, French, German, Italian, Portuguese, Dutch, Catalan and Basque names) and by the names Mail gives its own Trash and Junk mailboxes; a mailbox that holds discarded mail under another name is not recognised, in a move or in a rule.
- **A save that times out** may still finish later and leave a hidden file named `.mail-attachment-` and a number in Downloads; it holds the attachment and can be deleted.
- **Names that are not unique.** Rules and signatures are found by name; Mail refuses a call when two have the same name.
- **A reply, forward or redirect takes no text from the command itself.** Change it afterwards with `mail_update_outgoing_message`; Mail takes the content back as plain text, so quoted formatting is lost.
- **No HTML.** Composing is plain text. `html content` and `vcard path` are deprecated no-ops in the dictionary, and so are `bounce`, the LDAP servers and the OLD message editors; none is exposed.
- **One rule type is left out.** `sender is VIP` shares its four-character code, `tsig`, with `sender is not member of group` in the dictionary (`SdefTests` checks it), so Mail cannot be told which one is meant and VIP is not offered. A condition that Mail reports with that code is shown as `sender is not member of group`, with a notice that it may be a VIP condition. A rule's `run script` can be read but not set.
- **Importing a mailbox needs Mail to be able to read the path.** Mail is sandboxed too, and uses only a path whose access this server passes on with the Apple event. Downloads, Desktop, Documents and `~/Code` are the folders this server holds; whether Mail can open a file in each of them was not tried.

## Licence

MIT.
