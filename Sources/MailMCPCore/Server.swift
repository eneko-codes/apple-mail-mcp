import Foundation

public enum MailMCPServer {

    public static let name = "apple-mail-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Access to the macOS Mail app through Apple events, with the names of its scripting dictionary. Mail must be running: this server never launches it.

        A message is named by its subject, sender and date and addressed by its id, written account/mailbox/number, which a search gives; a mailbox by its account and name. Every receipt names what it touched. Moving or deleting messages, and moving or marking messages as Junk, needs expected_names (the subjects, in the order of ids); deleting a mailbox, rule or signature needs expected_name; sending needs expected_name, the recipients as Mail holds them. Deleting, sending, moving to Trash or Junk, turning on always_bcc_myself and rules or account settings that act by themselves need confirm=true.

        Lists come in pages and texts in windows of \(Configuration.defaultMaxCharacters) characters; each result says in its first lines what it left out and what to pass for the rest. A search reads one mailbox per call. A call that has not finished after \(Configuration.callTimeLimit.components.seconds) seconds is abandoned; for a tool that writes, the change may still have been made, and mail_send may still have sent.

        Composing is two steps: tools make an outgoing message and send nothing; mail_send sends it, and cannot be undone. A draft cannot be removed from here. Account and SMTP credentials are never read or set. Files for attachments or an import come from Desktop, Documents, Downloads or Code; attachments are saved into Downloads.
        """

    public static func run(store: (any MailStore)? = nil) async {
        let store = store ?? EventMailStore()
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: MailTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: MailTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
