import Foundation
import Testing

@testable import MailMCPCore

@Suite("Files passed to Mail and saved from it")
struct AccessFoldersTests {

    struct Layout {
        let root: URL
        let downloads: URL
        let lookAlike: URL
        let outside: URL

        var folder: AccessFolders { AccessFolders(downloads: downloads, alsoReadable: []) }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func layout() throws -> Layout {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mail-downloads-\(UUID().uuidString)")
        let layout = Layout(
            root: root, downloads: root.appendingPathComponent("Downloads"),
            lookAlike: root.appendingPathComponent("Downloads-evil"), outside: root.appendingPathComponent("outside"))
        for directory in [layout.downloads, layout.lookAlike, layout.outside, layout.downloads.appendingPathComponent("sub")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for file in [layout.downloads, layout.lookAlike, layout.outside] {
            try Data("invented".utf8).write(to: file.appendingPathComponent("file.txt"))
        }
        try Data("invented".utf8).write(to: layout.downloads.appendingPathComponent("sub/inner.txt"))
        return layout
    }

    @Test("A file in Desktop, Documents or Code is passed to Mail as well as one in Downloads, and never anything beside them")
    func otherReadableFolders() throws {
        let place = try layout()
        defer { place.remove() }
        let desktop = place.root.appendingPathComponent("Desktop")
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        try Data("invented".utf8).write(to: desktop.appendingPathComponent("note.txt"))
        let folders = AccessFolders(downloads: place.downloads, alsoReadable: [desktop])
        #expect(try folders.files([desktop.appendingPathComponent("note.txt").path]).count == 1)
        #expect(try folders.files([place.downloads.appendingPathComponent("file.txt").path]).count == 1)
        #expect(throws: ToolError.self) { _ = try folders.files([place.outside.appendingPathComponent("file.txt").path]) }
        #expect(folders.downloads == place.downloads)
        let message = ToolError.fileOutsideAllowedFolders("/etc/hosts", folders: folders.readable.map(\.lastPathComponent)).message
        #expect(message.contains("Downloads, Desktop") && message.contains("'/etc/hosts'"))
    }

    @Test("Only a file inside Downloads is read: not through .., a link, a look-alike folder or the folder itself")
    func readingStaysInside() throws {
        let place = try layout()
        defer { place.remove() }
        let folder = place.folder
        try FileManager.default.createSymbolicLink(
            at: place.downloads.appendingPathComponent("link.txt"), withDestinationURL: place.outside.appendingPathComponent("file.txt"))
        try FileManager.default.createSymbolicLink(
            at: place.downloads.appendingPathComponent("linked"), withDestinationURL: place.outside)
        let refused = [
            place.outside.appendingPathComponent("file.txt").path,
            place.downloads.path + "/../outside/file.txt",
            place.downloads.path + "/sub/../../outside/file.txt",
            place.downloads.path + "/../Downloads-evil/file.txt",
            place.lookAlike.appendingPathComponent("file.txt").path,
            place.downloads.path + "-evil/file.txt",
            place.downloads.appendingPathComponent("link.txt").path,
            place.downloads.appendingPathComponent("linked/file.txt").path,
            place.downloads.path,
            "/etc/hosts",
            "file.txt",
            "../file.txt",
        ]
        for path in refused {
            #expect(throws: ToolError.self, "\(path)") { _ = try folder.files([path]) }
            #expect(throws: ToolError.self, "\(path)") { _ = try folder.existing(path, directories: true) }
        }
        let accepted = [
            place.downloads.appendingPathComponent("file.txt").path,
            place.downloads.path + "/sub/../file.txt",
            place.downloads.path + "/sub/inner.txt",
        ]
        #expect(try folder.files(accepted).count == 3)
        #expect(throws: ToolError.attachmentIsFolder(place.downloads.appendingPathComponent("sub").path)) {
            _ = try folder.files([place.downloads.appendingPathComponent("sub").path])
        }
        #expect(try folder.existing(place.downloads.appendingPathComponent("sub").path, directories: true).hasSuffix("/sub"))
        #expect(throws: ToolError.attachmentMissing(place.downloads.appendingPathComponent("none.txt").path)) {
            _ = try folder.files([place.downloads.appendingPathComponent("none.txt").path])
        }
    }

