// rkurgent — Read and write Reminders directly through the private ReminderKit
// framework, including the urgent-alarm field
// isUrgentStateEnabledForCurrentUser, which public APIs do not expose.
//
// Communicate exclusively over XPC with the persistent remindd daemon. Do not
// launch Reminders.app, depend on a GUI session, or use AppleEvents, so the tool
// continues to work while the Mac is locked.
//
// Run as an .app bundle: a plain command-line executable cannot obtain
// kTCCServiceReminders authorization (requestFullAccess silently returns
// granted=0), after which remindd rejects the connection with NSCocoaErrorDomain
// 4097. remindd has
// com.apple.private.tcc.manager.check-by-audit-token: [kTCCServiceReminders]
// and checks authorization against the caller's audit token.
//
// Build: ./build.sh

#import <Foundation/Foundation.h>
#import <EventKit/EventKit.h>
#import <dlfcn.h>

#pragma mark - Private ReminderKit interface declarations

@interface REMObjectID : NSObject
@property(readonly) NSString *stringRepresentation;
@property(readonly) NSURL *urlRepresentation;
+ (instancetype)objectIDWithURL:(NSURL *)url;
@end

@interface REMAccountCapabilities : NSObject
@property(readonly) BOOL supportsUrgentAlarm;
@end

@interface REMAccount : NSObject
@property(readonly) NSString *displayName;
@property(readonly) long long type;
@property(readonly) REMAccountCapabilities *capabilities;
@end

@interface REMList : NSObject
@property(readonly) NSString *name;
@property(readonly) REMObjectID *objectID;
@property(readonly) REMAccount *account;
@end

@interface REMAlarmDateTrigger : NSObject
- (instancetype)initWithDateComponents:(NSDateComponents *)dc;
@property(readonly) NSDateComponents *dateComponents;
@end

@interface REMAlarm : NSObject
@property(readonly) id trigger;
@end

@interface REMUrgentAlarmContext : NSObject
@property(readonly) BOOL isUrgentStateEnabledForCurrentUser;
@end

@interface REMReminder : NSObject
@property(readonly) NSString *titleAsString;
@property(readonly) NSString *notesAsString;
@property(readonly) REMObjectID *objectID;
@property(readonly) REMList *list;
@property(readonly, getter=isCompleted) BOOL completed;
@property(readonly) NSDateComponents *dueDateComponents;
@property(readonly) NSArray *alarms;
@property(readonly) REMUrgentAlarmContext *urgentAlarmContext;
@end

@interface REMUrgentAlarmContextChangeItem : NSObject
@property(nonatomic) BOOL isUrgentStateEnabledForCurrentUser;
@end

@interface REMReminderChangeItem : NSObject
@property(readonly) REMObjectID *objectID;
@property(readonly) REMUrgentAlarmContextChangeItem *urgentAlarmContext;
@property(nonatomic, copy) NSString *titleAsString;
@property(nonatomic, copy) NSString *notesAsString;
@property(nonatomic, copy) NSDateComponents *dueDateComponents;
- (void)addAlarmWithTrigger:(id)trigger;
- (void)removeAllAlarms;
- (void)removeFromListAllowingUndo;
@end

@interface REMListChangeItem : NSObject
@end

@interface REMStore : NSObject
- (NSArray<REMList *> *)fetchListsForEventKitBridgingWithError:(NSError **)e;
- (REMList *)fetchDefaultListWithError:(NSError **)e;
- (NSArray<REMReminder *> *)fetchRemindersForEventKitBridgingWithListIDs:(NSArray *)ids
                                                                   error:(NSError **)e;
- (REMReminder *)fetchReminderWithObjectID:(REMObjectID *)oid error:(NSError **)e;
@end

@interface REMSaveRequest : NSObject
- (instancetype)initWithStore:(REMStore *)store;
- (REMListChangeItem *)updateList:(REMList *)list;
- (REMReminderChangeItem *)updateReminder:(REMReminder *)r;
- (REMReminderChangeItem *)addReminderWithTitle:(NSString *)title
                              toListChangeItem:(REMListChangeItem *)lci;
