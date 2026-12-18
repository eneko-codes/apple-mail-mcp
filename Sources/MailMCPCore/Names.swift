import Foundation

enum Names {

    static func person(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.lastIndex(of: "<"), let close = trimmed.lastIndex(of: ">"), open < close else {
            return trimmed
        }
        let name = trimmed[..<open].trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"")))
        return name.isEmpty ? String(trimmed[trimmed.index(after: open)..<close]) : name
    }

    static func people(_ raw: [String]) -> String {
        raw.map(person).joined(separator: ", ")
    }

    static func same(_ expected: String, _ present: String) -> Bool {
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return trimmed(expected).caseInsensitiveCompare(trimmed(present)) == .orderedSame
    }

    static func mailbox(account: String, name: String) -> String {
        "\(account) / \(name)"
    }
}

extension Format {

    func messageName(subject: String, sender: String, received: Date) -> String {
        let shown = Self.clip(Self.oneLine(subject.isEmpty ? "(no subject)" : subject), to: Configuration.subjectWidth)
        return "\(shown) — \(Self.clip(Names.person(Self.oneLine(sender)), to: Configuration.senderWidth)), \(stamp(received))"
    }

    func messageName(_ summary: MessageSummary) -> String {
        messageName(subject: summary.subject, sender: summary.sender, received: summary.dateReceived)
    }

    func touched(_ summary: MessageSummary) -> TouchedObject {
        TouchedObject(name: messageName(summary), identifier: summary.id.encoded)
    }

    func touched(_ detail: MessageDetail) -> TouchedObject {
        TouchedObject(
            name: messageName(subject: detail.subject, sender: detail.sender, received: detail.dateReceived),
            identifier: detail.id.encoded)
    }

    static func outgoingName(_ message: OutgoingMessage) -> String {
        let subject = clip(oneLine(message.subject.isEmpty ? "(no subject)" : message.subject), to: Configuration.subjectWidth)
        let recipients = Names.people(message.to + message.cc + message.bcc)
        return recipients.isEmpty ? subject : "\(subject) → \(clip(oneLine(recipients), to: Configuration.recipientsWidth))"
    }

    static func touched(_ message: OutgoingMessage) -> TouchedObject {
        TouchedObject(name: outgoingName(message), identifier: String(message.id))
    }

    static func recipientNames(_ message: OutgoingMessage) -> String {
        Names.people(message.to + message.cc + message.bcc)
    }
}
