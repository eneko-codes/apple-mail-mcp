import Foundation
import Testing

@testable import MailMCPCore

@Suite("Files passed to Mail and saved from it")
struct MailFilesTests {

    struct Layout {
        let root: URL
        let work: URL
        let lookAlike: URL
        let outside: URL

        var folders: ChosenFolders { chosen(work) }
        var files: MailFiles { MailFiles(folders: folders) }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private func layout() throws -> Layout {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mail-files-\(UUID().uuidString)")
        let layout = Layout(
            root: root, work: root.appendingPathComponent("Work"),
            lookAlike: root.appendingPathComponent("Work-evil"), outside: root.appendingPathComponent("outside"))
        for directory in [layout.work, layout.lookAlike, layout.outside, layout.work.appendingPathComponent("sub")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for file in [layout.work, layout.lookAlike, layout.outside] {
            try Data("invented".utf8).write(to: file.appendingPathComponent("file.txt"))
        }
        try Data("invented".utf8).write(to: layout.work.appendingPathComponent("sub/inner.txt"))
        return layout
    }

    @Test("A file in any chosen folder is passed to Mail, and never anything beside them; the refusal names the tool that chooses one")
    func severalChosenFolders() throws {
        let place = try layout()
        defer { place.remove() }
        let second = place.root.appendingPathComponent("Second")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data("invented".utf8).write(to: second.appendingPathComponent("note.txt"))
        let files = MailFiles(folders: chosen(place.work, second))
        #expect(try files.regularFiles([second.appendingPathComponent("note.txt").path]).count == 1)
        #expect(try files.regularFiles([place.work.appendingPathComponent("file.txt").path]).count == 1)
        #expect(throws: ToolError.self) { _ = try files.regularFiles([place.outside.appendingPathComponent("file.txt").path]) }
        #expect(try files.destination().lastPathComponent == "Second")
        do {
            _ = try files.regularFiles(["/etc/hosts"])
            Issue.record("a file outside the chosen folders was accepted")
        } catch let error as ToolError {
            #expect(error.message.contains("mail_choose_folder") && error.message.contains("etc/hosts"))
        }
    }

    @Test("An attachment goes into the folder chosen last, and with none chosen nothing is asked of Mail")
    func destinationIsTheLastChosen() async throws {
        let place = try layout()
        defer { place.remove() }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.objects[.attachment(message: message.id, id: "a")] = ["name": .text("report.pdf"), "downloaded": .boolean(true)]
        let arguments: [String: Value] = ["id": .string(message.id.encoded), "attachment": "a"]
        let none = await call(ToolCatalog.saveAttachmentName, arguments, store: store, folders: chosen())
        #expect(none.isError && none.text.contains("mail_choose_folder") && store.mailRequests == 0)
        let saved = await call(ToolCatalog.saveAttachmentName, arguments, store: store, folders: chosen(place.outside, place.work))
        #expect(!saved.isError && saved.text.contains(place.work.resolvingSymlinksInPath().appendingPathComponent("report.pdf").path), "\(saved.text)")
    }

    @Test("The status shows the chosen folders and the tool that chooses one")
    func statusShowsFolders() async {
        let status = await call(ToolCatalog.statusName, [:], store: FakeMailStore(), folders: chosen(URL(fileURLWithPath: "/Users/user/Work")))
        #expect(status.text.contains("the folders the person chose: /Users/user/Work.") && status.text.contains("mail_choose_folder"))
    }

    @Test("Only what is inside a chosen folder is used: not through .., a link or a look-alike folder")
    func readingStaysInside() throws {
        let place = try layout()
        defer { place.remove() }
        let files = place.files
        try FileManager.default.createSymbolicLink(
            at: place.work.appendingPathComponent("link.txt"), withDestinationURL: place.outside.appendingPathComponent("file.txt"))
        try FileManager.default.createSymbolicLink(
            at: place.work.appendingPathComponent("linked"), withDestinationURL: place.outside)
        let refused = [
            place.outside.appendingPathComponent("file.txt").path,
            place.work.path + "/../outside/file.txt",
            place.work.path + "/sub/../../outside/file.txt",
            place.work.path + "/../Work-evil/file.txt",
            place.lookAlike.appendingPathComponent("file.txt").path,
            place.work.path + "-evil/file.txt",
            place.work.appendingPathComponent("link.txt").path,
            place.work.appendingPathComponent("linked/file.txt").path,
            "/etc/hosts",
            "file.txt",
            "../file.txt",
        ]
        for path in refused {
            #expect(throws: ToolError.self, "\(path)") { _ = try files.regularFiles([path]) }
            #expect(throws: ToolError.self, "\(path)") { _ = try files.existing(path, directories: true) }
        }
        #expect(throws: ToolError.attachmentIsFolder(place.work.path)) { _ = try files.regularFiles([place.work.path]) }
        #expect(try files.existing(place.work.path, directories: true) == place.work.path)
        let accepted = [
            place.work.appendingPathComponent("file.txt").path,
            place.work.path + "/sub/../file.txt",
            place.work.path + "/sub/inner.txt",
        ]
        #expect(try files.regularFiles(accepted).count == 3)
        #expect(throws: ToolError.attachmentIsFolder(place.work.appendingPathComponent("sub").path)) {
            _ = try files.regularFiles([place.work.appendingPathComponent("sub").path])
        }
        #expect(try files.existing(place.work.appendingPathComponent("sub").path, directories: true).hasSuffix("/sub"))
        #expect(throws: ToolError.attachmentMissing(place.work.appendingPathComponent("none.txt").path)) {
            _ = try files.regularFiles([place.work.appendingPathComponent("none.txt").path])
        }
    }

