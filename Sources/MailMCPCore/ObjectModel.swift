import Foundation

public enum Enumeration: Sendable, Equatable {
    case highlightColor, messageFormat, quotingColor, viewerColumn, authentication, accountType
    case messageCaching, ruleQualifier, ruleType

    public var cases: [(name: String, code: String)] {
        switch self {
        case .highlightColor:
            return [
                ("blue", "ccbl"), ("gray", "ccgy"), ("green", "ccgr"), ("none", "ccno"), ("orange", "ccor"),
                ("other", "ccot"), ("purple", "ccpu"), ("red", "ccre"), ("yellow", "ccye"),
            ]
        case .messageFormat:
            return [("plain format", "dmpt"), ("rich format", "dmrt")]
        case .quotingColor:
            return [
                ("blue", "ccbl"), ("green", "ccgr"), ("orange", "ccor"), ("other", "ccot"), ("purple", "ccpu"),
                ("red", "ccre"), ("yellow", "ccye"),
            ]
        case .viewerColumn:
            return [
                ("attachments column", "ecat"), ("message color", "eccl"), ("date received column", "ecdr"),
                ("date sent column", "ecds"), ("flags column", "ecfl"), ("from column", "ecfr"),
                ("mailbox column", "ecmb"), ("message status column", "ecms"), ("number column", "ecnm"),
                ("size column", "ecsz"), ("subject column", "ecsu"), ("to column", "ecto"),
                ("date last saved column", "ecls"),
            ]
        case .authentication:
            return [
                ("password", "axct"), ("apop", "aapo"), ("kerberos 5", "axk5"), ("ntlm", "axnt"), ("md5", "axmd"),
                ("external", "aext"), ("Apple token", "atok"), ("none", "ccno"),
            ]
        case .accountType:
            return [("pop", "etpo"), ("smtp", "etsm"), ("imap", "etim"), ("iCloud", "etit")]
        case .messageCaching:
            return [
                ("all messages but omit attachments", "x9bo"), ("all messages and their attachments", "x9al"),
            ]
        case .ruleQualifier:
            return [
                ("begins with value", "rqbw"), ("does contain value", "rqco"), ("does not contain value", "rqdn"),
                ("ends with value", "rqew"), ("equal to value", "rqie"), ("less than value", "rqlt"),
                ("greater than value", "rqgt"), ("none", "rqno"),
            ]
        case .ruleType:
            return [
                ("account", "tacc"), ("any recipient", "tanr"), ("cc header", "tccc"),
                ("matches every message", "tevm"), ("from header", "tfro"), ("header key", "thdk"),
                ("message content", "tmec"), ("message is junk mail", "tmij"),
                ("sender is in my contacts", "tsii"), ("sender is in my previous recipients", "tsah"),
                ("sender is member of group", "tsim"), ("sender is not in my contacts", "tsin"),
                ("sender is not in my previous recipients", "tnah"),
                ("sender is not member of group", "tsig"), ("subject header", "tsub"), ("to header", "ttoo"),
                ("to or cc header", "ttoc"), ("attachment type", "tatt"),
            ]
        }
    }

    public var names: [String] { cases.map(\.name) }

    public func code(of name: String) -> String? { cases.first { $0.name == name }?.code }

    public func name(of code: String) -> String { cases.first { $0.code == code }?.name ?? code }
}

public enum PropertyValue: Sendable, Equatable {
    case boolean(Bool)
    case integer(Int)
    case real(Double)
    case text(String)
    case textList([String])
    case choice(String)
    case choices([String])
    case mailbox(account: String, name: String)
    case named(String)
    case path(String)
    case missing
    case unread(Int)

    public var shown: String {
        switch self {
        case .boolean(let flag): return flag ? "yes" : "no"
        case .integer(let number): return String(number)
        case .real(let number): return number.formatted(.number.grouping(.never))
        case .text(let text), .choice(let text), .named(let text), .path(let text): return text
        case .textList(let items), .choices(let items): return items.joined(separator: ", ")
        case .mailbox(let account, let name): return "\(account) / \(name)"
        case .missing: return "(none)"
        case .unread(let number): return "not read (error \(number))"
        }
    }
}

public struct PropertySpec: Sendable, Equatable {

    public enum Kind: Sendable, Equatable {
        case boolean, integer, real, text, textList, file
        case choice(Enumeration)
        case choices(Enumeration)
        case mailbox
        case named(String)
    }

    public let name: String
    public let code: String
    public let kind: Kind
    public let writable: Bool
    public let range: ClosedRange<Int>?

    public var integerRange: ClosedRange<Int> { range ?? Configuration.integerPropertyRange }

    public var argument: String { name.replacingOccurrences(of: " ", with: "_") }

    init(_ name: String, _ code: String, _ kind: Kind, writable: Bool = true, range: ClosedRange<Int>? = nil) {
        self.range = range
        self.name = name
        self.code = code
        self.kind = kind
        self.writable = writable
    }

