#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Reads the files Claude Code keeps in ~/.claude/sessions, one JSON object per running process with its
// "pid" and a "status" of busy, idle or waiting. The format is not documented: it is only read, never written.
@interface ScreenISOClawdSessions : NSObject

@property(nonatomic, readonly, copy) NSString *directory;

// The real ~/.claude/sessions: inside the host's sandbox NSHomeDirectory() is the container, not the home.
+ (NSString *)defaultDirectory;

- (instancetype)initWithDirectory:(NSString *)directory NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// YES when at least one session file says "busy" and its process is still alive. A missing directory and
// unreadable or malformed files count as not busy and are logged once per distinct problem.
- (BOOL)isAnySessionBusy;

@end

NS_ASSUME_NONNULL_END
