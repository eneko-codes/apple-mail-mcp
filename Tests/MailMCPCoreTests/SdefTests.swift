import Foundation
import Testing

@testable import MailMCPCore

@Suite("The dictionary of the installed Mail", .enabled(if: SdefModel.locate() != nil, "Mail is not installed here"))
struct SdefTests {

    private static let model: SdefModel? = {
        guard let url = SdefModel.locate() else { return nil }
        return try? SdefModel.load(url)
    }()

    private func dictionary() throws -> SdefModel {
        try #require(Self.model, "the scripting dictionary of Mail could not be read")
    }

    static func camelCase(_ name: String) -> String {
        let words = name.split(separator: " ").map(String.init)
        guard let first = words.first else { return name }
        return first.lowercased() + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    static let enumerationNames: [(Enumeration, String)] = [
        (.highlightColor, "HighlightColors"), (.messageFormat, "DefaultMessageFormat"),
        (.quotingColor, "QuotingColor"), (.viewerColumn, "ViewerColumns"), (.authentication, "Authentication"),
        (.accountType, "TypeOfAccount"), (.messageCaching, "MessageCachingPolicy"),
        (.ruleQualifier, "RuleQualifier"), (.ruleType, "RuleType"),
    ]

    static let writableInDictionaryButNotHere: Set = [
        "rule.run script", "message.mailbox", "message.deleted status", "account.email addresses",
    ]

    static let propertyGroups: [(owner: String, specs: [PropertySpec])] = [
        ("application", Properties.application),
        ("account", Properties.accountCommon),
        ("imap account", Properties.imapAccount),
        ("pop account", Properties.popAccount),
        ("smtp server", Properties.smtpServer),
        ("mailbox", Properties.mailbox),
        ("message", Properties.messageFacts + [Properties.messageSource, Properties.messageHeaders]),
        ("mail attachment", Properties.attachment),
        ("rule", Properties.rule),
        ("rule condition", Properties.ruleCondition),
        ("signature", Properties.signature),
        ("message viewer", Properties.messageViewer),
        ("outgoing message", [Properties.outgoingSignature]),
    ]

    @Test("Every class this server names has the four-character code the dictionary gives it")
    func classCodes() throws {
        let sdef = try dictionary()
        for (name, code) in MailTerms.classes {
            #expect(sdef.classes[name]?.code == code.description, "class \(name)")
        }
    }

    @Test("Every command is in the dictionary with its event class, event id and each parameter's code")
    func commands() throws {
        let sdef = try dictionary()
        for command in MailTerms.Commands.all {
            let code = command.eventClass.description + command.eventID.description
            if command.name == "get" || command.name == "set" {
                #expect(sdef.commands.allSatisfy { $0.name != command.name } && ["coregetd", "coresetd"].contains(code))
                continue
            }
            let found = try #require(sdef.commands.first { $0.name == command.name && $0.code == code }, "no command \(command.name) \(code)")
            for (name, parameterCode) in command.parameters {
                #expect(
                    found.parameters.contains { $0.name == name && $0.code == parameterCode.description },
                    "command \(command.name) parameter \(name)")
            }
        }
    }

    @Test("Every element this server reaches through a container is an element of that container")
    func elements() throws {
        let sdef = try dictionary()
        for (owner, element) in MailTerms.elementTerms {
            #expect(sdef.holdsElement(element, in: owner), "\(owner) has no element \(element)")
        }
    }

    private func kind(_ term: PropertyTerm, matches found: SdefProperty) -> Bool {
        switch term.kind {
        case .text: return found.types == ["text"] && !found.isList
        case .textList: return found.types == ["text"] && found.isList
        case .integer: return found.types == ["integer"] && !found.isList
        case .boolean: return found.types == ["boolean"] && !found.isList
        case .date: return found.types == ["date"] && !found.isList
        case .file: return found.types.contains("file") && !found.isList
        case .richText: return found.types == ["rich text"] && !found.isList
        case .reference(let name): return found.types == [name] && !found.isList
        case .referenceList(let name): return found.types == [name] && found.isList
        }
    }

