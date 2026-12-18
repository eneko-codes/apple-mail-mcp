import CoreServices
import Foundation
import Testing

@testable import MailMCPCore

@Suite("Apple events")
struct AppleEventTests {

    @Test("A four-character code reads back as the text it was made from")
    func codes() {
        #expect(Code("cTrk").description == "cTrk")
        #expect(Code("cha ").raw == 0x6368_6120)
    }

    @Test("A specifier is encoded as an object specifier and decoded to the same specifier")
    func specifierRoundTrip() {
        let track = Specifier.application
            .identified(MailTerms.account, .integer(7)).identified(MailTerms.mailbox, .integer(11))
            .element(MailTerms.message, 3).property(MailTerms.messageID.code)
        let descriptor = Descriptors.descriptor(for: track)
        #expect(descriptor.descriptorType == DescType(typeObjectSpecifier))
        #expect(Descriptors.value(of: descriptor) == .specifier(track))
    }

    @Test("A range of elements carries the examined-object container on both boundaries and survives the round trip")
    func range() throws {
        let tracks = Specifier.application.identified(MailTerms.mailbox, .integer(11)).range(
            MailTerms.message, from: 5, through: 9)
        let descriptor = Descriptors.descriptor(for: tracks)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("rang").raw)
        let bounds = try #require(descriptor.forKeyword(AEKeyword(keyAEKeyData)))
        #expect(bounds.descriptorType == DescType(typeRangeDescriptor))
        for keyword in [AEKeyword(keyAERangeStart), AEKeyword(keyAERangeStop)] {
            let boundary = try #require(bounds.forKeyword(keyword))
            #expect(boundary.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeObjectBeingExamined))
            #expect(boundary.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == MailTerms.message.raw)
        }
        #expect(Descriptors.value(of: descriptor) == .specifier(tracks))
    }

    @Test("A whose clause is a test specifier whose comparison reads the property of the examined object")
    func whose() throws {
        let test = Test.allOf([
            .equals(property: MailTerms.messageID.code, value: .text("ABC")),
            .anyOf([
                .compare(property: Code("pYr "), comparison: .atLeast, value: .integer(1990)),
                .compare(property: Code("pAdd"), comparison: .atMost, value: .date(Date(timeIntervalSince1970: 1_700_000_000))),
            ]),
        ])
        let playlists = Specifier.application.whose(MailTerms.mailbox, test)
        let descriptor = Descriptors.descriptor(for: playlists)
        #expect(descriptor.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == Code("test").raw)
        let logical = try #require(descriptor.forKeyword(AEKeyword(keyAEKeyData)))
        #expect(logical.descriptorType == DescType(typeLogicalDescriptor))
        let terms = try #require(logical.forKeyword(AEKeyword(keyAELogicalTerms)))
        let comparison = try #require(terms.atIndex(1))
        #expect(comparison.descriptorType == DescType(typeCompDescriptor))
        #expect(comparison.forKeyword(AEKeyword(keyAECompOperator))?.enumCodeValue == UInt32(kAEEquals))
        let examined = try #require(comparison.forKeyword(AEKeyword(keyAEObject1)))
        #expect(examined.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeObjectBeingExamined))
        #expect(examined.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == MailTerms.messageID.code.raw)
        #expect(comparison.forKeyword(AEKeyword(keyAEObject2))?.stringValue == "ABC")
        #expect(Descriptors.value(of: descriptor) == .specifier(playlists))
    }

    @Test("Every element of a class and a property of all of them survive the round trip")
    func otherSelectors() {
        let all = Specifier.application.every(MailTerms.mailbox).property(MailTerms.messageID.code)
        let named = Specifier.application.named(MailTerms.smtpServer, "Kitchen")
        for specifier in [all, named] {
            #expect(Descriptors.value(of: Descriptors.descriptor(for: specifier)) == .specifier(specifier))
        }
    }

    @Test("The subject travels as the event's subject attribute, the application included")
    func subject() {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.example.absent")
        let event = Descriptors.event(for: ScriptEvent("core", "crel", subject: .application), target: target)
        #expect(event.attributeDescriptor(forKeyword: Code("subj").raw)?.descriptorType == DescType(typeNull))
        let plain = Descriptors.event(for: ScriptEvent("core", "getd"), target: target)
        #expect(plain.attributeDescriptor(forKeyword: Code("subj").raw) == nil)
    }

    @Test("Values round-trip through descriptors, a boolean stays a boolean and an enumeration stays an enumeration", arguments: [
        EventValue.boolean(true), .boolean(false), .integer(42), .integer(-7), .integer(5_000_000_000), .real(1.5),
        .text("Äh ü «ñ»"), .type("ctxt"), .enumerated("etim"), .list([.integer(1), .text("x")]),
        .record([RecordField("pnam", .text("n"))]), .file("/Users/user/a.pdf"),
        .data("TIFF", Data([0x49, 0x49, 0x2A, 0x00])),
    ])
    func values(_ value: EventValue) {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: value)) == value)
    }

    @Test("A 64-bit integer keeps all its bits, as the size of a source needs")
    func wideIntegers() {
        var signed: Int64 = 480_000_000_000
        let descriptor = NSAppleEventDescriptor(descriptorType: DescType(typeSInt64), bytes: &signed, length: 8)
        #expect(descriptor.map(Descriptors.value(of:)) == .integer(480_000_000_000))
        var unsigned: UInt64 = 7
        let small = NSAppleEventDescriptor(descriptorType: DescType(typeUInt64), bytes: &unsigned, length: 8)
        #expect(small.map(Descriptors.value(of:)) == .integer(7))
    }

    @Test("A boolean is a boolean descriptor, and the true and false types read as booleans")
    func booleanDescriptor() {
        #expect(Descriptors.descriptor(for: .boolean(true)).descriptorType == DescType(typeBoolean))
        for (type, expected) in [(typeTrue, true), (typeFalse, false)] {
            let descriptor = NSAppleEventDescriptor(descriptorType: DescType(type), data: nil)
            #expect(descriptor.map(Descriptors.value(of:)) == .boolean(expected))
        }
    }

    @Test("An enumeration is an enumerated descriptor with the code of the case")
    func enumerationDescriptor() {
        let descriptor = Descriptors.descriptor(for: .enumerated("etim"))
        #expect(descriptor.descriptorType == DescType(typeEnumerated))
        #expect(descriptor.enumCodeValue == Code("etim").raw)
    }

    @Test("A missing value is encoded as the missing-value type and decoded back")
    func missing() {
        #expect(Descriptors.value(of: Descriptors.descriptor(for: .missing)) == .missing)
    }

    @Test("A list that holds missing values keeps them in place")
    func missingInsideList() {
        let list = EventValue.list([.integer(1), .missing, .text("a"), .missing, .real(4.5)])
        #expect(Descriptors.value(of: Descriptors.descriptor(for: list)) == list)
    }

    @Test("A date carries the moment it was made from")
    func dateDescriptor() {
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let descriptor = Descriptors.descriptor(for: .date(moment))
        #expect(descriptor.descriptorType == DescType(typeLongDateTime))
        #expect(Descriptors.value(of: descriptor) == .date(moment))
    }

    @Test("A complete event holds its class, id, target, direct object and parameters")
    func event() {
        let event = MailTerms.Commands.reply.event(
            direct: .specifier(Invented.inbox.identified(MailTerms.message, .integer(3))),
            [("opening window", .boolean(false)), ("reply to all", .boolean(true))])
        let descriptor = Descriptors.event(for: event, target: NSAppleEventDescriptor(bundleIdentifier: "com.apple.mail"))
        #expect(descriptor.eventClass == Code("emal").raw)
        #expect(descriptor.eventID == Code("rpms").raw)
        #expect(descriptor.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.descriptorType == DescType(typeObjectSpecifier))
        #expect(descriptor.paramDescriptor(forKeyword: Code("ropw").raw)?.booleanValue == false)
        #expect(descriptor.paramDescriptor(forKeyword: Code("rpal").raw)?.booleanValue == true)
    }

    @Test("An insertion location carries its position and its object")
    func insertion() throws {
        let value = EventValue.insertion(position: MailTerms.endOfContainer, of: Invented.inbox.every(MailTerms.attachment))
        let descriptor = Descriptors.descriptor(for: value)
        #expect(descriptor.descriptorType == DescType(typeInsertionLoc))
        #expect(descriptor.forKeyword(Code("kpos").raw)?.enumCodeValue == Code("end ").raw)
    }

    @Test("A contains comparison is the contains operator and survives the round trip")
    func contains() throws {
        let messages = Invented.inbox.whose(
            MailTerms.message, .compare(property: MailTerms.messageSubject.code, comparison: .contains, value: .text("x")))
        let descriptor = Descriptors.descriptor(for: messages)
        let comparison = try #require(descriptor.forKeyword(AEKeyword(keyAEKeyData)))
        #expect(comparison.forKeyword(AEKeyword(keyAECompOperator))?.enumCodeValue == UInt32(kAEContains))
        #expect(Descriptors.value(of: descriptor) == .specifier(messages))
    }

    @Test("Text arrives in every form Mail uses: Unicode, UTF-8, plain, and UTF-16 with a byte order mark")
    func textTypes() throws {
        let words = "Äh ü «ñ»"
        let utf16 = Data(words.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        for (type, data, expected) in [("utxt", utf16, words), ("utf8", Data(words.utf8), words), ("TEXT", Data("plain".utf8), "plain")] {
            let descriptor = try #require(NSAppleEventDescriptor(descriptorType: Code(type).raw, data: data))
            #expect(Descriptors.value(of: descriptor) == .text(expected), "\(type)")
        }
        var bytes: [UInt8] = [0xFF, 0xFE]
        for unit in words.utf16 { bytes += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
        let marked = try #require(NSAppleEventDescriptor(descriptorType: Code("ut16").raw, data: Data(bytes)))
        #expect(Descriptors.value(of: marked) == .text(words))
    }

    @Test("A version resource is read as its short version string")
    func version() throws {
        var resource = Data(count: 6)
        let text = Array("1.2.3".utf8)
        resource.append(UInt8(text.count))
        resource.append(contentsOf: text)
        let descriptor = try #require(NSAppleEventDescriptor(descriptorType: Code("vers").raw, data: resource))
        #expect(Descriptors.value(of: descriptor) == .text("1.2.3"))
    }

    @Test("A type nobody decodes keeps its code and its length, so that the caller can refuse it by name")
    func unknownType() throws {
        let descriptor = try #require(NSAppleEventDescriptor(descriptorType: Code("abcd").raw, data: Data(count: 7)))
        let value = Descriptors.value(of: descriptor)
        #expect(value == .data("abcd", Data(count: 7)))
        #expect(value.typeName == "7 bytes of type 'abcd'")
    }
}
