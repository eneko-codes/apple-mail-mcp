#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const MailBridgeErrorDomain;

/// The application every event goes to, and whose running state and consent are checked.
extern NSString *const MailBridgeMailBundleIdentifier;

/// Typed because Swift imports an `NSError **` method as `throws`, which would otherwise
/// flatten "this mailbox no longer holds that id" — an ordinary outcome, since ids go
/// stale whenever a message is moved — into the same channel as a real failure.
typedef NS_ERROR_ENUM(MailBridgeErrorDomain, MailBridgeError){
    MailBridgeErrorMailNotRunning = 1,
    MailBridgeErrorNotReachable,
    MailBridgeErrorAccountNotFound,
    MailBridgeErrorMailboxNotFound,
    MailBridgeErrorMessageNotFound,
    MailBridgeErrorComposeRefused,
    MailBridgeErrorSendRefused,
    /// Mail answered an event with an error, which Scripting Bridge raises as an
    /// exception when the application has no delegate.
    MailBridgeErrorEventFailed,
    /// The send command was issued and Mail answered it with an error: the message may
    /// still have gone out.
    MailBridgeErrorSendOutcomeUnknown,
    /// The mailbox no longer holds a message at that index: it shrank since it was counted.
    MailBridgeErrorIndexGone,
};

/// Everything this project sends to Mail, in Objective-C.
///
/// Objective-C rather than Swift on purpose, and not for taste. Apple documents exactly
/// one way to create a scriptable object — ask the application for the class with
/// `classForScriptingClass:`, `alloc`/`initWithProperties:` it, then insert it in the
/// container's element array — and that pattern cannot be expressed from Swift. The class
/// that comes back is an `SBPseudoClass`, which does not inherit from `SBObject` and turns
/// every class-level message into an `__NSMessageBuilder`, so a Swift metatype cast
/// against it aborts the process. Underneath is a Swift limitation of long standing: the
/// metadata symbols for Scripting Bridge classes do not exist at link time because the
/// classes are made at runtime (swiftlang/swift#43407, open since 2016).
///
/// In Objective-C none of that arises. A cast to a protocol is a compile-time annotation,
/// the documented creation pattern compiles as written, and no `unsafeBitCast` is needed
/// anywhere. The alternative — driving Mail through `NSAppleScript` — is the one thing
/// Apple's own guide tells you not to do: "You should not use NSAppleScript to execute a
/// script merely to result in sending an Apple event."
///
/// Everything crosses back to Swift as Foundation types, so no Scripting Bridge object
/// ever escapes this file. Policy — which mailboxes to walk, how to match a query, where
/// to stop, how to format — stays in Swift, where the tests can reach it.
///
/// Caller strings are passed as typed parameters throughout. There is no script source to
/// splice them into, which is the injection guarantee this project has always had.
@interface MailBridge : NSObject

/// Whether Mail is running. This server never launches it.
@property (class, readonly) BOOL isMailRunning;

/// Every account, as `{name, addresses, mailboxes: [{name, unreadCount}]}`.
+ (nullable NSArray<NSDictionary<NSString *, id> *> *)accountsWithError:(NSError **)error;

/// Every account's name with the names of its mailboxes, as `{name, mailboxes: [name]}`:
/// what a search needs to choose mailboxes, without the addresses and unread counts that
/// `accountsWithError:` reads. One event for the account names and one per account for
/// its mailbox names, through `arrayByApplyingSelector:`.
+ (nullable NSArray<NSDictionary<NSString *, id> *> *)mailboxNamesWithError:(NSError **)error;

/// One message with its body, or nil if the mailbox no longer holds that id.
+ (nullable NSDictionary<NSString *, id> *)messageWithIdentifier:(NSInteger)identifier
                                                       inMailbox:(NSString *)mailbox
                                                         account:(NSString *)account
                                                           error:(NSError **)error;

/// Composes and sends, returning the address Mail resolved as the sender.
///
/// Order matters and is Apple's, not a preference: the message is created, **then** added
/// to `outgoingMessages`, and only then are its sender and recipients set. Scripting
/// Bridge documents that an object "is not viable in the application until it has been
/// added to its container. Consequently, you cannot set or access its properties until
/// it's been added."
///
/// Irreversible. There is no recall. An error raised by Mail before the send command means
/// nothing was sent; one raised by the send command itself is
/// `MailBridgeErrorSendOutcomeUnknown`, because the message may have gone all the same.
+ (nullable NSString *)sendMessageFrom:(nullable NSString *)sender
                               subject:(NSString *)subject
                                  body:(NSString *)body
                          toRecipients:(NSArray<NSString *> *)toRecipients
                          ccRecipients:(NSArray<NSString *> *)ccRecipients
                         bccRecipients:(NSArray<NSString *> *)bccRecipients
                                 error:(NSError **)error;

@end

/// The messages of one mailbox that a search may look at, read one index at a time.
///
/// Creating it sends no Apple event: the account and the mailbox are named with
/// `objectWithName:` and the date and unread bounds become a `whose` clause through
/// `filteredArrayUsingPredicate:`, all of which Scripting Bridge keeps as an unevaluated
/// reference. `count` is one event, answered by Mail over the filtered set. A message at an
/// index is again only a reference (`objectAtIndex:`), and each field read from it is one
/// event. So reaching any one message costs a fixed number of events whatever the size of
/// the mailbox, and nothing here ever fetches the list of every message.
///
/// The order of the indexes is Mail's. This class does not assume which end is the
/// newest; the caller finds out by reading the date at both ends.
@interface MailMailboxWalk : NSObject

- (instancetype)init NS_UNAVAILABLE;

/// Fails only when Mail is not running or cannot be reached. A mailbox or account that
/// does not exist is found out by the first event, `count`.
- (nullable instancetype)initWithMailbox:(NSString *)mailbox
                                 account:(NSString *)account
                                fromDate:(nullable NSDate *)fromDate
                                  toDate:(nullable NSDate *)toDate
                              unreadOnly:(BOOL)unreadOnly
                                   error:(NSError **)error;

/// How many messages the bounds select. One event.
- (nullable NSNumber *)countWithError:(NSError **)error;

/// The date received of the message at `index` (from 0). One event.
- (nullable NSDate *)dateReceivedAtIndex:(NSInteger)index error:(NSError **)error;

/// `{id, subject, sender, isRead}` of the message at `index` (from 0). Four events.
- (nullable NSDictionary<NSString *, id> *)messageAtIndex:(NSInteger)index error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