    public var referenceKind: String? {
        switch kind {
        case .mailbox: return "mailbox"
        case .named(let kind): return kind
        default: return nil
        }
    }

    public static func referenceKinds(of specs: [PropertySpec]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: specs.compactMap { spec in spec.referenceKind.map { (spec.code, $0) } })
    }

    public static func writable(_ specs: [PropertySpec]) -> [PropertySpec] { specs.filter(\.writable) }
}

public enum MailObject: Sendable, Hashable {
    case application
    case account(String)
    case smtpServer(String)
    case mailbox(account: String, name: String)
    case message(EmailID)
    case rule(String)
    case ruleCondition(rule: String, index: Int)
    case signature(String)
    case messageViewer(Int)
    case attachment(message: EmailID, id: String)
    case outgoingMessage(Int)
}

public enum Properties {

    public static let application: [PropertySpec] = [
        .init("application version", "apve", .text, writable: false),
        .init("primary email", "ueml", .text, writable: false),
        .init("background activity count", "bthc", .integer, writable: false),
        .init("fetches automatically", "saft", .boolean),
        .init("fetch interval", "affq", .integer),
        .init("always bcc myself", "abcm", .boolean),
        .init("always cc myself", "accm", .boolean),
        .init("expand group addresses", "exga", .boolean),
        .init("check spelling while typing", "chsp", .boolean),
        .init("choose signature when composing", "cswc", .boolean),
        .init("selected signature", "sesi", .text),
        .init("default message format", "demf", .choice(.messageFormat)),
        .init("quote original message", "inom", .boolean),
        .init("include all original message text", "iaoo", .boolean),
        .init("same reply format", "risf", .boolean),
        .init("color quoted text", "mcct", .boolean),
        .init("level one quoting color", "loqc", .choice(.quotingColor)),
        .init("level two quoting color", "lwqc", .choice(.quotingColor)),
        .init("level three quoting color", "lhqc", .choice(.quotingColor)),
        .init("download html attachments", "dhta", .boolean),
        .init("highlight selected conversation", "shht", .boolean),
        .init("message font", "mmfn", .text),
        .init("message font size", "mmfs", .real),
        .init("message list font", "mmlf", .text),
        .init("message list font size", "mlfs", .real),
        .init("use fixed width font", "ufwf", .boolean),
        .init("fixed width font", "mptf", .text),
        .init("fixed width font size", "ptfs", .real),
        .init("new mail sound", "mnms", .text),
        .init("should play other mail sounds", "poms", .boolean),
        .init("inbox", "inmb", .mailbox, writable: false),
        .init("drafts mailbox", "drmb", .mailbox, writable: false),
        .init("sent mailbox", "stmb", .mailbox, writable: false),
        .init("outbox", "oumb", .mailbox, writable: false),
        .init("junk mailbox", "jkmb", .mailbox, writable: false),
        .init("trash mailbox", "trmb", .mailbox, writable: false),
    ]

    public static let accountCommon: [PropertySpec] = [
        .init("name", "pnam", .text),
        .init("id", "ID  ", .text, writable: false),
        .init("account type", "atyp", .choice(.accountType), writable: false),
        .init("enabled", "isac", .boolean),
        .init("full name", "flln", .text),
        .init("email addresses", "emad", .textList, writable: false),
        .init("user name", "unme", .text),
        .init("server name", "host", .text),
        .init("port", "port", .integer, range: 1...65535),
        .init("uses ssl", "usss", .boolean),
        .init("authentication", "paus", .choice(.authentication)),
        .init("delivery account", "dact", .named("smtp")),
        .init("move deleted messages to trash", "smdm", .boolean),
        .init("empty trash frequency", "etrf", .integer),
        .init("empty trash on quit", "etoq", .boolean),
        .init("empty junk messages frequency", "ejmf", .integer),
        .init("empty junk messages on quit", "ejmo", .boolean),
        .init("account directory", "path", .file, writable: false),
    ]

    public static let imapAccount: [PropertySpec] = [
        .init("compact mailboxes when closing", "cwcm", .boolean),
        .init("message caching", "msgc", .choice(.messageCaching)),
        .init("store drafts on server", "sdos", .boolean),
        .init("store junk mail on server", "sjos", .boolean),
        .init("store sent messages on server", "ssos", .boolean),
        .init("store deleted messages on server", "stos", .boolean),
    ]

    public static let popAccount: [PropertySpec] = [
        .init("big message warning size", "bmws", .integer),
        .init("delayed message deletion interval", "dmdi", .integer),
        .init("delete mail on server", "dmos", .boolean),
        .init("delete messages when moved from inbox", "dmwm", .boolean),
    ]

    public static func account(ofType type: String?) -> [PropertySpec] {
        switch type {
        case "imap", "iCloud": return accountCommon + imapAccount
        case "pop": return accountCommon + popAccount
        default: return accountCommon
        }
    }

    public static let everyAccountProperty = accountCommon + imapAccount + popAccount

