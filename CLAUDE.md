# CLAUDE.md

## Data rule

This server changes the owner's mail: it moves, copies and deletes received messages, composes, replies, forwards, redirects and sends, and changes Mail's own settings. Deleting and sending need `confirm=true`, and `mail_send` cannot be undone. An account's password, and an SMTP server's, are never exposed: no binding for them exists in the source, `MailToolsTests` fails if the word appears in `Sources` or in any schema or result, and `PasswordTests` fails if a result or a refusal carries one.

Tests run against fakes: `FakeMailStore` for the tools and `FakeMailConnection` for the Apple events, with invented data and `.invalid` addresses, so that even a bug that reached the network could not deliver anything. Debugging against live data is the owner's call, never an agent's: ask once, as an explicit choice, naming the tools, the data and what would be left behind. A send is marked `TESTING: ...` in the subject and goes only to the owner's own address, and a delete is never run without that ask.

## What this is

Mail ships no framework an external process can use (MailKit only builds extensions that run inside Mail), so everything is an Apple event, built and decoded with `NSAppleEventDescriptor` in `AppleEvents.swift`, `AppleEventDescriptors.swift` and `SystemMailConnection.swift`. `AEDeterminePermissionToAutomateTarget` checks consent without sending an event. Mail must already be running; this server never launches it. `scripts/check-no-scripting-bridge.sh` fails the build if Scripting Bridge comes back.

`sdef /System/Applications/Mail.app` is the authority; the names in the tools are the dictionary's.

- Used: the commands `move`, `duplicate`, `delete`, `reply`, `forward`, `redirect`, `send`, `save`, `check for new mail`, `synchronize`, `import Mail mailbox` and `mailto`; the classes `application`, `account` (with `imap account` and `pop account`), `smtp server`, `mailbox`, `message`, `mail attachment`, `outgoing message`, `rule`, `rule condition`, `signature` and `message viewer`, with every property the dictionary does not mark hidden. `SdefTests.nothingIsLeftOut` lists the exceptions.
- Read only here although the dictionary lets a script write them, because writing them would bypass a tool with its own confirmation or identity check: `message.mailbox` (moving), `message.deleted status` (deleting) and `account.email addresses`.
- Never exposed: `account.password` and `smtp server.password`; `bounce`, `ldap server`, `OLD message editor`, `html content`, `vcard path` and the other deprecated no-op properties; `perform mail action with messages`; `extract name from` and `extract address from`; a rule's `run script` can be read but not set; the rule type `sender is VIP`, whose code clashes with `sender is not member of group`.

## Names and identifiers

- A message is named by subject, sender and date (`Format.messageName`), a mailbox by account and name (`Names.mailbox`), an outgoing message by its subject and its recipients, a rule, signature and account by name. Every result and receipt gives each object back as a `TouchedObject` with that name, and the call log takes them from there. A person is named by display name, and an address only where Mail holds no name (`Names.person`): the log never holds an address beside a name, a body or a password.
- A message id is `account/mailbox/number`, where the number is Mail's own `id` of the message, and a `/` or `%` inside a name is written `%2F` or `%25` (`EmailID`). It is refused when it no longer resolves to a message in that mailbox.
- `expected_names` (the subjects, in the order of `ids`) is compared with the present subjects before anything is changed, by `presentMessages`, and `expected_name` by `requireName`, ignoring letter case and surrounding spaces. The error names both. `mail_send` takes the recipients as Mail holds them (to, cc, bcc: a name where there is one, else the address); `SentReceipt.ensureUnchanged` then reads the draft again inside the store just before the send.
- Moving into a Trash or Junk mailbox is refused and names the tools that do it, `mail_delete_messages` and `mail_junk_messages`; marking as Junk, turning on `always_bcc_myself` or `always_cc_myself`, rules and account settings that act by themselves need `confirm=true`. A mailbox is recognised as discarding by its name (`discardingMailboxNames`, in many languages) and by the names Mail gives its own Trash and Junk.
- A move, copy or delete is read back by counting the messages of the source and destination mailboxes until they show it, for at most `Configuration.settleLimit`; the receipt says what was seen and never claims more. Deleting a mailbox, rule or signature is read back by asking Mail for it again.
- One row Mail refuses to read never takes a page down: a search, a selection and the outgoing list return the other rows and count the ones they could not read.

## Facts measured against the real Mail (macOS 27.3)

- A property of an object property is read by getting the object first (`get` of the specifier, then the property of what came back); chained specifiers fail with -1728. No range of elements is ever sent: Mail refuses them (-1708, -1728), so a page is read by index, one message at a time, from a `whose` clause.
- A mailbox is never looked up by name inside its account (-1728): `locateMailbox` reads the names column, takes the element by position and reads its name, account and container back. When two match it throws `ambiguousMailbox` and chooses nothing, and `confirmMailbox` repeats the check right before a delete or a move. A container read as a missing value is not assumed to mean top level.
- A search with no filter asks for "message N of the mailbox"; "message N of every message of the mailbox" is refused with -1728. A message is addressed by its `id` property inside its mailbox with a `whose` clause, never by a position that moves.
- Mail refuses by itself, with -10000, the application's `primary email`, `background activity count` and `fetches automatically`, the `authentication` of an account and of an SMTP server, and a viewer's `sort column` and `visible columns`. `readAll` turns a refused read into `PropertyValue.unread(number)`, which results show as "not read (error N)"; a write whose value reads back as unread throws `notReadBack`.
- A draft cannot be closed or deleted from here: `close` with saving no and `delete` both answer a missing value and leave the outgoing message in Mail, so `deleteObject` refuses one. Mail gives only the count of a draft's attachments (`count each attachment of the content`); their names and list are refused. `AttachmentLedger` remembers what this process added, and `mail_send` refuses a lower count.
- A reply, forward or redirect takes no text from the command itself; the content is set afterwards and comes back as plain text.
- `mail_send` sends one event and never repeats it; any failure, time-out or reply other than `true` is `sendOutcomeUnknown`, which never says the message was not sent.

## Files

Mail saves an attachment under a unique hidden temporary name in the folder the person chose last; `MailFiles.settle` checks that a regular file landed, then moves it to the attachment's name made safe (no `/`, `:` or control character, no leading dot, at most `Configuration.fileNameBytes` bytes), taking the next number when the name is taken. The name comes from a received message and is never trusted. A path handed to Mail (an attachment to compose, a mailbox to import) must be inside a folder of `ChosenFolders`, with links and `..` resolved, because Mail uses only a path whose access this server holds; no code or entitlement names a folder, and any other path is refused before an event is sent. `MailFiles.existing` first follows Finder aliases (`FinderAlias.swift`), hands Mail the original, and counts an original outside the chosen folders as unreadable.

## Changes

- Three files carry the version and must agree: `extension/manifest.json`, `MailMCPServer.version` in `Server.swift` and `CFBundleShortVersionString` in `Resources/Info.plist`. `ReleaseTests` checks it.
- The manifest's tool list and the README's tool table quote each tool's description: `ReleaseTests` checks the table and `scripts/check-tools.sh` the list.
- Sizes, ranges and times are constants in `Configuration`; schemas and `mail_status` quote them by interpolation. `BoundsTests` holds every bound and notice, and `ArgumentOrderTests` spoils each argument of each tool in turn and fails if Mail was asked anything before the refusal: a new tool gets an entry in its table of valid arguments.
- `RuleSafety.swift` holds the rule logic: it asks for what it can tell from the arguments before any Apple event, and only then reads the rule and Mail's own Trash and Junk names. `ConfirmationTests` runs each case with valid arguments.