- (BOOL)saveSynchronouslyWithError:(NSError **)e;
@end

#pragma mark - Output

static void emit(NSDictionary *payload) {
  NSError *e = nil;
  NSData *d = [NSJSONSerialization dataWithJSONObject:payload
                                              options:NSJSONWritingPrettyPrinted |
                                                      NSJSONWritingSortedKeys
                                                error:&e];
  fwrite(d.bytes, 1, d.length, stdout);
  fputc('\n', stdout);
  fflush(stdout);
}

static int fail(NSString *code, NSString *msg) {
  emit(@{@"ok" : @NO, @"error_code" : code, @"error" : msg ?: @""});
  return 2;
}

static int failErr(NSString *code, NSError *e) {
  return fail(code, e.localizedDescription ?: e.description);
}

#pragma mark - Time

static NSCalendar *gregorian(void) {
  NSCalendar *c = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  c.timeZone = NSTimeZone.localTimeZone;
  return c;
}

// Reminders requires dueDateComponents to include calendar and timeZone;
// otherwise, it treats the value as a floating date.
static NSDateComponents *componentsForDate(NSDate *date) {
  NSCalendar *cal = gregorian();
  NSDateComponents *dc =
      [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                      NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
             fromDate:date];
  dc.calendar = cal;
  dc.timeZone = cal.timeZone;
  return dc;
}

static NSDate *parseISO8601(NSString *s) {
  NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
  f.formatOptions = NSISO8601DateFormatWithInternetDateTime;
  NSDate *d = [f dateFromString:s];
  if (d) return d;
  f.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
  return [f dateFromString:s];
}

static NSString *iso8601(NSDate *d) {
  if (!d) return nil;
  NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
  f.formatOptions = NSISO8601DateFormatWithInternetDateTime;
  f.timeZone = NSTimeZone.localTimeZone;
  return [f stringFromDate:d];
}

static NSDate *dateFromComponents(NSDateComponents *dc) {
  if (!dc) return nil;
  return [gregorian() dateFromComponents:dc];
}

#pragma mark - Arguments

static NSString *arg(NSDictionary *a, NSString *k) {
  id v = a[k];
  return [v isKindOfClass:NSString.class] ? v : nil;
}

#pragma mark - Query helpers

static NSArray<REMList *> *allLists(REMStore *store, NSError **e) {
  return [store fetchListsForEventKitBridgingWithError:e];
}

static REMList *resolveList(REMStore *store, NSString *wanted, NSError **e) {
  if (!wanted.length) return [store fetchDefaultListWithError:e];
  for (REMList *l in allLists(store, e)) {
    if ([l.name isEqualToString:wanted]) return l;
  }
  return nil;
}

static REMReminder *findByID(REMStore *store, NSString *idStr, NSError **e) {
  NSURL *u = [NSURL URLWithString:idStr];
  if (u) {
    REMObjectID *oid = [NSClassFromString(@"REMObjectID") objectIDWithURL:u];
    if (oid) {
      REMReminder *r = [store fetchReminderWithObjectID:oid error:e];
      if (r) return r;
    }
  }
  // Fall back to a full scan and compare stringRepresentation.
  NSArray *ids = [allLists(store, e) valueForKey:@"objectID"];
  if (!ids) return nil;
  for (REMReminder *r in [store fetchRemindersForEventKitBridgingWithListIDs:ids error:e]) {
    if ([r.objectID.stringRepresentation isEqualToString:idStr] ||
        [r.objectID.urlRepresentation.absoluteString isEqualToString:idStr])
      return r;
  }
  return nil;
}

