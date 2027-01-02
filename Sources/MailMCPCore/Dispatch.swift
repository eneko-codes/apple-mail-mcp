import Foundation
import Synchronization

public struct ToolReply: Sendable {
    public var text: String
    public var objects: [TouchedObject]
    public var count: Int?

    public init(_ text: String, objects: [TouchedObject], count: Int? = nil) {
        self.text = text
        self.objects = objects
        self.count = count
    }
}

final class Subject: Sendable {
    private let held = Mutex<[TouchedObject]>([])
    var objects: [TouchedObject] { held.withLock { $0 } }
    func set(_ objects: [TouchedObject]) { held.withLock { $0 = objects } }
}

public struct MailTools: ToolHandler {
    @TaskLocal static var subject: Subject?

    let store: any MailStore
    private let calendar: Calendar
    let format: Format
    private let timeout: Duration
    let files: MailFiles

    public init(
        store: any MailStore, calendar: Calendar = .current,
        timeout: Duration = Configuration.callTimeLimit, folders: ChosenFolders = .shared
    ) {
        self.store = store
        self.calendar = calendar
        self.format = Format(calendar: calendar)
        self.timeout = timeout
        self.files = MailFiles(folders: folders)
    }

    func concerning(_ objects: [TouchedObject]) {
        Self.subject?.set(objects)
    }

    func requireName(_ expected: String, is present: String, kind: String, field: String = "expected_name") throws {
        guard Names.same(expected, present) else {
            throw ToolError.nameMismatch(kind: kind, expected: expected, present: present, field: field)
        }
    }

    func requireConfirmation(_ arguments: Arguments, tool: String) throws {
        guard try arguments.bool("confirm") else { throw ToolError.confirmationRequired(tool: tool) }
    }

