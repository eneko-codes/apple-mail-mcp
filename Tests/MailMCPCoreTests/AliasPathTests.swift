import Foundation
import Testing

@testable import MailMCPCore

@Suite("A Finder alias given as a path")
struct AliasPathTests {
    private let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString)")
        for folder in ["Second", "Chosen", "Elsewhere"] {
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    private func alias(_ name: String, of original: String) throws {
        try Data("invented".utf8).write(to: home.appendingPathComponent(original))
        let data = try home.appendingPathComponent(original).bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(data, to: home.appendingPathComponent(name))
    }

    private func importing(_ name: String, into store: FakeMailStore) async -> ToolOutput {
        let folders = chosen(home.appendingPathComponent("Chosen"), home.appendingPathComponent("Second"))
        let tools = MailTools(store: store, folders: folders)
        return await tools.handle(
            ToolCall(name: "mail_import_mailbox", arguments: ["path": .string(home.appendingPathComponent(name).path)]))
    }

    @Test("Mail is handed the original, and the result says so")
    func followsToTheOriginal() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try alias("Chosen/Archive alias", of: "Second/Archive.mbox")
        let store = FakeMailStore()
        let output = await importing("Chosen/Archive alias", into: store)
        #expect(output.text.contains("is a Finder alias of"), "\(output.text)")
        #expect(store.imported.count == 1 && store.imported.allSatisfy { $0.hasSuffix("/Second/Archive.mbox") }, "\(store.imported)")
    }

    @Test("An original outside the folders Mail may be handed is refused without its path")
    func refusesAnOriginalOutside() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try alias("Chosen/Archive alias", of: "Elsewhere/Hidden.mbox")
        let store = FakeMailStore()
        let output = await importing("Chosen/Archive alias", into: store)
        #expect(output.isError && output.text.contains("this server cannot read"), "\(output.text)")
        #expect(!output.text.contains("Elsewhere") && !output.text.contains("Hidden"))
        #expect(store.imported.isEmpty)
    }
}
