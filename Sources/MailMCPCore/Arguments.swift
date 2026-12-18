import Foundation

public final class Arguments {
    private let values: [String: Value]
    private let calendar: Calendar

    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?, calendar: Calendar) {
        self.values = values ?? [:]
        self.calendar = calendar
    }

    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    public func isGiven(_ name: String) -> Bool { given(name) != nil }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func optionalText(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        return text
    }

    public func requiredString(_ name: String) throws -> String {
        guard given(name) != nil else { throw ToolError.missingArgument(name) }
        guard let text = try optionalString(name) else {
            throw ToolError.badArgument(name: name, reason: "it is empty")
        }
        return text
    }

    public func bool(_ name: String) throws -> Bool {
        guard let raw = given(name) else { return false }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    public func optionalBool(_ name: String) throws -> Bool? {
        guard let raw = given(name) else { return nil }
        guard let flag = raw.boolValue else {
            throw ToolError.badArgument(name: name, reason: "true or false was expected")
        }
        return flag
    }

    public func stringArray(_ name: String) throws -> [String] {
        guard let raw = given(name) else { return [] }
        let entries = raw.stringValue.map { [Value.string($0)] } ?? raw.arrayValue
        guard let entries else {
            throw ToolError.badArgument(name: name, reason: "a list of text was expected")
        }
        return try entries.compactMap { entry -> String? in
            guard let text = entry.stringValue else {
                throw ToolError.badArgument(name: name, reason: "a list of text was expected")
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let raw = given(name) else { return fallback }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: Configuration.offsetRange)
        )
    }

    public func window() throws -> (characterOffset: Int, maxCharacters: Int) {
        (
            try int("character_offset", default: 0, in: Configuration.characterOffsetRange),
            try int(
                "max_characters", default: Configuration.defaultMaxCharacters,
                in: Configuration.maxCharactersRange)
        )
    }

    static let dateForms = "2026-08-12, 2026-08-12T09:00 or 2026-08-12T09:00:00+02:00"

    public func optionalDate(_ name: String) throws -> (date: Date, precision: Calendar.Component)? {
        guard let raw = try optionalString(name) else { return nil }
        let refused = ToolError.badDate(argument: name, value: raw)

        let pieces = raw.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)
        let day = pieces[0].split(separator: "-", omittingEmptySubsequences: false)
        guard day.count == 3, day[0].count == 4, day[1].count == 2, day[2].count == 2,
            let year = Self.digits(day[0]), let month = Self.digits(day[1]),
            let dayOfMonth = Self.digits(day[2])
        else { throw refused }
        var components = DateComponents(year: year, month: month, day: dayOfMonth)

        var precision = Calendar.Component.day
        var zone = calendar.timeZone
        if pieces.count == 2 {
            precision = .minute
            var time = pieces[1]
            if let offset = Self.zoneOffset(&time) {
                guard let fixed = TimeZone(secondsFromGMT: offset) else { throw refused }
                zone = fixed
            }
            let clock = time.split(separator: ":", omittingEmptySubsequences: false)
            guard (2...3).contains(clock.count), clock.allSatisfy({ $0.count == 2 }),
                let hour = Self.digits(clock[0]), let minute = Self.digits(clock[1])
            else { throw refused }
            components.hour = hour
            components.minute = minute
            if clock.count == 3 {
                guard let second = Self.digits(clock[2]) else { throw refused }
                components.second = second
                precision = .second
            }
        }

        var local = calendar
        local.timeZone = zone
        guard let date = local.date(from: components) else { throw refused }
        let back = local.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard back.year == year, back.month == month, back.day == dayOfMonth,
            back.hour == (components.hour ?? 0), back.minute == (components.minute ?? 0),
            back.second == (components.second ?? 0)
        else { throw refused }
        return (date, precision)
    }

    private static func digits(_ text: Substring) -> Int? {
        text.allSatisfy { $0.isASCII && $0.isNumber } ? Int(text) : nil
    }

    private static func zoneOffset(_ time: inout Substring) -> Int? {
        if time.hasSuffix("Z") {
            time = time.dropLast()
            return 0
        }
        guard let sign = time.lastIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        let parts = time[time.index(after: sign)...].split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }),
            let hours = digits(parts[0]), let minutes = digits(parts[1]), hours <= 23, minutes <= 59
        else { return nil }
        let seconds = hours * 3600 + minutes * 60
        let offset = time[sign] == "-" ? -seconds : seconds
        time = time[..<sign]
        return offset
    }

    public static func bareAddress(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard let open = trimmed.lastIndex(of: "<"), let close = trimmed.lastIndex(of: ">"), open < close else {
            return trimmed
        }
        return String(trimmed[trimmed.index(after: open)..<close])
    }

    public static func isPlausibleAddress(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let candidate: String
        if let open = trimmed.lastIndex(of: "<"), let close = trimmed.lastIndex(of: ">"),
            open < close
        {
            candidate = String(trimmed[trimmed.index(after: open)..<close])
        } else {
            candidate = trimmed
        }
        let halves = candidate.split(separator: "@", omittingEmptySubsequences: false)
        guard halves.count == 2, !halves[0].isEmpty, halves[1].contains("."),
            !halves[1].hasPrefix("."), !halves[1].hasSuffix("."),
            !candidate.contains(" ")
        else { return false }
        return true
    }

    public func addresses(_ name: String, required: Bool) throws -> [String] {
        let list = try stringArray(name)
        if required && list.isEmpty { throw ToolError.noRecipients }
        for address in list where !Self.isPlausibleAddress(address) {
            throw ToolError.invalidAddress(address)
        }
        return list.map(Self.bareAddress)
    }

    public func real(_ name: String, in range: ClosedRange<Double>) throws -> Double? {
        guard let raw = given(name) else { return nil }
        guard let number = raw.doubleValue, number.isFinite else {
            throw ToolError.badArgument(name: name, reason: "a number was expected")
        }
        let used = Swift.min(Swift.max(number, range.lowerBound), range.upperBound)
        if used != number {
            notices.append(Notice.adjusted(argument: name, asked: number, range: range, used: used))
        }
        return used
    }

    public func optionalInt(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard given(name) != nil else { return nil }
        return try int(name, default: 0, in: range)
    }

    public func identifier(_ name: String) throws -> Int {
        guard let raw = given(name) else { throw ToolError.missingArgument(name) }
        let range = Configuration.outgoingIdentifierRange
        guard let number = raw.intValue, range.contains(number) else {
            throw ToolError.badArgument(
                name: name, reason: "a whole number from \(range.lowerBound) to \(range.upperBound) was expected")
        }
        return number
    }

    public func choice(_ name: String, from cases: [String]) throws -> String? {
        guard let text = try optionalString(name) else { return nil }
        guard cases.contains(text) else {
            throw ToolError.badArgument(name: name, reason: "one of \(cases.joined(separator: ", ")) was expected")
        }
        return text
    }

    public func messageBatch(requiringNames: Bool) throws -> [(id: EmailID, expected: String?)] {
        let raw = try stringArray("ids")
        guard !raw.isEmpty else { throw ToolError.missingArgument("ids") }
        guard raw.count <= Configuration.messageBatchLimit else {
            throw ToolError.tooManyIdentifiers(count: raw.count, limit: Configuration.messageBatchLimit)
        }
        let decoded = try raw.map { text -> EmailID in
            guard let id = EmailID.decode(text) else { throw ToolError.badIdentifier(text) }
            return id
        }
        let names = given("expected_names") == nil ? nil : try stringArray("expected_names")
        if requiringNames && names == nil { throw ToolError.missingArgument("expected_names") }
        if let names, names.count != raw.count { throw ToolError.expectedNamesCount(ids: raw.count, names: names.count) }
        var seen: Set<EmailID> = []
        return decoded.enumerated().compactMap { index, id in
            seen.insert(id).inserted ? (id, names?[index]) : nil
        }
    }

    public func optionalIdentifier(_ name: String, in range: ClosedRange<Int>) throws -> Int? {
        guard given(name) != nil else { return nil }
        return try boundedIdentifier(name, in: range)
    }

    public func boundedIdentifier(_ name: String, in range: ClosedRange<Int>) throws -> Int {
        guard let raw = given(name) else { throw ToolError.missingArgument(name) }
        guard let number = raw.intValue, range.contains(number) else {
            throw ToolError.badArgument(
                name: name, reason: "a whole number from \(range.lowerBound) to \(range.upperBound) was expected")
        }
        return number
    }

    public func objects(_ name: String, limit: Int, allowed: [String], required: [String]) throws -> [Arguments] {
        guard let raw = given(name) else { return [] }
        guard let items = raw.arrayValue else {
            throw ToolError.badArgument(name: name, reason: "a list of objects was expected")
        }
        guard items.count <= limit else {
            throw ToolError.badArgument(name: name, reason: "at most \(limit) entries are taken in one call")
        }
        return try items.map { item in
            guard let fields = item.objectValue else {
                throw ToolError.badArgument(name: name, reason: "a list of objects was expected")
            }
            if let stray = fields.keys.sorted().first(where: { !allowed.contains($0) }) {
                throw ToolError.badArgument(
                    name: name, reason: "'\(ToolStandard.echo(stray))' is not a key of an entry; it takes \(allowed.sorted().joined(separator: ", "))")
            }
            if let missing = required.first(where: { fields[$0] == nil || fields[$0]?.isNull == true }) {
                throw ToolError.badArgument(name: name, reason: "every entry needs '\(missing)'")
            }
            return Arguments(fields, calendar: calendar)
        }
    }

    public func mailboxReference(_ name: String) throws -> PropertyValue? {
        guard let raw = given(name) else { return nil }
        guard let fields = raw.objectValue, Set(fields.keys) == ["account", "mailbox"],
            let account = fields["account"]?.stringValue,
            let mailbox = fields["mailbox"]?.stringValue, !account.isEmpty, !mailbox.isEmpty
        else { throw ToolError.badArgument(name: name, reason: "an object with 'account' and 'mailbox' was expected") }
        return .mailbox(account: account, name: mailbox)
    }

    public func propertyValues(_ specs: [PropertySpec]) throws -> [String: PropertyValue] {
        var values: [String: PropertyValue] = [:]
        for spec in specs where spec.writable {
            let argument = spec.argument
            switch spec.kind {
            case .boolean:
                if let flag = try optionalBool(argument) { values[spec.name] = .boolean(flag) }
            case .integer:
                if let strict = spec.range {
                    if let number = try optionalIdentifier(argument, in: strict) { values[spec.name] = .integer(number) }
                } else if let number = try optionalInt(argument, in: spec.integerRange) {
                    values[spec.name] = .integer(number)
                }
            case .real:
                if let number = try real(argument, in: Configuration.fontSizeRange) { values[spec.name] = .real(number) }
            case .text:
                let text = spec.name == "name" ? try optionalString(argument) : try optionalText(argument)
                if let text { values[spec.name] = .text(text) }
            case .choice(let enumeration):
                if let name = try choice(argument, from: enumeration.names) { values[spec.name] = .choice(name) }
            case .choices(let enumeration):
                if given(argument) != nil {
                    let names = try stringArray(argument)
                    for name in names where !enumeration.names.contains(name) {
                        throw ToolError.badArgument(
                            name: argument, reason: "'\(ToolStandard.echo(name))' is not one of \(enumeration.names.joined(separator: ", "))")
                    }
                    values[spec.name] = .choices(names)
                }
            case .mailbox:
                if let reference = try mailboxReference(argument) { values[spec.name] = reference }
            case .named:
                if let name = try optionalString(argument) { values[spec.name] = .named(name) }
            case .textList, .file:
                break
            }
        }
        return values
    }

    public func messageID(_ name: String) throws -> EmailID {
        let raw = try requiredString(name)
        guard let id = EmailID.decode(raw) else { throw ToolError.badIdentifier(raw) }
        return id
    }
}