static NSDictionary *describe(REMReminder *r) {
  NSMutableArray *alarms = [NSMutableArray array];
  for (REMAlarm *a in r.alarms) {
    id t = a.trigger;
    if ([t respondsToSelector:@selector(dateComponents)]) {
      NSDate *d = dateFromComponents([t dateComponents]);
      if (d) [alarms addObject:iso8601(d)];
    }
  }
  NSDate *due = dateFromComponents(r.dueDateComponents);
  return @{
    @"id" : r.objectID.urlRepresentation.absoluteString ?: r.objectID.stringRepresentation ?: @"",
    @"title" : r.titleAsString ?: @"",
    @"notes" : r.notesAsString ?: @"",
    @"list" : r.list.name ?: @"",
    @"account" : r.list.account.displayName ?: @"",
    @"account_supports_urgent" : @(r.list.account.capabilities.supportsUrgentAlarm),
    @"completed" : @(r.completed),
    @"due" : iso8601(due) ?: NSNull.null,
    @"alarms" : alarms,
    @"urgent" : @(r.urgentAlarmContext.isUrgentStateEnabledForCurrentUser),
  };
}

#pragma mark - Subcommands

static int cmdDoctor(REMStore *store) {
  EKAuthorizationStatus st = [EKEventStore authorizationStatusForEntityType:EKEntityTypeReminder];
  NSMutableDictionary *out = [@{
    @"ok" : @NO,
    @"tcc_status" : @(st),
    @"tcc_full_access" : @(st == EKAuthorizationStatusFullAccess),
    @"urgent_requires_ui" : @NO,
    @"urgent_field" : @"REMReminderChangeItem.urgentAlarmContext.isUrgentStateEnabledForCurrentUser",
  } mutableCopy];

  if (st != EKAuthorizationStatusFullAccess) {
    EKEventStore *ek = [[EKEventStore alloc] init];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [ek requestFullAccessToRemindersWithCompletion:^(BOOL granted, NSError *err) {
      dispatch_semaphore_signal(sem);
    }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 120ull * NSEC_PER_SEC));
    st = [EKEventStore authorizationStatusForEntityType:EKEntityTypeReminder];
    out[@"tcc_status"] = @(st);
    out[@"tcc_full_access"] = @(st == EKAuthorizationStatusFullAccess);
  }

  NSError *e = nil;
  NSArray<REMList *> *lists = allLists(store, &e);
  if (!lists) {
    out[@"error_code"] = @"remindd_unreachable";
    out[@"error"] = e.localizedDescription ?: @"";
    out[@"hint"] = @"Reminders access has not been granted. Run doctor once while the Mac is "
                    "unlocked to complete authorization; the permission prompt cannot appear "
                    "on the lock screen.";
    emit(out);
    return 2;
  }

  NSMutableArray *ls = [NSMutableArray array];
  for (REMList *l in lists) {
    [ls addObject:@{
      @"name" : l.name ?: @"",
      @"account" : l.account.displayName ?: @"",
      @"supports_urgent" : @(l.account.capabilities.supportsUrgentAlarm),
    }];
  }
  REMList *def = [store fetchDefaultListWithError:&e];
  out[@"ok"] = @YES;
  out[@"lists"] = ls;
  out[@"default_list"] = def.name ?: @"";
  out[@"reminderkit"] = @"ok";
  emit(out);
  return 0;
}

static int cmdLists(REMStore *store) {
  NSError *e = nil;
  NSArray<REMList *> *lists = allLists(store, &e);
  if (!lists) return failErr(@"remindd_unreachable", e);
  NSMutableArray *ls = [NSMutableArray array];
  for (REMList *l in lists)
    [ls addObject:@{
      @"name" : l.name ?: @"",
      @"account" : l.account.displayName ?: @"",
      @"supports_urgent" : @(l.account.capabilities.supportsUrgentAlarm),
    }];
  emit(@{@"ok" : @YES, @"lists" : ls});
  return 0;
}

