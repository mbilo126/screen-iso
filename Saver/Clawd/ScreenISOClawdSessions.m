#import "ScreenISOClawdSessions.h"

#import <errno.h>
#import <os/log.h>
#import <pwd.h>
#import <signal.h>
#import <unistd.h>

static NSString *const kBusyStatus = @"busy";

static os_log_t SessionsLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("it.yellowtech.screeniso.clawd", "sessions");
    });
    return log;
}

static BOOL IsProcessAlive(pid_t pid) {
    if (pid <= 0) {
        return NO;
    }
    // The sandbox may refuse the probe with EPERM, which the kernel only reports for a process that exists.
    return kill(pid, 0) == 0 || errno == EPERM;
}

@interface ScreenISOClawdSessions ()
@property(nonatomic, copy, nullable) NSString *lastProblem;
@end

@implementation ScreenISOClawdSessions

+ (NSString *)defaultDirectory {
    struct passwd *entry = getpwuid(getuid());
    NSString *home = (entry != NULL && entry->pw_dir != NULL) ? @(entry->pw_dir) : NSHomeDirectory();
    return [home stringByAppendingPathComponent:@".claude/sessions"];
}

- (instancetype)initWithDirectory:(NSString *)directory {
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _directory = [directory copy];
    return self;
}

- (BOOL)isAnySessionBusy {
    NSError *error = nil;
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.directory
                                                                                     error:&error];
    if (names == nil) {
        [self reportProblem:[NSString stringWithFormat:@"directory_unreadable path=%@ error=%@", self.directory,
                                                       error.localizedDescription]];
        return NO;
    }

    NSMutableArray<NSString *> *problems = [NSMutableArray array];
    BOOL busy = NO;
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
        if (![name.pathExtension isEqualToString:@"json"]) {
            continue;
        }
        NSString *path = [self.directory stringByAppendingPathComponent:name];
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        if (data == nil) {
            [problems addObject:[NSString stringWithFormat:@"session_unreadable file=%@", name]];
            continue;
        }
        id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
        if (![object isKindOfClass:[NSDictionary class]]) {
            // Claude Code may be rewriting the file: the next poll reads it again.
            [problems addObject:[NSString stringWithFormat:@"session_malformed file=%@", name]];
            continue;
        }
        NSDictionary *session = object;
        id status = session[@"status"];
        id pid = session[@"pid"];
        if (![status isKindOfClass:[NSString class]] || ![status isEqualToString:kBusyStatus]) {
            continue;
        }
        if (![pid isKindOfClass:[NSNumber class]]) {
            [problems addObject:[NSString stringWithFormat:@"session_without_pid file=%@", name]];
            continue;
        }
        if (IsProcessAlive([pid intValue])) {
            busy = YES;
            break;
        }
    }
    [self reportProblem:problems.count > 0 ? [problems componentsJoinedByString:@" "] : nil];
    return busy;
}

// Polled every few seconds: the same problem is logged once, not on every poll.
- (void)reportProblem:(nullable NSString *)problem {
    if (problem == self.lastProblem || [problem isEqualToString:self.lastProblem]) {
        return;
    }
    self.lastProblem = problem;
    if (problem != nil) {
        os_log_error(SessionsLog(), "claude_sessions_problem %{public}@", problem);
    }
}

@end
