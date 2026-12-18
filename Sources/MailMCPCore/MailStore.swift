import Foundation

public enum MailAvailability: Sendable, Equatable {
    case ready
    case notInstalled
    case notRunning
    case automationDenied
    case consentNotGranted

    public var blocksCalls: Bool {
        switch self {
        case .ready, .consentNotGranted: return false
        case .notInstalled, .notRunning, .automationDenied: return true
        }
    }
}

public protocol MailStore: Sendable {
    func availability() -> MailAvailability

    func values(of object: MailObject, _ specs: [PropertySpec]) async throws -> [String: PropertyValue]?

    func setValues(_ values: [String: PropertyValue], of object: MailObject) async throws -> [String: PropertyValue]?

    func list(_ kind: ObjectKind, in container: MailObject?, _ specs: [PropertySpec], offset: Int, limit: Int)
        async throws -> ObjectPage

    func createObject(_ kind: ObjectKind, properties: [String: PropertyValue], in container: MailObject?)
        async throws -> MailObject

    func deleteObject(_ object: MailObject) async throws

    func messages(of object: MailObject, property: String, offset: Int, limit: Int) async throws
        -> MessageListing

    func saveAttachment(_ object: MailObject, toPath path: String) async throws

    func saveOutgoingMessage(id: Int) async throws

    func attachmentCount(ofOutgoingMessage id: Int) async throws -> Int

    func addAttachments(paths: [String], toOutgoingMessage id: Int) async throws

    func accounts() async throws -> [AccountInfo]

    func mailboxes(account: String?) async throws -> [MailboxInfo]

    func search(_ query: MessageQuery, offset: Int, limit: Int, timeLimit: Duration) async throws -> MessagePage

    func fetch(id: EmailID) async throws -> MessageDetail?

    func summaries(of ids: [EmailID]) async throws -> [MessageSummary?]

    func moveMessages(_ ids: [EmailID], toAccount: String, toMailbox: String) async throws -> BatchOutcome

    func duplicateMessages(_ ids: [EmailID], toAccount: String, toMailbox: String) async throws -> BatchOutcome

    func deleteMessages(_ ids: [EmailID]) async throws -> BatchOutcome

    func outgoingMessages() async throws -> OutgoingListing

    func outgoingMessage(id: Int) async throws -> OutgoingMessage?

    func createOutgoingMessage(_ draft: OutgoingDraft) async throws -> OutgoingMessage

    func updateOutgoingMessage(id: Int, _ update: OutgoingUpdate) async throws -> OutgoingMessage?

    func compose(_ command: ComposeCommand, from id: EmailID, openingWindow: Bool) async throws -> OutgoingMessage?

    func send(outgoingMessageID: Int, expecting: SentReceipt) async throws -> SentReceipt?

    func checkForNewMail(account: String?) async throws

    func synchronize(account: String) async throws

    func importMailbox(path: String) async throws

    func openMailto(_ URL: String) async throws
}