    @Test("Every property the store reads or sets by code is on its class with the code, the type and the access of the dictionary")
    func propertyTerms() throws {
        let sdef = try dictionary()
        for term in MailTerms.propertyTerms {
            guard let found = sdef.property(term.name, of: term.owner) else {
                Issue.record("\(term.owner) has no property \(term.name)")
                continue
            }
            #expect(found.code == term.code.description, "\(term.owner).\(term.name): code")
            #expect(!found.readOnly == term.writable, "\(term.owner).\(term.name): writable")
            #expect(kind(term, matches: found), "\(term.owner).\(term.name): type \(found.types) list \(found.isList)")
            #expect(!found.hidden)
        }
        #expect(MailTerms.propertyTerms.count >= 30)
    }

    @Test("The properties that a tool reads through a four-character code are the ones of the dictionary")
    func selectionCodes() {
        #expect(MailTerms.applicationSelection.code.description == "slct" && MailTerms.viewerSelection.code.description == "smgs")
    }

    private func kindMatches(_ kind: PropertySpec.Kind, _ found: SdefProperty) -> Bool {
        let types = found.types
        switch kind {
        case .boolean: return types == ["boolean"] && !found.isList
        case .integer: return types == ["integer"] && !found.isList
        case .real: return types == ["real"] && !found.isList
        case .text: return types == ["text"] && !found.isList
        case .textList: return types == ["text"] && found.isList
        case .file: return types.contains("file") && !found.isList
        case .choice(let enumeration):
            return types == [Self.enumerationNames.first { $0.0 == enumeration }!.1] && !found.isList
        case .choices(let enumeration):
            return types == [Self.enumerationNames.first { $0.0 == enumeration }!.1] && found.isList
        case .mailbox: return types == ["mailbox"] && !found.isList
        case .named(let kind):
            let expected = kind == "smtp" ? "smtp server" : kind
            return types.contains(expected) && !found.isList
        }
    }

    @Test("Every property this server names is on its class with the code, the type and the access the dictionary gives it")
    func properties() throws {
        let sdef = try dictionary()
        var checked = 0
        for (owner, specs) in Self.propertyGroups {
            for spec in specs {
                guard let found = sdef.property(spec.name, of: owner) else {
                    Issue.record("\(owner) has no property \(spec.name)")
                    continue
                }
                checked += 1
                #expect(found.code == spec.code, "\(owner).\(spec.name): code \(spec.code) against \(found.code)")
                if Self.writableInDictionaryButNotHere.contains("\(owner).\(spec.name)") {
                    #expect(!spec.writable && !found.readOnly, "\(owner).\(spec.name): writable")
                } else {
                    #expect(!found.readOnly == spec.writable, "\(owner).\(spec.name): writable")
                }
                #expect(kindMatches(spec.kind, found), "\(owner).\(spec.name): type \(found.types) list \(found.isList)")
                #expect(!found.hidden, "\(owner).\(spec.name) is hidden in the dictionary")
            }
        }
        #expect(checked >= 120)
    }

