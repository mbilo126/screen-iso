#import <ScreenSaver/ScreenSaver.h>

NS_ASSUME_NONNULL_BEGIN

// Clawd bouncing like the DVD logo over a centred clock. "Working…" under Clawd while a Claude Code session is
// busy, a sleep mark at its top right otherwise.
@interface ScreenISOClawdView : ScreenSaverView

@property(nonatomic) uint64_t animationSeed;
@property(nonatomic, copy) NSString *sessionsDirectory;
@property(nonatomic, getter=isWorking) BOOL working;

@property(nonatomic, readonly) CGFloat pixelUnit;
@property(nonatomic, readonly) CGFloat speed;
@property(nonatomic, readonly) NSRect bounceFrame;
@property(nonatomic, readonly) NSRect spriteFrame;
@property(nonatomic, readonly) NSRect labelFrame;
@property(nonatomic, readonly) NSRect sleepMarkFrame;
@property(nonatomic, readonly) NSRect clockFrame;

// Reads the session files on the calling thread and applies the result.
- (void)refreshSessionStateNow;

// Applies the deterministic animation state for `time` seconds since the origin.
- (void)applyAnimationStateAtTime:(NSTimeInterval)time;
- (NSPoint)bounceOriginAtTime:(NSTimeInterval)time;

@end

NS_ASSUME_NONNULL_END
