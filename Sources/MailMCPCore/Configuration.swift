import Foundation

public enum Configuration {

    public static let searchLimit = 20
    public static let searchLimitRange = 1...100

    public static let readTimeLimit = Duration.seconds(60)
    public static let eventsPerSearchRow = 6

    public static let receiptNames = 10
    public static let recipientsWidth = 80

    public static let senderWidth = 32
    public static let subjectWidth = 60

    public static let accountLimit = 100
    public static let accountLimitRange = 1...300
    public static let addressesPerRow = 10

    public static let mailboxLimit = 100
    public static let mailboxLimitRange = 1...300

    public static let outgoingLimit = 20
    public static let outgoingLimitRange = 1...100

    public static let messageBatchLimit = 100
    public static let objectLimit = 50
    public static let propertyValueWidth = 300
    public static let objectLimitRange = 1...200
    public static let attachmentLimit = 50
    public static let attachmentsPerCall = 20
    public static let fileNameBytes = 200
    public static let attachmentNumberLimit = 1000
    public static let conditionsPerCall = 20
    public static let conditionRange = 1000
    public static let outgoingIdentifierRange = 0...2_147_483_647

    public static let offsetRange = 0...10_000_000
    public static let characterOffsetRange = 0...1_000_000_000

    public static let maxCharactersRange = 1...(ToolStandard.longestResult / 2)
    public static let defaultMaxCharacters = ToolStandard.usualPage

    public static let integerPropertyRange = -1...2_147_483_647
    public static let fontSizeRange = 1.0...1000.0

    public static let receiptSubjectWidth = 200
    public static let receiptBodyWidth = 280
    public static let receiptAddressCount = 50

    public static let callTimeLimit = Duration.seconds(120)
    public static let eventTimeLimit = Duration.seconds(55)
    public static let settleLimit = Duration.seconds(3)
    public static let settlePoll = Duration.milliseconds(100)

    public static let candidateCount = 5

    public static let failureDetailWidth = 300
}
