#import "MailBridge.h"

#import <AppKit/AppKit.h>
#import <ScriptingBridge/ScriptingBridge.h>

// Hand-declared bindings for Mail, covering only the members this server sends.
//
// `sdef /System/Applications/Mail.app | sdp -fh` generates a 637-line header; declaring
// the handful of members actually used is smaller and auditable. Every selector here was
// checked against Mail's scripting dictionary — confirm before adding one:
//
//     sdef /System/Applications/Mail.app | grep 'name="date received"'
//
// Scripting Bridge camel-cases dictionary names: `date received` becomes `dateReceived`,
// and the `to recipient` element becomes `toRecipients`.
//
// One member is deliberately absent. Mail's `account` class exposes `password`, in plain
// text. It is not declared anywhere here, which makes it unreachable from this process —
// the narrow protocol is the safeguard. For the same reason nothing is declared "in case
// it is useful later": every member is one this server sends.

@protocol MailRecipient <NSObject>
@property (copy) NSString *address;
@property (copy) NSString *name;
@end

@protocol MailMessage <NSObject>
@property (readonly) NSInteger id;
@property (copy, readonly) NSString *subject;
@property (copy, readonly) NSString *sender;
@property (copy, readonly) NSDate *dateReceived;
@property (copy, readonly) NSDate *dateSent;
@property (readonly) BOOL readStatus;
@property (copy, readonly) NSString *messageId;
@property (copy, readonly) NSString *replyTo;
@property (readonly) SBElementArray<id<MailRecipient>> *toRecipients;
@property (readonly) SBElementArray<id<MailRecipient>> *ccRecipients;
/// `rich text` in the dictionary, so it may arrive as an NSString or as an SBObject
/// wrapping one depending on how the value is coerced. Typed `id` and resolved below.
@property (copy, readonly) id content;
@end

@protocol MailMailbox <NSObject>
@property (copy) NSString *name;
@property (readonly) NSInteger unreadCount;
@property (readonly) SBElementArray<id<MailMessage>> *messages;
@end

@protocol MailAccount <NSObject>
@property (copy) NSString *name;
@property (copy) NSArray<NSString *> *emailAddresses;
@property (readonly) SBElementArray<id<MailMailbox>> *mailboxes;
@end

@protocol MailOutgoingMessage <NSObject>
@property (copy) NSString *subject;
@property (copy) id content;
@property (copy) NSString *sender;
@property BOOL visible;
@property (readonly) SBElementArray<id<MailRecipient>> *toRecipients;
@property (readonly) SBElementArray<id<MailRecipient>> *ccRecipients;
@property (readonly) SBElementArray<id<MailRecipient>> *bccRecipients;
- (BOOL)send;
@end

@protocol MailApplication <NSObject>
@property (readonly) SBElementArray<id<MailAccount>> *accounts;
- (BOOL)exists:(id)object;
@property (readonly) SBElementArray<id<MailOutgoingMessage>> *outgoingMessages;
@end

@interface MailBridge ()
+ (nullable SBApplication<MailApplication> *)applicationWithError:(NSError **)error;
+ (nullable id)catching:(NSError **)error body:(id _Nullable (^)(void))body;
@end

NSString *const MailBridgeErrorDomain = @"codes.eneko.apple-mail-mcp";
NSString *const MailBridgeMailBundleIdentifier = @"com.apple.mail";

@implementation MailBridge

#pragma mark - Plumbing

+ (BOOL)isMailRunning {
    return [NSRunningApplication
               runningApplicationsWithBundleIdentifier:MailBridgeMailBundleIdentifier].count > 0;
}

