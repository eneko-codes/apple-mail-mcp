import Foundation

public enum MailMCPServer {

    public static let name = "apple-mail-mcp"
    public static let version = "4.0.0"

    public static func run(store: (any MailStore)? = nil) async {
        let store = store ?? EventMailStore()
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: MailTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: MailTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: FolderChoosing(tools, server: name), log: log)
    }
}