static int cmdCreate(REMStore *store, NSDictionary *a) {
  NSString *title = arg(a, @"--title");
  if (!title.length) return fail(@"missing_title", @"--title is required");

  NSDate *due = nil;
  if (arg(a, @"--due")) {
    due = parseISO8601(arg(a, @"--due"));
    if (!due)
      return fail(@"bad_due",
                  @"--due must be an ISO 8601 value with a UTC offset, for example "
                   "2026-07-25T09:30:00+08:00");
  } else if (arg(a, @"--minutes")) {
    double m = arg(a, @"--minutes").doubleValue;
    if (m <= 0) return fail(@"bad_minutes", @"--minutes must be greater than 0");
    due = [NSDate dateWithTimeIntervalSinceNow:m * 60.0];
  }
  BOOL urgent = ![arg(a, @"--urgent") isEqualToString:@"off"];
  if (urgent && !due)
    return fail(@"urgent_needs_time",
                @"An urgent alarm requires a trigger time; provide --due or --minutes");
  if (due && [due timeIntervalSinceNow] <= 0)
    return fail(@"due_in_past", @"The trigger time must be in the future");

  NSError *e = nil;
  REMList *list = resolveList(store, arg(a, @"--list"), &e);
  if (!list) return fail(@"list_not_found", arg(a, @"--list") ?: @"Could not get the default list");
  if (urgent && !list.account.capabilities.supportsUrgentAlarm)
    return fail(@"urgent_unsupported",
                [NSString stringWithFormat:@"Account %@ does not support urgent alarms",
                                           list.account.displayName]);

  REMSaveRequest *sr = [[NSClassFromString(@"REMSaveRequest") alloc] initWithStore:store];
  REMListChangeItem *lci = [sr updateList:list];
  REMReminderChangeItem *ci = [sr addReminderWithTitle:title toListChangeItem:lci];
  if (!ci) return fail(@"create_failed", @"addReminderWithTitle returned nil");

  if (arg(a, @"--notes")) ci.notesAsString = arg(a, @"--notes");
  if (due) {
    NSDateComponents *dc = componentsForDate(due);
    ci.dueDateComponents = dc;
    REMAlarmDateTrigger *trigger =
        [[NSClassFromString(@"REMAlarmDateTrigger") alloc] initWithDateComponents:dc];
    [ci addAlarmWithTrigger:trigger];
  }
  if (urgent) ci.urgentAlarmContext.isUrgentStateEnabledForCurrentUser = YES;

  NSString *newID = ci.objectID.urlRepresentation.absoluteString ?: ci.objectID.stringRepresentation;
  if (![sr saveSynchronouslyWithError:&e]) return failErr(@"save_failed", e);

  // Verify by fetching again, confirming persisted state rather than in-memory state.
  REMReminder *saved = findByID(store, newID, &e);
  if (!saved) return fail(@"verify_failed", @"Failed to read the reminder back by ID after saving");
  NSDictionary *d = describe(saved);
  BOOL urgentOK = !urgent || [d[@"urgent"] boolValue];
  NSMutableDictionary *out = [d mutableCopy];
  out[@"ok"] = @(urgentOK);
  out[@"verified_urgent"] = @([d[@"urgent"] boolValue]);
  if (!urgentOK) {
    out[@"error_code"] = @"urgent_not_applied";
    out[@"error"] = @"The reminder was created, but urgent remained false when read back";
  }
  emit(out);
  return urgentOK ? 0 : 2;
}

static int cmdInspect(REMStore *store, NSDictionary *a) {
  NSString *rid = arg(a, @"--id");
  if (!rid.length) return fail(@"missing_id", @"--id is required");
  NSError *e = nil;
  REMReminder *r = findByID(store, rid, &e);
  if (!r) return fail(@"not_found", rid);
  NSMutableDictionary *out = [describe(r) mutableCopy];
  out[@"ok"] = @YES;
  emit(out);
  return 0;
}