    public static let accountSettings = everyAccountProperty.filter { $0.name != "name" }

    public static let smtpServer: [PropertySpec] = [
        .init("name", "pnam", .text, writable: false),
        .init("account type", "atyp", .choice(.accountType), writable: false),
        .init("enabled", "isac", .boolean),
        .init("user name", "unme", .text),
        .init("server name", "host", .text),
        .init("port", "port", .integer, range: 1...65535),
        .init("uses ssl", "usss", .boolean),
        .init("authentication", "paus", .choice(.authentication)),
    ]

    public static let mailbox: [PropertySpec] = [
        .init("name", "pnam", .text),
        .init("unread count", "mbuc", .integer, writable: false),
        .init("account", "mact", .named("account"), writable: false),
        .init("container", "mbxc", .mailbox, writable: false),
    ]

    public static let messageState: [PropertySpec] = [
        .init("read status", "isrd", .boolean),
        .init("flagged status", "isfl", .boolean),
        .init("flag index", "fidx", .integer),
        .init("junk mail status", "isjk", .boolean),
        .init("background color", "mcol", .choice(.highlightColor)),
    ]

    public static let messageSettings = messageState.filter { $0.name != "junk mail status" }

    public static let messageFacts: [PropertySpec] = [
        .init("mailbox", "mbxp", .mailbox, writable: false),
        .init("message size", "msze", .integer, writable: false),
        .init("deleted status", "isdl", .boolean, writable: false),
        .init("was replied to", "isrp", .boolean, writable: false),
        .init("was forwarded", "isfw", .boolean, writable: false),
        .init("was redirected", "isrc", .boolean, writable: false),
    ] + messageState

    public static let messageSource = PropertySpec("source", "raso", .text, writable: false)
    public static let messageHeaders = PropertySpec("all headers", "alhe", .text, writable: false)

    public static let attachment: [PropertySpec] = [
        .init("id", "ID  ", .text, writable: false),
        .init("name", "pnam", .text, writable: false),
        .init("MIME type", "attp", .text, writable: false),
        .init("file size", "atsz", .integer, writable: false),
        .init("downloaded", "atdn", .boolean, writable: false),
    ]

    public static let rule: [PropertySpec] = [
        .init("name", "pnam", .text),
        .init("enabled", "isac", .boolean),
        .init("all conditions must be met", "racm", .boolean),
        .init("stop evaluating rules", "rser", .boolean),
        .init("color message", "rcme", .choice(.highlightColor)),
        .init("highlight text using color", "htuc", .boolean),
        .init("delete message", "rdme", .boolean),
        .init("mark read", "rmre", .boolean),
        .init("mark flagged", "rmfl", .boolean),
        .init("mark flag index", "rfcl", .integer),
        .init("should move message", "rstm", .boolean),
        .init("move message", "rtme", .mailbox),
        .init("should copy message", "rscm", .boolean),
        .init("copy message", "rcmb", .mailbox),
        .init("forward message", "rfad", .text),
        .init("forward text", "rfte", .text),
        .init("redirect message", "rrad", .text),
        .init("reply text", "rrte", .text),
        .init("play sound", "rpso", .text),
        .init("run script", "rras", .file, writable: false),
    ]

    public static let ruleCondition: [PropertySpec] = [
        .init("rule type", "rtyp", .choice(.ruleType)),
        .init("qualifier", "rqua", .choice(.ruleQualifier)),
        .init("header", "rhed", .text),
        .init("expression", "rexp", .text),
    ]

    public static let signature: [PropertySpec] = [
        .init("name", "pnam", .text),
        .init("content", "ctnt", .text),
    ]

    public static let messageViewer: [PropertySpec] = [
        .init("id", "ID  ", .integer, writable: false),
        .init("sort column", "mvsc", .choice(.viewerColumn)),
        .init("sorted ascending", "mvsr", .boolean),
        .init("mailbox list visible", "mlsh", .boolean),
        .init("preview pane is visible", "mvpv", .boolean),
        .init("visible columns", "mvvc", .choices(.viewerColumn)),
    ]

    public static let outgoingSignature = PropertySpec("message signature", "tnrg", .named("signature"))
}

extension Optional where Wrapped == PropertyValue {

    func flag(_ yes: String, _ no: String) -> String {
        switch self {
        case .boolean(true)?: return yes
        case .unread?: return self?.shown ?? ""
        default: return no
        }
    }
}

extension Dictionary where Key == String, Value == PropertyValue {

    func required(_ name: String) throws -> PropertyValue {
        guard let value = self[name] else { throw ToolError.missingArgument(name) }
        if case .unread(let number) = value { throw ToolError.readFailed(property: name, number: number, detail: nil) }
        return value
    }

    var unreadProperties: [(name: String, number: Int)] {
        compactMap { entry in
            if case .unread(let number) = entry.value { return (entry.key, number) }
            return nil
        }.sorted { $0.name < $1.name }
    }
}
