<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-mail-mcp icon">
</p>

# apple-mail-mcp

A local MCP server, written in Swift, exposing the macOS **Mail** app to Claude. It ships
as a Claude extension.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `mail_status` | Checks whether Mail is running and whether this server may control it, without sending Mail an Apple event. It reads no mail. |
| `mail_list_accounts` | Lists the mail accounts with their addresses and mailboxes. It reads no message content. |
| `mail_search` | Finds messages by sender or subject; bodies are not searched. It asks Mail to walk the mailboxes, which is slow and is done again for every page: one call looks at no more than 500 messages, for no longer than 60 seconds, and mailboxes later in the list may not be opened at all. 'account', 'mailbox', 'from_date' and 'to_date' narrow what is walked; the two dates are both included, and one alone runs to the end. |
| `mail_get` | Reads one message by its id, which is opaque and cannot be typed by hand. Reading it does not mark it as read. |
| `mail_send` | Sends one email from the Mail app. It cannot be undone: there is no recall and no draft, and the message leaves the machine at once, always whole. When 'from' is left out Mail picks its default address, and one account can own several. Recipients in 'cc' see each other; recipients in 'bcc' do not. If Mail has not answered after 120 seconds the call ends with an error, and the message may still go out. |

## Install

### Requirements

- macOS 15 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-mail-mcp.mcpb`. Then open `dist/apple-mail-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permission

Open Mail first; the server will not launch it for you.

Call `mail_status`. It reports the permission state **without sending an Apple event** —
it asks the system directly via `AEDeterminePermissionToAutomateTarget` with
`askUserIfNeeded: false` — so it is always safe to call first when something is failing.

Then call `mail_list_accounts`. macOS raises *"apple-mail-mcp wants to control Mail"*. Approve
it, and the grant appears under System Settings → Privacy & Security → Automation.

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through
`Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`.
Sending Apple events needs `NSAppleEventsUsageDescription`, embedded at link time.

If no dialog ever appears:

```bash
otool -P extension/server/apple-mail-mcp | grep NSAppleEventsUsageDescription
```

## Known limits

- **Search matches sender and subject only**, not bodies. Body search would mean pulling
  every message across the event boundary.
- **A fixed scan ceiling per query**, 500 messages across every mailbox the query opens,
  and 60 seconds. The messages looked at are the newest of all those mailboxes together.
  When either limit bites, the first lines of the result say so and what to narrow by — a
  truncated answer is never presented as a complete one. When time runs out, mailboxes
  later in the list may not have been opened at all; the result says how many were.
- **Every page of a search walks the mailboxes again.** Nothing is cached between calls,
  so mail that arrives between two pages shifts the rows by one.
- **No attachments.** Reading or sending them is not exposed.
- **No reply threading.** Mail's `reply` command cannot be driven reliably with a
  caller-supplied body, so a reply would be composed as a new message; that is not wired
  up yet.

## Development

```bash
swift build
swift test
```

The tests run entirely against an in-memory fake with Mail closed. Every fixture address uses the
reserved `.invalid` TLD, which can never resolve — so even a bug that reached the network
could not deliver anything. See `CLAUDE.md`, whose first section is the rule that makes
that non-negotiable.

Manual verification against a live mailbox is the owner's job.

## Licence

MIT.