    @Test("Every enumeration this server names has the dictionary's code, and each case its name and code")
    func enumerations() throws {
        let sdef = try dictionary()
        let expectedAbsent: [String: Set<String>] = ["RuleType": ["sender is VIP"]]
        for (enumeration, name) in Self.enumerationNames {
            let found = try #require(sdef.enumerations[name], "\(name)")
            for (caseName, code) in enumeration.cases {
                #expect(
                    found.cases.contains { $0.name == caseName && $0.code == code && !$0.hidden }, "\(name).\(caseName) \(code)")
            }
            let visible = Set(found.cases.filter { !$0.hidden }.map(\.name))
            let offered = Set(enumeration.names)
            #expect(visible.subtracting(offered) == (expectedAbsent[name] ?? []), "\(name): \(visible.subtracting(offered))")
            #expect(offered.isSubset(of: visible))
        }
    }

    @Test("The rule type that is left out shares its code with one that is offered")
    func sharedRuleTypeCode() throws {
        let sdef = try dictionary()
        let ruleTypes = try #require(sdef.enumerations["RuleType"]).cases
        let vip = try #require(ruleTypes.first { $0.name == "sender is VIP" })
        let others = ruleTypes.filter { $0.code == vip.code && $0.name != vip.name }.map(\.name)
        #expect(others == [MailTools.sharedRuleType])
        #expect(!Enumeration.ruleType.names.contains("sender is VIP"))
        var seen: [String: [String]] = [:]
        for entry in ruleTypes { seen[entry.code, default: []].append(entry.name) }
        #expect(seen.filter { $0.value.count > 1 }.count == 1)
    }

    @Test("Every non-hidden property of the dictionary's classes is exposed, or named here as left out")
    func nothingIsLeftOut() throws {
        let sdef = try dictionary()
        let leftOut: Set<String> = [
            "account.password", "smtp server.password", "application.selection", "application.name",
            "application.frontmost", "application.version", "application.use address completion",
            "message viewer.drafts mailbox", "message viewer.inbox", "message viewer.junk mailbox",
            "message viewer.outbox", "message viewer.sent mailbox", "message viewer.trash mailbox",
            "message viewer.visible messages", "message viewer.selected messages",
            "message viewer.selected mailboxes", "message viewer.window",
        ]
        let protocolProperties: [String: Set<String>] = Dictionary(
            grouping: MailTerms.propertyTerms, by: \.owner
        ).mapValues { Set($0.map(\.name)) }
        var missing: [String] = []
        for owner in ["application", "account", "imap account", "pop account", "smtp server", "mailbox", "message", "mail attachment", "rule", "rule condition", "signature", "message viewer"] {
            var exposed = Set<String>()
            for declaring in sdef.chain(of: owner).map(\.name) {
                exposed.formUnion(Self.propertyGroups.filter { $0.owner == declaring }.flatMap(\.specs).map(\.name))
            }
            exposed.formUnion(protocolProperties[owner] ?? [])
            for declaring in sdef.chain(of: owner) {
                for property in declaring.properties where !property.hidden && !exposed.contains(property.name) {
                    let label = "\(declaring.name).\(property.name)"
                    if !leftOut.contains(label) { missing.append("\(owner): \(label)") }
                }
            }
        }
        #expect(missing.isEmpty, "properties of the dictionary that no tool exposes: \(missing)")
        let outgoing = Set(try #require(sdef.classes["outgoing message"]).properties.filter { !$0.hidden }.map(\.name))
        let composed = Set(
            (ToolCatalog.createOutgoing.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys
                .map { $0.replacingOccurrences(of: "_", with: " ") })
        #expect(outgoing.subtracting(composed).subtracting(["id"]).isEmpty, "\(outgoing.subtracting(composed))")
    }

    @Test("The properties and commands the dictionary marks as deprecated or hidden are not offered by any tool")
    func deprecatedThingsAreAbsent() throws {
        let sdef = try dictionary()
        let hidden = sdef.classes.values.flatMap { $0.properties.filter(\.hidden).map(\.name) }
        let arguments = Set(ToolCatalog.all().flatMap { (($0.inputSchema.objectValue?["properties"]?.objectValue) ?? [:]).keys })
        for name in hidden {
            #expect(!arguments.contains(name.replacingOccurrences(of: " ", with: "_")), "\(name)")
        }
        let hiddenCommands = ["bounce"]
        for name in hiddenCommands {
            #expect(!ToolCatalog.all().contains { $0.name.contains(name) })
        }
    }

    @Test("The password of an account and of an SMTP server are write-only in the dictionary, and no table of ours names them")
    func passwordProperties() throws {
        let sdef = try dictionary()
        for owner in ["account", "smtp server"] {
            let found = try #require(sdef.property("password", of: owner))
            #expect(found.code == "macp")
        }
        for (owner, specs) in Self.propertyGroups {
            #expect(!specs.contains { $0.code == "macp" || $0.name.lowercased().contains("password") }, Comment(rawValue: owner))
        }
        #expect(!MailTerms.propertyTerms.contains { $0.code.description == "macp" || $0.name.lowercased().contains("password") })
        #expect(!MailTerms.Commands.all.contains { $0.parameters.values.contains { $0.description == "macp" } })
    }
}
