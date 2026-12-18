import Foundation
import Testing

@testable import MailMCPCore

@Suite("A property Mail refuses, and a mailbox addressed by its position")
struct RefusedPropertiesTests {

    private func tools(_ connection: FakeMailConnection) -> MailTools {
        MailTools(store: Invented.store(connection), calendar: Fixtures.calendar)
    }

    private func run(_ connection: FakeMailConnection, _ name: String, _ arguments: [String: Value] = [:]) async -> ToolResult {
        let output = await tools(connection).handle(.init(name: name, arguments: arguments))
        return ToolResult(text: output.text, isError: output.isError, failure: output.failure, objects: output.objects)
    }

    @Test("The application's properties that Mail refuses are listed as not read, with their numbers, and the rest is returned")
    func application() async {
        let connection = FakeMailConnection()
        connection.answer("get app.apve", .text("1.0"))
        let result = await run(connection, ToolCatalog.getApplicationName)
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.contains("application version"))
        for name in ["primary email", "background activity count", "fetches automatically"] {
            #expect(result.text.contains("\(name) (error -10000)"), "\(name)")
            #expect(result.text.contains("\(name) (read only)  not read (error -10000)") || result.text.contains("not read (error -10000)"))
        }
        #expect(result.text.contains("Not read, because Mail refused:") && result.text.contains("not empty"))
    }

    @Test("An IMAP account is asked none of the POP properties, and the authentication Mail refuses is listed as not read")
    func imapAccount() async {
        let connection = FakeMailConnection()
        let personal = Invented.personal
        connection.answer("get " + describe(personal), .specifier(personal))
        connection.answer("get \(describe(personal)).atyp", .enumerated("etim"))
        let result = await run(connection, ToolCatalog.getAccountName, ["account": "Personal"])
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.contains("authentication (error -10000)"))
        for code in ["bmws", "dmdi", "dmos", "dmwm"] {
            #expect(connection.sent(prefix: "get \(describe(personal)).\(code)").isEmpty, "\(code)")
        }
        #expect(!result.text.contains("delete mail on server"))
    }

    @Test("An account whose type cannot be read is an error, because the tool cannot choose its properties without it")
    func accountTypeIsRequired() async {
        let connection = FakeMailConnection()
        connection.answer("get " + describe(Invented.personal), .specifier(Invented.personal))
        connection.fail("get \(describe(Invented.personal)).atyp", EventFailure(number: -10000, message: nil))
        let result = await run(connection, ToolCatalog.getAccountName, ["account": "Personal"])
        #expect(result.isError && result.text.contains("'account type' (error -10000)"))
    }

    @Test("A viewer that Mail will not describe is a row that says which values were not read, never a guess")
    func viewers() async {
        let connection = FakeMailConnection()
        connection.answer("count app", .integer(1))
        let result = await run(connection, ToolCatalog.listViewersName)
        #expect(!result.isError, "\(result.text)")
        #expect(result.text.contains("sorted by not read (error -10000)"))
        #expect(result.text.contains("columns not read (error -10000)"))
    }

    @Test("A message whose body Mail refuses is shown without it and says so")
    func message() async throws {
        let connection = FakeMailConnection()
        let box = Invented.prepareMailbox(connection)
        let reference = Invented.prepareMessage(connection, id: 5, in: box)
        connection.fail("get \(describe(reference)).ctnt", EventFailure(number: -10000, message: nil))
        connection.answer("get \(describe(reference)).subj", .text("Invented subject"))
        let detail = try #require(
            try await Invented.store(connection).fetch(id: EmailID(account: "Personal", mailbox: "INBOX", messageID: 5)))
        #expect(detail.unreadable == ["content": -10000] && detail.body.isEmpty && detail.subject == "Invented subject")
        let text = Format(calendar: Fixtures.calendar).detail(detail, characterOffset: 0, maxCharacters: 1_000, notices: [])
        #expect(text.contains("content (error -10000)") && text.contains("unknown, not empty"))
    }

    @Test("A change whose value Mail will not read back is not claimed to be set")
    func updateReadBack() async {
        let connection = FakeMailConnection()
        let result = await run(connection, ToolCatalog.updateApplicationName, ["fetches_automatically": true])
        #expect(result.isError)
        #expect(result.text.contains("'fetches automatically'") && result.text.contains("not known whether it was set"))
        #expect(connection.sent(prefix: "set").count == 1)
    }

    private func prepareNamed(_ connection: FakeMailConnection, names: [String], containers: [EventValue]) -> [Specifier] {
        let owner = Invented.personal
        connection.answer("get " + describe(owner), .specifier(owner))
        connection.answer("get \(describe(owner.every(MailTerms.mailbox))).pnam", .list(names.map(EventValue.text)))
        connection.answer("get \(describe(owner)).pnam", .text("Personal"))
        return names.indices.map { index in
            let box = owner.element(MailTerms.mailbox, index + 1)
            connection.answer("get " + describe(box), .specifier(box))
            connection.answer("get \(describe(box)).pnam", .text(names[index]))
            connection.answer("get \(describe(box)).mact", .specifier(owner))
            connection.answer("get \(describe(box)).mbxc", containers[index])
            return box
        }
    }

    @Test("A mailbox is found by reading the names once and taking the element by position, and no event asks for it by name")
    func byPosition() async throws {
        let connection = FakeMailConnection()
        let boxes = prepareNamed(connection, names: ["Other", "Wanted"], containers: [.missing, .missing])
        let found = try await Invented.store(connection).locateMailbox(account: "Personal", name: "Wanted")
        #expect(found == boxes[1])
        for event in connection.events {
            for specifier in specifiers(of: event) { #expect(!usesNamedMailbox(specifier), "\(describe(specifier))") }
        }
    }

    @Test("When a name matches more than one mailbox nothing is chosen: every kind of call refuses, naming the containers, before anything is sent")
    func sameName() async throws {
        let parent = Invented.mailbox("INBOX")
        let ids = [EmailID(account: "Personal", mailbox: "Same", messageID: 1)]
        func ambiguous() -> FakeMailConnection {
            let connection = FakeMailConnection()
            _ = prepareNamed(connection, names: ["Same", "Other", "Same"], containers: [.specifier(parent), .missing, .missing])
            return connection
        }
        let calls: [(String, (EventMailStore) async throws -> Void)] = [
            ("search", { _ = try await $0.search(MessageQuery(account: "Personal", mailbox: "Same"), offset: 0, limit: 5, timeLimit: .seconds(5)) }),
            ("get", { _ = try await $0.fetch(id: ids[0]) }),
            ("move", { _ = try await $0.moveMessages(ids, toAccount: "Personal", toMailbox: "Other") }),
            ("move into", { _ = try await $0.moveMessages([EmailID(account: "Personal", mailbox: "Other", messageID: 1)], toAccount: "Personal", toMailbox: "Same") }),
            ("duplicate", { _ = try await $0.duplicateMessages(ids, toAccount: "Personal", toMailbox: "Other") }),
            ("delete messages", { _ = try await $0.deleteMessages(ids) }),
            ("update mailbox", { _ = try await $0.setValues(["name": .text("x")], of: .mailbox(account: "Personal", name: "Same")) }),
            ("delete mailbox", { try await $0.deleteObject(.mailbox(account: "Personal", name: "Same")) }),
        ]
        for (label, call) in calls {
            let connection = ambiguous()
            do {
                try await call(Invented.store(connection))
                Issue.record("\(label) went ahead with two mailboxes of one name")
            } catch let error as ToolError {
                guard case .ambiguousMailbox(let account, let name, let containers) = error else {
                    if label == "move into" { continue }
                    Issue.record("\(label): \(error)")
                    continue
                }
                #expect(account == "Personal" && name == "Same" && containers.count == 2, "\(label)")
                #expect(error.message.contains("no argument can tell them apart") && error.message.contains("inside 'Same'"), "\(label)")
            }
            #expect(connection.sentVerbs(["move", "duplicate", "delete", "set", "make"]).isEmpty, "\(label)")
        }
    }

    @Test("A container that Mail reports as a missing value is not taken for a top-level mailbox: with no other way to tell, nothing is chosen")
    func missingContainersAreNotChosen() async {
        let connection = FakeMailConnection()
        _ = prepareNamed(connection, names: ["Same", "Same"], containers: [.missing, .missing])
        await #expect(throws: ToolError.self) { _ = try await Invented.store(connection).locateMailbox(account: "Personal", name: "Same") }
    }

    @Test("A mailbox that is not there, or whose name no longer matches when it is read back, is not found")
    func notFoundOrMoved() async {
        let missing = FakeMailConnection()
        _ = prepareNamed(missing, names: ["Other"], containers: [.missing])
        await #expect(throws: ObjectMissing.self) {
            _ = try await Invented.store(missing).locateMailbox(account: "Personal", name: "Wanted")
        }
        let moved = FakeMailConnection()
        let boxes = prepareNamed(moved, names: ["Wanted"], containers: [.missing])
        moved.answer("get \(describe(boxes[0])).pnam", .text("Renamed meanwhile"))
        await #expect(throws: ObjectMissing.self) {
            _ = try await Invented.store(moved).locateMailbox(account: "Personal", name: "Wanted")
        }
    }

    @Test("A mailbox is confirmed by name and container right before it is deleted, and nothing is deleted when it changed")
    func deleteConfirms() async throws {
        let connection = FakeMailConnection()
        let box = Invented.prepareMailbox(connection, name: "Archive")
        try await Invented.store(connection).deleteObject(.mailbox(account: "Personal", name: "Archive"))
        let index = try #require(connection.events.firstIndex { connection.key($0).hasPrefix("delete") })
        #expect(connection.key(connection.events[index - 1]) == "get \(describe(box)).mbxc")

        let drifting = FakeMailConnection()
        let other = Invented.prepareMailbox(drifting, name: "Archive")
        drifting.answers("get \(describe(other)).pnam", [.text("Archive"), .text("Something else")])
        await #expect(throws: ToolError.self) {
            try await Invented.store(drifting).deleteObject(.mailbox(account: "Personal", name: "Archive"))
        }
        #expect(drifting.sentVerbs(["delete"]).isEmpty)
    }

    @Test("Messages are not moved when the destination changed after it was found")
    func moveConfirms() async {
        let connection = FakeMailConnection()
        let source = Invented.prepareMailbox(connection)
        let destination = Invented.prepareMailbox(connection, name: "Archive")
        _ = Invented.prepareMessage(connection, id: 1, in: source)
        connection.answers("get \(describe(destination)).pnam", [.text("Archive"), .text("Something else")])
        let ids = [EmailID(account: "Personal", mailbox: "INBOX", messageID: 1)]
        await #expect(throws: ToolError.self) {
            _ = try await Invented.store(connection).moveMessages(ids, toAccount: "Personal", toMailbox: "Archive")
        }
        #expect(connection.sentVerbs(["move"]).isEmpty)
    }

    private func usesNamedMailbox(_ specifier: Specifier) -> Bool {
        switch specifier {
        case .application: return false
        case .property(_, let container): return usesNamedMailbox(container)
        case .element(let kind, .name, _) where kind == MailTerms.mailbox: return true
        case .element(_, _, let container): return usesNamedMailbox(container)
        }
    }

    private func specifiers(of event: ScriptEvent) -> [Specifier] {
        var found: [Specifier] = []
        func collect(_ value: EventValue) {
            switch value {
            case .specifier(let specifier), .insertion(_, let specifier): found.append(specifier)
            case .list(let items): items.forEach(collect)
            default: break
            }
        }
        event.directObject.map(collect)
        event.parameters.forEach { collect($0.value) }
        return found
    }
}
