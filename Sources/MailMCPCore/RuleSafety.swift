import Foundation

extension MailTools {

    static let discardingMailboxNames: Set<String> = [
        "trash", "deleted messages", "deleted items", "deleted", "bin", "recycle bin", "junk", "junk e-mail",
        "junk email", "junk mail", "spam", "bulk mail", "bulk", "papelera", "papelera de reciclaje", "basura",
        "correo no deseado", "no deseado", "elementos eliminados", "mensajes eliminados", "eliminados",
        "corbeille", "courrier indesirable", "indesirables", "elements supprimes", "papierkorb",
        "geloschte objekte", "geloschte elemente", "geloscht", "lixeira", "itens excluidos", "cestino",
        "posta indesiderata", "posta eliminata", "prullenbak", "ongewenste e-mail", "paperera", "correu brossa",
        "zaborrontzia", "zakarrontzia", "spama", "ezabatutakoak",
    ]

    static let discardingMailboxTokens = [
        "trash", "junk", "spam", "deleted", "recycle", "papelera", "basura", "no deseado", "eliminad", "corbeille",
        "indesirable", "supprim", "papierkorb", "gelosch", "lixeira", "excluid", "cestino", "indesiderat",
        "prullenbak", "ongewenst", "paperera", "brossa", "zaborrontzi", "zakarrontzi", "ezabatu", "papperskorg",
        "kosz",
    ]

    static let repliesAndForwards = ["forward message", "redirect message", "reply text"]

    static func folded(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func namesADiscardingMailbox(_ value: PropertyValue?) -> Bool {
        guard case .mailbox(_, let name)? = value else { return false }
        let lastPart = name.split(separator: "/").last.map(String.init) ?? name
        let spelled = folded(lastPart)
        return discardingMailboxNames.contains(spelled) || discardingMailboxTokens.contains { spelled.contains($0) }
    }

    static func moves(_ settings: [String: PropertyValue], movedNow: Bool) -> Bool {
        settings["should move message"] == .boolean(true)
            || (movedNow && settings["should move message"] != .boolean(false))
    }

    static func actsByItself(_ settings: [String: PropertyValue], movedNow: Bool = false) -> Bool {
        if settings["delete message"] == .boolean(true) { return true }
        let sends = repliesAndForwards.contains { name in
            if case .text(let text)? = settings[name] { return !text.isEmpty }
            return false
        }
        return sends || (moves(settings, movedNow: movedNow) && namesADiscardingMailbox(settings["move message"]))
    }

    func namesTheTrashOrJunkOfMail(_ target: PropertyValue?) async throws -> Bool {
        guard case .mailbox(_, let name)? = target else { return false }
        let special = Properties.application.filter { ["trash mailbox", "junk mailbox"].contains($0.name) }
        let held = try await store.values(of: .application, special) ?? [:]
        for spec in special where held[spec.name] != nil { _ = try held.required(spec.name) }
        return held.values.contains { value in
            if case .mailbox(_, let known) = value { return Self.folded(known) == Self.folded(name) }
            return false
        }
    }

    func requireConfirmationForNewRule(_ values: [String: PropertyValue], _ arguments: Arguments) async throws {
        let confirmed = try arguments.bool("confirm")
        guard !confirmed else { return }
        let moved = values["move message"] != nil
        if Self.actsByItself(values, movedNow: moved) { throw ToolError.confirmationRequired(tool: ToolCatalog.createRuleName) }
        if Self.moves(values, movedNow: moved), try await namesTheTrashOrJunkOfMail(values["move message"]) {
            throw ToolError.confirmationRequired(tool: ToolCatalog.createRuleName)
        }
    }

    func requireConfirmationForStaticRuleChange(_ values: [String: PropertyValue], _ arguments: Arguments) throws {
        guard try !arguments.bool("confirm") else { return }
        if Self.actsByItself(values, movedNow: values["move message"] != nil) {
            throw ToolError.confirmationRequired(tool: ToolCatalog.updateRuleName)
        }
    }

    func requireConfirmationForRuleChange(
        existing: [String: PropertyValue], values: [String: PropertyValue], addsConditions: Bool, _ arguments: Arguments
    ) async throws {
        guard try !arguments.bool("confirm") else { return }
        let effective = existing.merging(values) { _, new in new }
        guard effective["enabled"] == .boolean(true) else { return }
        let moved = values["move message"] != nil
        let sendsSomething = Self.repliesAndForwards.contains { name in
            if case .text(let text)? = values[name] { return !text.isEmpty }
            return false
        }
        let touchesWhatActs =
            addsConditions || values["enabled"] == .boolean(true) || values["all conditions must be met"] == .boolean(false)
            || values["should move message"] == .boolean(true) || moved || sendsSomething
            || values["delete message"] == .boolean(true)
        guard touchesWhatActs else { return }
        var acts = Self.actsByItself(effective, movedNow: moved)
        if !acts, Self.moves(effective, movedNow: moved) {
            acts = try await namesTheTrashOrJunkOfMail(effective["move message"])
        }
        if acts { throw ToolError.confirmationRequired(tool: ToolCatalog.updateRuleName) }
    }
}