static int cmdSetUrgent(REMStore *store, NSDictionary *a) {
  NSString *rid = arg(a, @"--id");
  if (!rid.length) return fail(@"missing_id", @"--id is required");
  BOOL on = ![arg(a, @"--off") isEqualToString:@"1"];
  NSError *e = nil;
  REMReminder *r = findByID(store, rid, &e);
  if (!r) return fail(@"not_found", rid);
  if (on && !r.list.account.capabilities.supportsUrgentAlarm)
    return fail(@"urgent_unsupported", r.list.account.displayName ?: @"");
  if (on && r.alarms.count == 0)
    return fail(@"urgent_needs_time",
                @"This reminder has no alarm trigger time, so the urgent alarm will not sound");

  REMSaveRequest *sr = [[NSClassFromString(@"REMSaveRequest") alloc] initWithStore:store];
  REMReminderChangeItem *ci = [sr updateReminder:r];
  ci.urgentAlarmContext.isUrgentStateEnabledForCurrentUser = on;
  if (![sr saveSynchronouslyWithError:&e]) return failErr(@"save_failed", e);

  REMReminder *after = findByID(store, rid, &e);
  if (!after) return fail(@"verify_failed", rid);
  BOOL now = after.urgentAlarmContext.isUrgentStateEnabledForCurrentUser;
  NSMutableDictionary *out = [describe(after) mutableCopy];
  out[@"ok"] = @(now == on);
  if (now != on) out[@"error_code"] = @"urgent_not_applied";
  emit(out);
  return (now == on) ? 0 : 2;
}

static int cmdDelete(REMStore *store, NSDictionary *a) {
  NSString *rid = arg(a, @"--id");
  if (!rid.length) return fail(@"missing_id", @"--id is required");
  NSError *e = nil;
  REMReminder *r = findByID(store, rid, &e);
  if (!r) return fail(@"not_found", rid);

  NSString *expect = arg(a, @"--expected-title");
  if (expect.length && ![r.titleAsString isEqualToString:expect])
    return fail(@"title_mismatch",
                [NSString stringWithFormat:@"Expected %@, got %@", expect, r.titleAsString]);

  NSDictionary *before = describe(r);
  REMSaveRequest *sr = [[NSClassFromString(@"REMSaveRequest") alloc] initWithStore:store];
  REMReminderChangeItem *ci = [sr updateReminder:r];
  [ci removeFromListAllowingUndo];
  if (![sr saveSynchronouslyWithError:&e]) return failErr(@"save_failed", e);

  REMReminder *gone = findByID(store, rid, &e);
  emit(@{@"ok" : @(gone == nil), @"deleted" : before, @"still_present" : @(gone != nil)});
  return gone ? 2 : 0;
}

#pragma mark - main

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc < 2) {
      fprintf(stderr,
              "Usage: rkurgent <doctor|lists|create|inspect|set-urgent|delete> [options]\n"
              "  doctor\n"
              "  lists\n"
              "  create --title T (--due ISO8601 | --minutes N) [--notes N] [--list L] [--urgent off]\n"
              "  inspect --id ID\n"
              "  set-urgent --id ID [--off 1]\n"
              "  delete --id ID [--expected-title T]\n");
      return 64;
    }
    NSString *cmd = [NSString stringWithUTF8String:argv[1]];
    NSMutableDictionary *a = [NSMutableDictionary dictionary];
    for (int i = 2; i < argc - 1; i++) {
      NSString *k = [NSString stringWithUTF8String:argv[i]];
      if ([k hasPrefix:@"--"]) a[k] = [NSString stringWithUTF8String:argv[++i]];
    }

    if (!dlopen("/System/Library/PrivateFrameworks/ReminderKit.framework/ReminderKit", RTLD_NOW))
      return fail(@"reminderkit_missing", [NSString stringWithUTF8String:dlerror() ?: "dlopen failed"]);

    REMStore *store = [[NSClassFromString(@"REMStore") alloc] init];
    if (!store) return fail(@"store_init_failed", @"Failed to initialize REMStore");

    if ([cmd isEqualToString:@"doctor"]) return cmdDoctor(store);
    if ([cmd isEqualToString:@"lists"]) return cmdLists(store);
    if ([cmd isEqualToString:@"create"]) return cmdCreate(store, a);
    if ([cmd isEqualToString:@"inspect"]) return cmdInspect(store, a);
    if ([cmd isEqualToString:@"set-urgent"]) return cmdSetUrgent(store, a);
    if ([cmd isEqualToString:@"delete"]) return cmdDelete(store, a);
    return fail(@"unknown_command", cmd);
  }
}