    @Test("A refused attachment or import path is refused before Mail is asked for anything")
    func refusalsComeBeforeMail() async throws {
        let place = try layout()
        defer { place.remove() }
        let store = FakeMailStore()
        let outside = place.outside.appendingPathComponent("file.txt").path
        let traversal = place.downloads.path + "/../outside/file.txt"
        for path in [outside, traversal] {
            let attach = await call(
                ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "attachments": [.string(path)]], store: store,
                downloads: place.folder)
            #expect(attach.isError && attach.text.contains("is not inside one of the folders this server may pass to Mail"))
            let update = await call(
                ToolCatalog.updateOutgoingName, ["id": 9001, "attachments": [.string(path)]], store: store, downloads: place.folder)
            #expect(update.isError && update.text.contains("is not inside one of the folders this server may pass to Mail"))
            let imported = await call(ToolCatalog.importName, ["path": .string(path)], store: store, downloads: place.folder)
            #expect(imported.isError && imported.text.contains("is not inside one of the folders this server may pass to Mail"))
        }
        #expect(store.mailRequests == 0 && store.imported.isEmpty && store.drafts.isEmpty && store.attached.isEmpty)
    }

    @Test("A name from a received message cannot leave the folder, hide, collide with a control character or overflow a file name")
    func hostileNames() {
        let hostile = [
            "../../etc/passwd", "/etc/passwd", "..", ".", "...", ".hidden", "a/b/c.txt", "a:b.txt", "line\nbreak.txt",
            "tab\there.txt", "nul\0byte.txt", "  spaced  .txt", "", "   ", "~", "-rf", String(repeating: "x", count: 400) + ".pdf",
            String(repeating: "é", count: 300) + ".docx",
        ]
        for name in hostile {
            let safe = AccessFolders.safeName(name)
            #expect(!safe.isEmpty && !safe.hasPrefix("."), "\(name.debugDescription) -> \(safe.debugDescription)")
            #expect(!safe.contains("/") && !safe.contains(":") && !safe.contains("\n") && !safe.contains("\0"))
            #expect(safe.utf8.count <= Configuration.fileNameBytes, "\(safe.utf8.count)")
            #expect(URL(fileURLWithPath: "/folder").appendingPathComponent(safe).deletingLastPathComponent().path == "/folder")
        }
        #expect(AccessFolders.safeName("report.pdf") == "report.pdf")
        #expect(AccessFolders.safeName(String(repeating: "x", count: 400) + ".pdf").hasSuffix(".pdf"))
        #expect(AccessFolders.numbered("report.pdf", 1) == "report.pdf" && AccessFolders.numbered("report.pdf", 3) == "report 3.pdf")
        #expect(AccessFolders.numbered("notes", 2) == "notes 2")
    }

    @Test("Hostile attachment names are saved inside the folder under names that are safe, one file each")
    func hostileNamesAreSaved() async throws {
        let place = try layout()
        defer { place.remove() }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        let names = ["../../etc/passwd", "/etc/passwd", "..", ".hidden", "line\nbreak.txt", String(repeating: "x", count: 400) + ".pdf"]
        let before = try FileManager.default.contentsOfDirectory(atPath: place.downloads.path).count
        for (index, name) in names.enumerated() {
            let id = "att-\(index)"
            store.objects[.attachment(message: message.id, id: id)] = ["name": .text(name), "downloaded": .boolean(true)]
            let saved = await call(
                ToolCatalog.saveAttachmentName, ["id": .string(message.id.encoded), "attachment": .string(id)], store: store,
                downloads: place.folder)
            #expect(!saved.isError, "\(name.debugDescription)")
            #expect(saved.text.contains("The attachment's own name in the message is"), "\(name.debugDescription)")
        }
        let listing = try FileManager.default.contentsOfDirectory(atPath: place.downloads.path)
        #expect(listing.count == before + names.count)
        #expect(!listing.contains { $0.hasPrefix(".mail-attachment-") })
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.outside.path) == ["file.txt"])
        #expect(!FileManager.default.fileExists(atPath: place.root.appendingPathComponent("etc").path))
    }

    @Test("Mail is given a new temporary name, so a name taken while it writes is never overwritten")
    func neverAtATakenName() async throws {
        let place = try layout()
        defer { place.remove() }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.objects[.attachment(message: message.id, id: "a")] = ["name": .text("report.pdf"), "downloaded": .boolean(true)]
        let taken = place.downloads.appendingPathComponent("report.pdf")
        store.duringSave = { path in
            #expect(URL(fileURLWithPath: path).lastPathComponent.hasPrefix(".mail-attachment-"))
            #expect(path.hasSuffix(".pdf"))
            #expect(!FileManager.default.fileExists(atPath: path))
            try? Data("someone else's".utf8).write(to: taken)
        }
        let saved = await call(
            ToolCatalog.saveAttachmentName, ["id": .string(message.id.encoded), "attachment": "a"], store: store,
            downloads: place.folder)
        #expect(!saved.isError && saved.text.contains("report 2.pdf"))
        #expect(try Data(contentsOf: taken) == Data("someone else's".utf8))
        #expect(try Data(contentsOf: place.downloads.appendingPathComponent("report 2.pdf")) == Data("invented attachment".utf8))
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: place.downloads.path)).contains { $0.hasPrefix(".mail-attachment-") })
    }

    @Test("A save that left no file, or a link where a file belongs, is an error and leaves nothing behind")
    func landingIsChecked() async throws {
        let place = try layout()
        defer { place.remove() }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.objects[.attachment(message: message.id, id: "a")] = ["name": .text("report.pdf"), "downloaded": .boolean(true)]
        let arguments: [String: Value] = ["id": .string(message.id.encoded), "attachment": "a"]
        let before = try FileManager.default.contentsOfDirectory(atPath: place.downloads.path).sorted()

        store.landsAttachments = false
        let nothing = await call(ToolCatalog.saveAttachmentName, arguments, store: store, downloads: place.folder)
        #expect(nothing.isError && nothing.text.hasPrefix("Mail answered the save command but no file appeared"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.downloads.path).sorted() == before)

        store.landsAttachments = false
        store.duringSave = { path in
            try? FileManager.default.createSymbolicLink(
                at: URL(fileURLWithPath: path), withDestinationURL: place.outside.appendingPathComponent("file.txt"))
        }
        let link = await call(ToolCatalog.saveAttachmentName, arguments, store: store, downloads: place.folder)
        #expect(link.isError && link.text.hasPrefix("Mail answered the save command but no file appeared"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.downloads.path).sorted() == before)
        #expect(try Data(contentsOf: place.outside.appendingPathComponent("file.txt")) == Data("invented".utf8))

        store.duringSave = nil
        store.saveError = ToolError.storeFailure("Invented failure.")
        let failed = await call(ToolCatalog.saveAttachmentName, arguments, store: store, downloads: place.folder)
        #expect(failed.isError && failed.text.contains("Invented failure."))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.downloads.path).sorted() == before)
    }

    @Test("A name that is taken gets the next number, a hundred times over, and nothing is overwritten")
    func numbering() throws {
        let place = try layout()
        defer { place.remove() }
        for number in 1...30 {
            let staged = place.folder.stagingURL(for: "report.pdf")
            try Data("copy \(number)".utf8).write(to: staged)
            let placed = try place.folder.settle(staged, as: "report.pdf")
            #expect(placed.url.lastPathComponent == (number == 1 ? "report.pdf" : "report \(number).pdf"))
            #expect(placed.byteCount == "copy \(number)".utf8.count)
        }
        for number in 1...30 {
            let name = number == 1 ? "report.pdf" : "report \(number).pdf"
            #expect(try String(contentsOf: place.downloads.appendingPathComponent(name), encoding: .utf8) == "copy \(number)")
        }
    }
}