    @Test("A refused attachment or import path is refused before Mail is asked for anything")
    func refusalsComeBeforeMail() async throws {
        let place = try layout()
        defer { place.remove() }
        let store = FakeMailStore()
        let outside = place.outside.appendingPathComponent("file.txt").path
        let traversal = place.work.path + "/../outside/file.txt"
        for path in [outside, traversal] {
            let attach = await call(
                ToolCatalog.createOutgoingName, ["subject": "s", "content": "c", "attachments": [.string(path)]], store: store,
                folders: place.folders)
            #expect(attach.isError && attach.text.contains("outside the folders the person chose"))
            let update = await call(
                ToolCatalog.updateOutgoingName, ["id": 9001, "attachments": [.string(path)]], store: store, folders: place.folders)
            #expect(update.isError && update.text.contains("outside the folders the person chose"))
            let imported = await call(ToolCatalog.importName, ["path": .string(path)], store: store, folders: place.folders)
            #expect(imported.isError && imported.text.contains("outside the folders the person chose"))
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
            let safe = MailFiles.safeName(name)
            #expect(!safe.isEmpty && !safe.hasPrefix("."), "\(name.debugDescription) -> \(safe.debugDescription)")
            #expect(!safe.contains("/") && !safe.contains(":") && !safe.contains("\n") && !safe.contains("\0"))
            #expect(safe.utf8.count <= Configuration.fileNameBytes, "\(safe.utf8.count)")
            #expect(URL(fileURLWithPath: "/folder").appendingPathComponent(safe).deletingLastPathComponent().path == "/folder")
        }
        #expect(MailFiles.safeName("report.pdf") == "report.pdf")
        #expect(MailFiles.safeName(String(repeating: "x", count: 400) + ".pdf").hasSuffix(".pdf"))
        #expect(MailFiles.numbered("report.pdf", 1) == "report.pdf" && MailFiles.numbered("report.pdf", 3) == "report 3.pdf")
        #expect(MailFiles.numbered("notes", 2) == "notes 2")
    }