    func listed(_ names: [String]) -> String {
        let shown = names.prefix(Configuration.receiptNames).map { ToolStandard.echo(Format.oneLine($0)) }
        let rest = names.count - shown.count
        return shown.joined(separator: "; ") + (rest > 0 ? "; and \(rest) more" : "")
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let subject = Subject()
        let trail = FinderAlias.Trail()
        let outcome = await Self.$subject.withValue(subject) {
            await FinderAlias.$trail.withValue(trail) {
                await ToolStandard.$noticesAddedLater.withValue({ trail.notices }) {
                    await Deadline.run(within: timeout) {
                        do {
                            return Result<ToolReply, any Error>.success(try await run(parameters))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
            }
        }
        switch outcome {
        case .success(let reply)?:
            return ToolOutput(text: ToolStandard.withNotices(trail.notices, reply.text), objects: reply.objects, count: reply.count)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started, objects: subject.objects, notices: trail.notices)
        case nil:
            let readOnly =
                ToolCatalog.all().first { $0.name == parameters.name }?.annotations.readOnlyHint ?? true
            return failure(
                ToolError.timedOut(
                    tool: parameters.name, readOnly: readOnly, seconds: Int(timeout.components.seconds)),
                tool: parameters.name, since: started, objects: subject.objects, notices: trail.notices)
        }
    }

    private func failure(
        _ error: any Error, tool: String, since started: ContinuousClock.Instant, objects: [TouchedObject], notices: [String]
    ) -> ToolOutput {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let known = error as? ToolError ?? .storeFailure(error.localizedDescription)
        return ToolOutput(failure: Diagnostics.kind(of: known), text: ToolStandard.withNotices(notices, known.message), objects: objects)
    }

    private func run(_ parameters: ToolCall) async throws -> ToolReply {
        let arguments = Arguments(parameters.arguments, calendar: calendar)

        guard let tool = ToolCatalog.all().first(where: { $0.name == parameters.name }) else {
            throw ToolError.unknownTool(parameters.name)
        }
        let taken = (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
        if let stray = (parameters.arguments ?? [:]).keys.sorted().first(where: { !taken.contains($0) }) {
            if let instead = ToolCatalog.redirectedArguments[tool.name]?[stray] {
                throw ToolError.argumentMoved(name: stray, tool: tool.name, instead: instead)
            }
            throw ToolError.unknownArgument(name: stray, tool: tool.name, taken: taken)
        }

        if taken.contains("confirm") { _ = try arguments.bool("confirm") }

        if tool.name == ToolCatalog.statusName {
            return ToolReply(format.status(store.availability(), binaryPath: Self.binaryPath, folders: files.folders), objects: [])
        }

        let state = store.availability()
        guard !state.blocksCalls else { throw ToolError.notAvailable(state) }

        switch tool.name {
        case ToolCatalog.getApplicationName: return try await getApplication(arguments)
        case ToolCatalog.updateApplicationName: return try await updateApplication(arguments)
        case ToolCatalog.accountsName: return try await accounts(arguments)
        case ToolCatalog.mailboxesName: return try await mailboxes(arguments)
        case ToolCatalog.searchName: return try await search(arguments)
        case ToolCatalog.getName: return try await get(arguments)
        case ToolCatalog.moveName: return try await move(arguments)
        case ToolCatalog.duplicateName: return try await duplicate(arguments)
        case ToolCatalog.deleteName: return try await delete(arguments)
        case ToolCatalog.listOutgoingName: return try await listOutgoing(arguments)
        case ToolCatalog.getOutgoingName: return try await getOutgoing(arguments)
        case ToolCatalog.createOutgoingName: return try await createOutgoing(arguments)
        case ToolCatalog.updateOutgoingName: return try await updateOutgoing(arguments)
        case ToolCatalog.replyName: return try await compose(arguments, command: nil)
        case ToolCatalog.forwardName: return try await compose(arguments, command: .forward)
        case ToolCatalog.redirectName: return try await compose(arguments, command: .redirect)
        case ToolCatalog.sendName: return try await send(arguments)
        case ToolCatalog.checkName: return try await check(arguments)
        case ToolCatalog.synchronizeName: return try await synchronize(arguments)
        case ToolCatalog.importName: return try await importMailbox(arguments)
        case ToolCatalog.mailtoName: return try await mailto(arguments)
        case ToolCatalog.getAccountName: return try await getAccount(arguments)
        case ToolCatalog.updateAccountName: return try await updateAccount(arguments)
        case ToolCatalog.listSMTPServersName: return try await listSMTPServers(arguments)
        case ToolCatalog.createMailboxName: return try await createMailbox(arguments)
        case ToolCatalog.renameMailboxName: return try await renameMailbox(arguments)
        case ToolCatalog.renameAccountName: return try await renameAccount(arguments)
        case ToolCatalog.junkName: return try await junk(arguments)
        case ToolCatalog.deleteMailboxName: return try await deleteMailbox(arguments)
        case ToolCatalog.updateMessageName: return try await updateMessage(arguments)
        case ToolCatalog.getMessageSourceName: return try await getMessageSource(arguments)
        case ToolCatalog.listAttachmentsName: return try await listAttachments(arguments)
        case ToolCatalog.saveAttachmentName: return try await saveAttachment(arguments)
        case ToolCatalog.listSelectedName: return try await listSelected(arguments)
        case ToolCatalog.listRulesName: return try await listRules(arguments)
        case ToolCatalog.getRuleName: return try await getRule(arguments)
        case ToolCatalog.createRuleName: return try await createRule(arguments)
        case ToolCatalog.updateRuleName: return try await updateRule(arguments)
        case ToolCatalog.deleteRuleName: return try await deleteRule(arguments)
        case ToolCatalog.deleteRuleConditionName: return try await deleteRuleCondition(arguments)
        case ToolCatalog.listSignaturesName: return try await listSignatures(arguments)
        case ToolCatalog.getSignatureName: return try await getSignature(arguments)
        case ToolCatalog.createSignatureName: return try await createSignature(arguments)
        case ToolCatalog.updateSignatureName: return try await updateSignature(arguments)
        case ToolCatalog.deleteSignatureName: return try await deleteSignature(arguments)
        case ToolCatalog.listViewersName: return try await listViewers(arguments)
        case ToolCatalog.updateViewerName: return try await updateViewer(arguments)
        default: throw ToolError.unknownTool(tool.name)
        }
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }

    func endOf(_ unit: Calendar.Component, startingAt start: Date) -> Date {
        let next = calendar.date(byAdding: unit, value: 1, to: start) ?? start
        return next.addingTimeInterval(-0.001)
    }
}