+ (NSError *)errorWithCode:(MailBridgeError)code message:(NSString *)message {
    return [NSError errorWithDomain:MailBridgeErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// The application object, or nil with `error` set. Casting to the protocol is a
/// compile-time annotation in Objective-C: no runtime check, no metadata symbol, and so
/// none of the trouble the same line causes in Swift.
+ (nullable SBApplication<MailApplication> *)applicationWithError:(NSError **)error {
    if (!self.isMailRunning) {
        if (error) *error = [self errorWithCode:MailBridgeErrorMailNotRunning message:@"Mail is not running."];
        return nil;
    }
    SBApplication *application =
        [SBApplication applicationWithBundleIdentifier:MailBridgeMailBundleIdentifier];
    if (!application) {
        if (error) *error = [self errorWithCode:MailBridgeErrorNotReachable message:@"Mail could not be reached."];
        return nil;
    }
    // No launch flag is set to keep Mail from starting, because none exists: the guard is
    // the isMailRunning check above. Launching an app on the owner's behalf is a side
    // effect they did not ask for, and Scripting Bridge offers no way to forbid it.
    return (SBApplication<MailApplication> *)application;
}

/// Resolves a `rich text` property to a plain string, whichever shape it arrives in.
+ (NSString *)plainTextFrom:(id)value {
    if (!value) return @"";
    if ([value isKindOfClass:NSString.class]) return value;
    if ([value isKindOfClass:NSAttributedString.class]) return [value string];
    if ([value isKindOfClass:SBObject.class]) return [self plainTextFrom:[value get]];
    return @"";
}

/// Runs `body`, turning an exception into `error`. Scripting Bridge raises one whenever
/// Mail answers an event with an error and the application has no delegate, which is
/// never set here: a shared delegate would mix up the errors of concurrent calls. Without
/// -fobjc-arc-exceptions the objects `body` held when it raised are leaked, which only
/// happens on this failure path.
+ (nullable id)catching:(NSError **)error body:(id _Nullable (^)(void))body {
    @try {
        return body();
    } @catch (NSException *exception) {
        if (error) {
            *error = [self errorWithCode:MailBridgeErrorEventFailed
                                 message:exception.reason ?: exception.name];
        }
        return nil;
    }
}

/// The mailbox, named with `objectWithName:` and so not yet evaluated, after `exists:`
/// has confirmed the account and then the mailbox: two events, however many accounts and
/// mailboxes there are.
+ (nullable id<MailMailbox>)mailbox:(NSString *)mailbox
                          inAccount:(NSString *)accountName
                      ofApplication:(SBApplication<MailApplication> *)application
                              error:(NSError **)error {
    id<MailAccount> account = [application.accounts objectWithName:accountName];
    if (!account || ![application exists:account]) {
        if (error) {
            *error = [self errorWithCode:MailBridgeErrorAccountNotFound
                                 message:[NSString stringWithFormat:@"No account named '%@'.",
                                                                    accountName]];
        }
        return nil;
    }
    id<MailMailbox> box = [account.mailboxes objectWithName:mailbox];
    if (!box || ![application exists:box]) {
        if (error) {
            *error = [self errorWithCode:MailBridgeErrorMailboxNotFound
                                 message:[NSString stringWithFormat:@"No mailbox '%@' in account '%@'.",
                                                                    mailbox, accountName]];
        }
        return nil;
    }
    return box;
}

#pragma mark - Reads

+ (nullable NSArray<NSDictionary<NSString *, id> *> *)accountsWithError:(NSError **)error {
    SBApplication<MailApplication> *application = [self applicationWithError:error];
    if (!application) return nil;

    return [self catching:error body:^id {
        NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
        for (id<MailAccount> account in application.accounts) {
            NSString *name = account.name;
            if (name.length == 0) continue;

            NSMutableArray<NSDictionary<NSString *, id> *> *mailboxes = [NSMutableArray array];
            for (id<MailMailbox> mailbox in account.mailboxes) {
                NSString *mailboxName = mailbox.name;
                if (mailboxName.length == 0) continue;
                [mailboxes addObject:@{@"name": mailboxName,
                                       @"unreadCount": @(mailbox.unreadCount)}];
            }
            [results addObject:@{@"name": name,
                                 @"addresses": account.emailAddresses ?: @[],
                                 @"mailboxes": mailboxes}];
        }
        return results;
    }];
}

+ (nullable NSArray<NSDictionary<NSString *, id> *> *)mailboxNamesWithError:(NSError **)error {
    SBApplication<MailApplication> *application = [self applicationWithError:error];
    if (!application) return nil;
    return [self catching:error body:^id {
        NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
        SBElementArray<id<MailAccount>> *accounts = application.accounts;
        NSArray *names = [accounts arrayByApplyingSelector:@selector(name)];
        [names enumerateObjectsUsingBlock:^(id name, NSUInteger index, BOOL *stop) {
            if (![name isKindOfClass:NSString.class] || [name length] == 0) return;
            NSArray *mailboxes = [[accounts[index] mailboxes] arrayByApplyingSelector:@selector(name)];
            NSPredicate *named = [NSPredicate predicateWithBlock:^BOOL(id value, NSDictionary *bindings) {
                return [value isKindOfClass:NSString.class] && [value length] > 0;
            }];
            [results addObject:@{@"name": name,
                                 @"mailboxes": [mailboxes filteredArrayUsingPredicate:named] ?: @[]}];
        }];
        return results;
    }];
}

+ (NSArray<NSString *> *)addressesFrom:(SBElementArray<id<MailRecipient>> *)recipients {
    NSMutableArray<NSString *> *results = [NSMutableArray array];
    for (id<MailRecipient> recipient in recipients) {
        NSString *address = recipient.address;
        if (address.length == 0) continue;
        NSString *name = recipient.name;
        [results addObject:name.length > 0
                              ? [NSString stringWithFormat:@"%@ <%@>", name, address]
                              : address];
    }
    return results;
}

+ (nullable NSDictionary<NSString *, id> *)messageWithIdentifier:(NSInteger)identifier
                                                       inMailbox:(NSString *)mailbox
                                                         account:(NSString *)accountName
                                                           error:(NSError **)error {
    SBApplication<MailApplication> *application = [self applicationWithError:error];
    if (!application) return nil;
    // The block's own failures set `failure`; an exception sets `error` through catching:.
    __block NSError *failure = nil;
    NSDictionary *result = [self catching:error body:^id {
        NSError *inner = nil;
        NSDictionary *found = [self messageWithIdentifier:identifier
                                                inMailbox:mailbox
                                                  account:accountName
                                            ofApplication:application
                                                    error:&inner];
        failure = inner;
        return found;
    }];
    if (!result && failure && error) *error = failure;
    return result;
}

+ (nullable NSDictionary<NSString *, id> *)messageWithIdentifier:(NSInteger)identifier
                                                       inMailbox:(NSString *)mailbox
                                                         account:(NSString *)accountName
                                                   ofApplication:(SBApplication<MailApplication> *)application
                                                           error:(NSError **)error {
    id<MailMailbox> box = [self mailbox:mailbox
                              inAccount:accountName
                          ofApplication:application
                                  error:error];
    if (!box) return nil;

    // Matched inside Mail rather than by walking the mailbox here.
    NSArray *matching = [box.messages
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == %ld",
                                                                     (long)identifier]];
    id<MailMessage> message = matching.firstObject;
    if (!message) {
        if (error) {
            *error = [self errorWithCode:MailBridgeErrorMessageNotFound
                                 message:@"That mailbox no longer holds a message with "
                                          "that id."];
        }
        return nil;
    }

    NSString *replyTo = message.replyTo;
    NSString *rfcIdentifier = message.messageId;
    return @{
        @"subject": message.subject ?: @"",
        @"sender": message.sender ?: @"",
        @"recipients": [self addressesFrom:message.toRecipients],
        @"ccRecipients": [self addressesFrom:message.ccRecipients],
        @"replyTo": replyTo.length > 0 ? replyTo : NSNull.null,
        @"dateSent": message.dateSent ?: NSDate.distantPast,
        @"dateReceived": message.dateReceived ?: NSDate.distantPast,
        @"isRead": @(message.readStatus),
        @"mailbox": mailbox,
        @"rfcMessageID": rfcIdentifier.length > 0 ? rfcIdentifier : NSNull.null,
        @"body": [self plainTextFrom:message.content],
    };
}

#pragma mark - Send

+ (void)addRecipients:(NSArray<NSString *> *)addresses
                   to:(SBElementArray<id<MailRecipient>> *)element
             ofClass:(NSString *)scriptingClass
        inApplication:(SBApplication<MailApplication> *)application {
    for (NSString *address in addresses) {
        id recipient = [[[application classForScriptingClass:scriptingClass] alloc]
            initWithProperties:@{@"address": address}];
        if (recipient) [element addObject:recipient];
    }
}

+ (nullable NSString *)sendMessageFrom:(nullable NSString *)sender
                               subject:(NSString *)subject
                                  body:(NSString *)body
                          toRecipients:(NSArray<NSString *> *)toRecipients
                          ccRecipients:(NSArray<NSString *> *)ccRecipients
                         bccRecipients:(NSArray<NSString *> *)bccRecipients
                                 error:(NSError **)error {
    SBApplication<MailApplication> *application = [self applicationWithError:error];
    if (!application) return nil;

    // Everything before the send command: an exception here means nothing was sent.
    __block NSString *resolvedSender = nil;
    __block NSError *refusal = nil;
    id<MailOutgoingMessage> message = [self catching:error body:^id {
        Class outgoingClass = [application classForScriptingClass:@"outgoing message"];
        if (!outgoingClass) {
            refusal = [self errorWithCode:MailBridgeErrorComposeRefused
                                  message:@"Mail did not offer its outgoing message class."];
            return nil;
        }

        // Properties are a dictionary of typed values, never text spliced into a script.
        id<MailOutgoingMessage> draft = [[outgoingClass alloc] initWithProperties:@{
            @"subject": subject,
            @"content": body,
            @"visible": @NO,
        }];
        if (!draft) {
            refusal = [self errorWithCode:MailBridgeErrorComposeRefused
                                  message:@"Mail would not create the message."];
            return nil;
        }

        // Insert before touching anything else. Scripting Bridge: an object "is not viable in
        // the application until it has been added to its container. Consequently, you cannot
        // set or access its properties until it's been added."
        [application.outgoingMessages addObject:draft];

        if (sender.length > 0) draft.sender = sender;
        [self addRecipients:toRecipients
                         to:draft.toRecipients
                    ofClass:@"to recipient"
              inApplication:application];
        [self addRecipients:ccRecipients
                         to:draft.ccRecipients
                    ofClass:@"cc recipient"
              inApplication:application];
        [self addRecipients:bccRecipients
                         to:draft.bccRecipients
                    ofClass:@"bcc recipient"
              inApplication:application];

        // Read back before sending: a sent message is no longer there to be asked, and the
        // receipt should name the account the message actually left from rather than the one
        // the caller hoped for.
        resolvedSender = draft.sender ?: @"";
        return draft;
    }];
    if (!message) {
        if (refusal && error) *error = refusal;
        return nil;
    }

    // From here the send command is issued, so an exception Mail raises no longer means
    // nothing went out.
    NSError *sendFailure = nil;
    NSNumber *sent = [self catching:&sendFailure body:^id { return @([message send]); }];
    if (!sent) {
        if (error) {
            *error = [self errorWithCode:MailBridgeErrorSendOutcomeUnknown
                                 message:sendFailure.localizedDescription ?: @"Mail raised an error."];
        }
        return nil;
    }
    if (!sent.boolValue) {
        if (error) {
            *error = [self errorWithCode:MailBridgeErrorSendRefused
                                 message:@"Mail would not send the message; it may be "
                                          "left in Drafts."];
        }
        return nil;
    }
    return resolvedSender;
}

@end

#pragma mark - One mailbox, one index at a time

@implementation MailMailboxWalk {
    SBElementArray<id<MailMessage>> *_messages;
}

- (nullable instancetype)initWithMailbox:(NSString *)mailbox
                                 account:(NSString *)account
                                fromDate:(nullable NSDate *)fromDate
                                  toDate:(nullable NSDate *)toDate
                              unreadOnly:(BOOL)unreadOnly
                                   error:(NSError **)error {
    self = [super init];
    if (!self) return nil;
    SBApplication<MailApplication> *application = [MailBridge applicationWithError:error];
    if (!application) return nil;

    // References only: no event is sent until count or a field is read.
    SBElementArray<id<MailMessage>> *messages =
        [[[application.accounts objectWithName:account] mailboxes] objectWithName:mailbox].messages;

    // The bounds go to Mail as one `whose` clause, so Mail does the filtering and the
    // indexes below count only the messages that pass it.
    NSMutableArray<NSString *> *clauses = [NSMutableArray array];
    NSMutableArray *values = [NSMutableArray array];
    if (fromDate) { [clauses addObject:@"dateReceived >= %@"]; [values addObject:fromDate]; }
    if (toDate) { [clauses addObject:@"dateReceived <= %@"]; [values addObject:toDate]; }
    if (unreadOnly) { [clauses addObject:@"readStatus == %@"]; [values addObject:@NO]; }
    if (clauses.count > 0) {
        NSPredicate *predicate =
            [NSPredicate predicateWithFormat:[clauses componentsJoinedByString:@" AND "]
                               argumentArray:values];
        messages = (SBElementArray<id<MailMessage>> *)[messages filteredArrayUsingPredicate:predicate];
    }
    _messages = messages;
    return self;
}

- (nullable NSNumber *)countWithError:(NSError **)error {
    return [MailBridge catching:error body:^id { return @(self->_messages.count); }];
}

/// Runs a read of the message at `index`. When it fails, one more count tells a mailbox
/// that shrank since it was counted, which is ordinary, from any other failure.
- (nullable id)readAtIndex:(NSInteger)index error:(NSError **)error body:(id _Nullable (^)(void))body {
    NSError *failure = nil;
    id result = [MailBridge catching:&failure body:body];
    if (result) return result;
    NSNumber *count = [MailBridge catching:nil body:^id { return @(self->_messages.count); }];
    if (error) {
        *error = count && index >= count.integerValue
            ? [NSError errorWithDomain:MailBridgeErrorDomain
                                  code:MailBridgeErrorIndexGone
                              userInfo:@{NSLocalizedDescriptionKey: @"The mailbox shrank while it was read."}]
            : failure;
    }
    return nil;
}

- (nullable NSDate *)dateReceivedAtIndex:(NSInteger)index error:(NSError **)error {
    return [self readAtIndex:index error:error body:^id {
        id<MailMessage> message = [self->_messages objectAtIndex:(NSUInteger)index];
        return message.dateReceived ?: NSDate.distantPast;
    }];
}

- (nullable NSDictionary<NSString *, id> *)messageAtIndex:(NSInteger)index error:(NSError **)error {
    return [self readAtIndex:index error:error body:^id {
        id<MailMessage> message = [self->_messages objectAtIndex:(NSUInteger)index];
        return @{
            @"id": @(message.id),
            @"subject": message.subject ?: @"",
            @"sender": message.sender ?: @"",
            @"isRead": @(message.readStatus),
        };
    }];
}

@end