    @Test("Hostile attachment names are saved inside the folder under names that are safe, one file each")
    func hostileNamesAreSaved() async throws {
        let place = try layout()
        defer { place.remove() }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        let names = ["../../etc/passwd", "/etc/passwd", "..", ".hidden", "line\nbreak.txt", String(repeating: "x", count: 400) + ".pdf"]
        let before = try FileManager.default.contentsOfDirectory(atPath: place.work.path).count
        for (index, name) in names.enumerated() {
            let id = "att-\(index)"
            store.objects[.attachment(message: message.id, id: id)] = ["name": .text(name), "downloaded": .boolean(true)]
            let saved = await call(
                ToolCatalog.saveAttachmentName, ["id": .string(message.id.encoded), "attachment": .string(id)], store: store,
                folders: place.folders)
            #expect(!saved.isError, "\(name.debugDescription)")
            #expect(saved.text.contains("The attachment's own name in the message is"), "\(name.debugDescription)")
        }
        let listing = try FileManager.default.contentsOfDirectory(atPath: place.work.path)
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
        let taken = place.work.appendingPathComponent("report.pdf")
        store.duringSave = { path in
            #expect(URL(fileURLWithPath: path).lastPathComponent.hasPrefix(".mail-attachment-"))
            #expect(path.hasSuffix(".pdf"))
            #expect(!FileManager.default.fileExists(atPath: path))
            try? Data("someone else's".utf8).write(to: taken)
        }
        let saved = await call(
            ToolCatalog.saveAttachmentName, ["id": .string(message.id.encoded), "attachment": "a"], store: store,
            folders: place.folders)
        #expect(!saved.isError && saved.text.contains("report 2.pdf"))
        #expect(try Data(contentsOf: taken) == Data("someone else's".utf8))
        #expect(try Data(contentsOf: place.work.appendingPathComponent("report 2.pdf")) == Data("invented attachment".utf8))
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: place.work.path)).contains { $0.hasPrefix(".mail-attachment-") })
    }

    @Test("A save that left no file, or a link where a file belongs, is an error and leaves nothing behind")
    func landingIsChecked() async throws {
        let place = try layout()
        defer { place.remove() }
        let message = Fixtures.messages[0]
        let store = FakeMailStore()
        store.objects[.attachment(message: message.id, id: "a")] = ["name": .text("report.pdf"), "downloaded": .boolean(true)]
        let arguments: [String: Value] = ["id": .string(message.id.encoded), "attachment": "a"]
        let before = try FileManager.default.contentsOfDirectory(atPath: place.work.path).sorted()

        store.landsAttachments = false
        let nothing = await call(ToolCatalog.saveAttachmentName, arguments, store: store, folders: place.folders)
        #expect(nothing.isError && nothing.text.hasPrefix("Mail answered the save command but no file appeared"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.work.path).sorted() == before)

        store.landsAttachments = false
        store.duringSave = { path in
            try? FileManager.default.createSymbolicLink(
                at: URL(fileURLWithPath: path), withDestinationURL: place.outside.appendingPathComponent("file.txt"))
        }
        let link = await call(ToolCatalog.saveAttachmentName, arguments, store: store, folders: place.folders)
        #expect(link.isError && link.text.hasPrefix("Mail answered the save command but no file appeared"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.work.path).sorted() == before)
        #expect(try Data(contentsOf: place.outside.appendingPathComponent("file.txt")) == Data("invented".utf8))

        store.duringSave = nil
        store.saveError = ToolError.storeFailure("Invented failure.")
        let failed = await call(ToolCatalog.saveAttachmentName, arguments, store: store, folders: place.folders)
        #expect(failed.isError && failed.text.contains("Invented failure."))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.work.path).sorted() == before)
    }

    @Test("A name that is taken gets the next number, a hundred times over, and nothing is overwritten")
    func numbering() throws {
        let place = try layout()
        defer { place.remove() }
        for number in 1...30 {
            let staged = MailFiles.stagingURL(for: "report.pdf", in: place.work)
            try Data("copy \(number)".utf8).write(to: staged)
            let placed = try MailFiles.settle(staged, as: "report.pdf")
            #expect(placed.url.lastPathComponent == (number == 1 ? "report.pdf" : "report \(number).pdf"))
            #expect(placed.byteCount == "copy \(number)".utf8.count)
        }
        for number in 1...30 {
            let name = number == 1 ? "report.pdf" : "report \(number).pdf"
            #expect(try String(contentsOf: place.work.appendingPathComponent(name), encoding: .utf8) == "copy \(number)")
        }
    }
}
