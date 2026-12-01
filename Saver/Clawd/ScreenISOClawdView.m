#import "ScreenISOClawdView.h"

#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <os/log.h>
#import <stdlib.h>

#import "ScreenISOClawdSessions.h"

static NSString *const kWorkingText = @" Working…";

// The sleep mark grows from z to zz to zzz, each letter larger and higher than the one before.
static NSString *const kSleepLetter = @"z";
static const NSInteger kSleepLetterCount = 3;
static const CGFloat kSleepLetterSizes[] = {2.0, 2.6, 3.2};
static const CGFloat kSleepLetterBaselines[] = {0.0, 1.2, 2.6};
static const NSTimeInterval kSleepStepInterval = 0.6;

// Claude Code's spinner glyphs on macOS, played forwards and then backwards.
static NSString *const kSpinnerGlyphs[] = {@"·", @"✢", @"✳", @"✶", @"✻", @"✽"};
static const NSInteger kSpinnerGlyphCount = sizeof(kSpinnerGlyphs) / sizeof(kSpinnerGlyphs[0]);
static const NSTimeInterval kSpinnerStepInterval = 0.12;

static NSString *const kWillStopNotification = @"com.apple.screensaver.willstop";

static const NSTimeInterval kFrameInterval = 1.0 / 60.0;
static const NSTimeInterval kClockCheckInterval = 1.0;
static const NSTimeInterval kSessionPollInterval = 2.0;

// Sprite cell width as a share of the shorter screen side, and distance travelled per second as a share of the
// diagonal.
static const CGFloat kUnitShare = 0.011;
static const CGFloat kPreviewUnitShare = 0.02;
static const CGFloat kSpeedShare = 0.06;

// The legacyScreenSaver host reports isPreview unreliably, so preview is inferred from size.
static const CGFloat kPreviewMaxWidth = 400.0;
static const CGFloat kPreviewMaxHeight = 300.0;

// Clawd as Claude Code draws it with quadrant blocks: 16 columns by 5 rows, each cell twice as tall as wide.
static const NSInteger kSpriteColumns = 16;
static const NSInteger kSpriteRows = 5;

typedef struct {
    NSInteger row;
    NSInteger first;
    NSInteger last;
} SpriteRun;

static const SpriteRun kSpriteRuns[] = {
    {0, 2, 13}, {1, 2, 3}, {1, 5, 10}, {1, 12, 13}, {2, 0, 15},
    {3, 2, 13}, {4, 3, 3}, {4, 5, 5},  {4, 10, 10}, {4, 12, 12},
};
static const NSInteger kEyeRow = 1;
static const NSInteger kEyeColumns[] = {4, 11};

static NSInteger gLiveInstances = 0;

static os_log_t ClawdLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("it.yellowtech.screeniso.clawd", "lifecycle");
    });
    return log;
}

static BOOL IsPreviewSized(NSSize size) {
    return size.width < kPreviewMaxWidth || size.height < kPreviewMaxHeight;
}

static NSColor *SRGB(CGFloat red, CGFloat green, CGFloat blue) {
    return [NSColor colorWithSRGBRed:red / 255.0 green:green / 255.0 blue:blue / 255.0 alpha:1.0];
}

static NSColor *BackgroundColor(void) {
    return SRGB(20.0, 20.0, 19.0);
}

static NSColor *CreamColor(void) {
    return SRGB(250.0, 249.0, 245.0);
}

static NSColor *WhiteColor(void) {
    return SRGB(255.0, 255.0, 255.0);
}

static NSColor *ClawdColor(void) {
    return SRGB(217.0, 119.0, 87.0);
}

// Floors to a device pixel, so a snapped position never moves past the value it came from.
static CGFloat Snap(CGFloat value, CGFloat scale) {
    return floor(value * scale) / scale;
}

static uint64_t SplitMix64(uint64_t *state) {
    uint64_t z = (*state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

static CGFloat UnitFromBits(uint64_t bits) {
    return (CGFloat)(bits >> 11) / (CGFloat)(1ULL << 53);
}

// A point moving at constant speed along a segment of length `range` and turning back at both ends.
static CGFloat Bounce(CGFloat distance, CGFloat range) {
    CGFloat period = 2.0 * range;
    CGFloat phase = fmod(distance, period);
    if (phase < 0.0) {
        phase += period;
    }
    return phase <= range ? phase : period - phase;
}

static CGFloat AxisPosition(CGFloat startFraction, CGFloat travelled, CGFloat length, CGFloat extent) {
    CGFloat range = length - extent;
    if (range <= 0.0) {
        return range / 2.0;
    }
    return Bounce(startFraction * range + travelled, range);
}

static NSInteger SleepLettersAtTime(NSTimeInterval time) {
    NSInteger step = (NSInteger)floor(MAX(time, 0.0) / kSleepStepInterval);
    return step % kSleepLetterCount + 1;
}

static NSInteger SpinnerGlyphAtTime(NSTimeInterval time) {
    NSInteger step = (NSInteger)floor(MAX(time, 0.0) / kSpinnerStepInterval) % (2 * kSpinnerGlyphCount);
    return step < kSpinnerGlyphCount ? step : 2 * kSpinnerGlyphCount - 1 - step;
}

// SF Pro Expanded Thin: wide, light figures with a digital look.
static NSFont *ClockFont(CGFloat size) {
    NSFont *base = [NSFont systemFontOfSize:size weight:NSFontWeightThin width:NSFontWidthExpanded];
    // Tabular figures: the time keeps its width from one minute to the next.
    NSFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorByAddingAttributes:@{
        NSFontFeatureSettingsAttribute : @[ @{
            NSFontFeatureTypeIdentifierKey : @(kNumberSpacingType),
            NSFontFeatureSelectorIdentifierKey : @(kMonospacedNumbersSelector),
        } ],
    }];
    return [NSFont fontWithDescriptor:descriptor size:size] ?: base;
}

static id CreateImage(NSSize size, CGFloat scale, void (^draw)(void)) {
    size_t width = (size_t)ceil(size.width * scale);
    size_t height = (size_t)ceil(size.height * scale);
    if (width == 0 || height == 0) {
        return nil;
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, colorSpace,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) {
        return nil;
    }
    CGContextScaleCTM(context, scale, scale);
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:context flipped:NO]];
    draw();
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    return CFBridgingRelease(image);
}

static id CreateSpriteImage(CGFloat unit, CGFloat scale) {
    CGFloat cellHeight = 2.0 * unit;
    return CreateImage(NSMakeSize((CGFloat)kSpriteColumns * unit, (CGFloat)kSpriteRows * cellHeight), scale, ^{
        [ClawdColor() setFill];
        for (size_t index = 0; index < sizeof(kSpriteRuns) / sizeof(kSpriteRuns[0]); index++) {
            SpriteRun run = kSpriteRuns[index];
            NSRectFill(NSMakeRect((CGFloat)run.first * unit, (CGFloat)(kSpriteRows - 1 - run.row) * cellHeight,
                                  (CGFloat)(run.last - run.first + 1) * unit, cellHeight));
        }
        // The eyes are filled, not left transparent: they stay dark while Clawd crosses the clock.
        [BackgroundColor() setFill];
        for (size_t index = 0; index < sizeof(kEyeColumns) / sizeof(kEyeColumns[0]); index++) {
            NSRectFill(NSMakeRect((CGFloat)kEyeColumns[index] * unit, (CGFloat)(kSpriteRows - 1 - kEyeRow) * cellHeight,
                                  unit, cellHeight));
        }
    });
}

@interface ScreenISOClawdView ()
@property(nonatomic, strong, nullable) NSTimer *redrawTimer;
@property(nonatomic, strong) NSDateFormatter *timeFormatter;
@property(nonatomic, strong) NSMutableArray<id<NSObject>> *distributedObservers;
@property(nonatomic) BOOL redrawLoopActive;
@property(nonatomic) BOOL sceneReady;
@property(nonatomic) BOOL sceneSuspended;
@property(nonatomic) NSSize builtSize;
@property(nonatomic) CGFloat builtScale;
@property(nonatomic) CFTimeInterval timeOrigin;

@property(nonatomic, strong) ScreenISOClawdSessions *sessions;
@property(nonatomic, strong) dispatch_queue_t sessionQueue;
@property(nonatomic) BOOL pollInFlight;
@property(nonatomic) CFTimeInterval lastPoll;

@property(nonatomic, strong, nullable) CALayer *clockLayer;
@property(nonatomic, strong, nullable) CALayer *moverLayer;
@property(nonatomic, strong, nullable) CALayer *spriteLayer;
@property(nonatomic, strong, nullable) CALayer *labelLayer;
@property(nonatomic, strong, nullable) CALayer *sleepLayer;

@property(nonatomic, readwrite) CGFloat pixelUnit;
@property(nonatomic, readwrite) CGFloat speed;
@property(nonatomic) NSSize boxSize;
@property(nonatomic) NSRect spriteRect;
@property(nonatomic) NSRect labelRect;
@property(nonatomic) NSRect sleepRect;
@property(nonatomic) NSPoint currentOrigin;
@property(nonatomic) NSTimeInterval lastAppliedTime;

@property(nonatomic, strong, nullable) NSFont *labelFont;
@property(nonatomic) CGFloat glyphSlotWidth;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *labelImages;
@property(nonatomic) NSInteger labelGlyphIndex;

@property(nonatomic, copy) NSArray<NSFont *> *sleepFonts;
@property(nonatomic, copy) NSArray<NSValue *> *sleepBaselines;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *sleepImages;
@property(nonatomic) NSInteger sleepLetters;

@property(nonatomic, strong, nullable) NSFont *clockFont;
@property(nonatomic, copy, nullable) NSString *clockString;
@property(nonatomic) CFTimeInterval lastClockCheck;
@property(nonatomic, strong, nullable) NSDate *clockDate;
@end

@implementation ScreenISOClawdView

- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)isPreview {
    self = [super initWithFrame:frame isPreview:isPreview];
    if (self == nil) {
        return nil;
    }

    self.animationTimeInterval = 1.0;
    self.wantsLayer = YES;
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawOnSetNeedsDisplay;
    self.layer.backgroundColor = BackgroundColor().CGColor;

    _timeFormatter = [[NSDateFormatter alloc] init];
    _timeFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"it_IT"];
    _timeFormatter.timeZone = [NSTimeZone localTimeZone];
    _timeFormatter.dateFormat = @"HH:mm";

    _labelImages = [NSMutableDictionary dictionary];
    _labelGlyphIndex = -1;
    _sleepFonts = @[];
    _sleepBaselines = @[];
    _sleepImages = [NSMutableDictionary dictionary];
    _animationSeed = ((uint64_t)arc4random() << 32) | (uint64_t)arc4random();
    _timeOrigin = CACurrentMediaTime();
    _sessionQueue = dispatch_queue_create("it.yellowtech.screeniso.clawd.sessions", DISPATCH_QUEUE_SERIAL);
    _sessions = [[ScreenISOClawdSessions alloc] initWithDirectory:[ScreenISOClawdSessions defaultDirectory]];
    _working = [self readSessions:_sessions];

    _distributedObservers = [NSMutableArray array];
    [self registerDistributedObservers];
    _sceneReady = YES;
    [self rebuildScene];

    gLiveInstances += 1;
    os_log_info(ClawdLog(), "clawd_init width=%.0f height=%.0f working=%d live_instances=%ld", frame.size.width,
                frame.size.height, _working, (long)gLiveInstances);
    return self;
}

- (void)dealloc {
    [_redrawTimer invalidate];
    NSDistributedNotificationCenter *center = [NSDistributedNotificationCenter defaultCenter];
    for (id<NSObject> observer in _distributedObservers) {
        [center removeObserver:observer];
    }
    gLiveInstances -= 1;
    os_log_info(ClawdLog(), "clawd_dealloc live_instances=%ld", (long)gLiveInstances);
}

- (BOOL)isOpaque {
    return YES;
}

- (BOOL)wantsUpdateLayer {
    return YES;
}

- (void)updateLayer {
    self.layer.backgroundColor = BackgroundColor().CGColor;
}

- (void)drawRect:(NSRect)dirtyRect {
    [BackgroundColor() setFill];
    NSRectFill(dirtyRect);
}

- (BOOL)hasConfigureSheet {
    return NO;
}

- (nullable NSWindow *)configureSheet {
    return nil;
}

#pragma mark - Animation lifecycle

- (void)startAnimation {
    if (self.redrawLoopActive) {
        return;
    }
    if (self.sceneSuspended) {
        self.sceneSuspended = NO;
        [self rebuildScene];
    }
    [super startAnimation];
    self.redrawLoopActive = YES;
    [self pollSessions];
    [self startRedrawTimer];
    os_log_info(ClawdLog(), "clawd_start_animation has_window=%d live_instances=%ld", self.window != nil,
                (long)gLiveInstances);
}

- (void)stopAnimation {
    [self stopRedrawTimer];
    if (!self.redrawLoopActive) {
        return;
    }
    self.redrawLoopActive = NO;
    [super stopAnimation];
    os_log_info(ClawdLog(), "clawd_stop_animation");
}

- (void)animateOneFrame {
    // Frames are driven by redrawTimer: the host's animateOneFrame cadence is not reliable.
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window == nil) {
        [self stopRedrawTimer];
    } else if (self.redrawLoopActive && self.redrawTimer == nil) {
        [self startRedrawTimer];
    }
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    if (self.sceneReady && [self renderScale] != self.builtScale) {
        [self rebuildScene];
    }
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    if (self.sceneReady && !NSEqualSizes(newSize, self.builtSize)) {
        [self rebuildScene];
    }
}

- (void)startRedrawTimer {
    [self.redrawTimer invalidate];
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:kFrameInterval
                                            repeats:YES
                                              block:^(NSTimer *firedTimer) {
                                                  ScreenISOClawdView *strongSelf = weakSelf;
                                                  if (strongSelf == nil) {
                                                      [firedTimer invalidate];
                                                      return;
                                                  }
                                                  [strongSelf tick];
                                              }];
    timer.tolerance = 0.002;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.redrawTimer = timer;
}

- (void)stopRedrawTimer {
    [self.redrawTimer invalidate];
    self.redrawTimer = nil;
}

- (void)tick {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - self.lastPoll >= kSessionPollInterval) {
        [self pollSessions];
    }
    [self applyAnimationStateAtTime:now - self.timeOrigin];
}

#pragma mark - Host workarounds

- (void)registerDistributedObservers {
    __weak typeof(self) weakSelf = self;
    id<NSObject> willStop =
        [[NSDistributedNotificationCenter defaultCenter] addObserverForName:kWillStopNotification
                                                                     object:nil
                                                                      queue:[NSOperationQueue mainQueue]
                                                                 usingBlock:^(NSNotification *note) {
                                                                     [weakSelf screenSaverWillStop:note];
                                                                 }];
    [self.distributedObservers addObject:willStop];
}

// Since macOS 14 the host often skips stopAnimation and keeps instances alive after the saver stops (see
// ScreenISOSaverView): every instance stops its timer and drops its layers here, and rebuilds on the next start.
- (void)screenSaverWillStop:(nullable NSNotification *)note {
    os_log_info(ClawdLog(), "clawd_will_stop_received animating=%d live_instances=%ld", self.redrawLoopActive,
                (long)gLiveInstances);
    [self stopAnimation];
    self.sceneSuspended = YES;
    [self rebuildScene];
}

#pragma mark - Claude Code sessions

- (NSString *)sessionsDirectory {
    return self.sessions.directory;
}

- (void)setSessionsDirectory:(NSString *)sessionsDirectory {
    self.sessions = [[ScreenISOClawdSessions alloc] initWithDirectory:sessionsDirectory];
    [self refreshSessionStateNow];
}

- (BOOL)readSessions:(ScreenISOClawdSessions *)sessions {
    __block BOOL busy = NO;
    dispatch_sync(self.sessionQueue, ^{
        busy = [sessions isAnySessionBusy];
    });
    return busy;
}

- (void)refreshSessionStateNow {
    self.working = [self readSessions:self.sessions];
}

- (void)pollSessions {
    self.lastPoll = CACurrentMediaTime();
    if (self.pollInFlight) {
        return;
    }
    self.pollInFlight = YES;
    ScreenISOClawdSessions *sessions = self.sessions;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.sessionQueue, ^{
        BOOL busy = [sessions isAnySessionBusy];
        dispatch_async(dispatch_get_main_queue(), ^{
            ScreenISOClawdView *strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            strongSelf.pollInFlight = NO;
            if (strongSelf.sessions == sessions && busy != strongSelf.working) {
                os_log_info(ClawdLog(), "clawd_working_changed working=%d", busy);
                strongSelf.working = busy;
            }
        });
    });
}

- (void)setWorking:(BOOL)working {
    _working = working;
    if (self.moverLayer == nil) {
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.labelLayer.hidden = !working;
    self.sleepLayer.hidden = working;
    if (working) {
        [self updateLabelAtTime:self.lastAppliedTime];
    } else {
        [self updateSleepMarkAtTime:self.lastAppliedTime];
    }
    [CATransaction commit];
}

#pragma mark - Scene

- (CGFloat)renderScale {
    CGFloat scale = self.window.backingScaleFactor;
    if (scale <= 0.0) {
        scale = [NSScreen mainScreen].backingScaleFactor;
    }
    return scale > 0.0 ? scale : 2.0;
}

- (void)rebuildScene {
    NSSize size = self.bounds.size;
    CGFloat scale = [self renderScale];
    self.builtSize = size;
    self.builtScale = scale;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.clockLayer removeFromSuperlayer];
    [self.moverLayer removeFromSuperlayer];
    self.clockLayer = nil;
    self.moverLayer = nil;
    self.spriteLayer = nil;
    self.labelLayer = nil;
    self.sleepLayer = nil;
    [self.labelImages removeAllObjects];
    self.labelGlyphIndex = -1;
    [self.sleepImages removeAllObjects];
    self.sleepLetters = 0;
    self.clockString = nil;

    CALayer *root = self.layer;
    if (self.sceneSuspended || root == nil || size.width < 1.0 || size.height < 1.0) {
        self.pixelUnit = 0.0;
        self.boxSize = NSZeroSize;
        [CATransaction commit];
        return;
    }
    root.backgroundColor = BackgroundColor().CGColor;

    CGFloat share = IsPreviewSized(size) ? kPreviewUnitShare : kUnitShare;
    CGFloat unit = MAX(Snap(MIN(size.width, size.height) * share, scale), 1.0 / scale);
    self.pixelUnit = unit;
    self.speed = hypot(size.width, size.height) * kSpeedShare;
    self.clockFont = ClockFont(MAX(floor(MIN(size.height * 0.2, size.width * 0.13)), 1.0));

    NSFont *labelFont = [NSFont monospacedSystemFontOfSize:unit * 2.0 weight:NSFontWeightMedium];
    NSDictionary *labelAttributes = @{NSFontAttributeName : labelFont};
    CGFloat slotWidth = 0.0;
    CGFloat labelHeight = 0.0;
    for (NSInteger index = 0; index < kSpinnerGlyphCount; index++) {
        NSSize glyphSize = [kSpinnerGlyphs[index] sizeWithAttributes:labelAttributes];
        slotWidth = MAX(slotWidth, glyphSize.width);
        labelHeight = MAX(labelHeight, glyphSize.height);
    }
    NSSize textSize = [kWorkingText sizeWithAttributes:labelAttributes];
    labelHeight = MAX(labelHeight, textSize.height);
    self.labelFont = labelFont;
    self.glyphSlotWidth = ceil(slotWidth);
    NSSize labelSize = NSMakeSize(ceil(self.glyphSlotWidth + textSize.width), ceil(labelHeight));

    // Letters laid out once on their baselines; the image keeps room for all three in every phase.
    CGFloat markPadding = ceil(unit * 0.3);
    NSMutableArray<NSFont *> *sleepFonts = [NSMutableArray array];
    NSMutableArray<NSValue *> *sleepBaselines = [NSMutableArray array];
    CGFloat letterX = 0.0;
    CGFloat markTop = 0.0;
    for (NSInteger index = 0; index < kSleepLetterCount; index++) {
        NSFont *font = [NSFont monospacedSystemFontOfSize:unit * kSleepLetterSizes[index] weight:NSFontWeightBold];
        CGFloat baseline = markPadding + kSleepLetterBaselines[index] * unit;
        [sleepFonts addObject:font];
        [sleepBaselines addObject:[NSValue valueWithPoint:NSMakePoint(letterX, baseline)]];
        letterX += [kSleepLetter sizeWithAttributes:@{NSFontAttributeName : font}].width + 0.2 * unit;
        markTop = MAX(markTop, baseline + font.xHeight);
    }
    self.sleepFonts = sleepFonts;
    self.sleepBaselines = sleepBaselines;
    NSSize markSize = NSMakeSize(ceil(letterX), ceil(markTop + markPadding));

    // Label below Clawd, sleep mark over its top-right corner. The box keeps room for both, so it bounces with
    // the same size whatever Claude is doing.
    CGFloat spriteWidth = (CGFloat)kSpriteColumns * unit;
    NSRect label = NSMakeRect(Snap((spriteWidth - labelSize.width) / 2.0, scale), 0.0, labelSize.width,
                              labelSize.height);
    NSRect sprite = NSMakeRect(0.0, NSMaxY(label) + unit, spriteWidth, (CGFloat)kSpriteRows * 2.0 * unit);
    NSRect mark = NSMakeRect(NSMinX(sprite) + 14.4 * unit, Snap(NSMaxY(sprite) - 1.0 * unit - markPadding, scale),
                             markSize.width, markSize.height);
    NSRect box = NSUnionRect(NSUnionRect(label, sprite), mark);
    self.labelRect = NSOffsetRect(label, -NSMinX(box), -NSMinY(box));
    self.spriteRect = NSOffsetRect(sprite, -NSMinX(box), -NSMinY(box));
    self.sleepRect = NSOffsetRect(mark, -NSMinX(box), -NSMinY(box));
    self.boxSize = NSMakeSize(ceil(NSWidth(box)), ceil(NSHeight(box)));

    CALayer *clock = [CALayer layer];
    clock.contentsScale = scale;

    CALayer *mover = [CALayer layer];
    mover.anchorPoint = CGPointZero;
    mover.bounds = CGRectMake(0.0, 0.0, self.boxSize.width, self.boxSize.height);

    CALayer *spriteLayer = [CALayer layer];
    spriteLayer.frame = self.spriteRect;
    spriteLayer.contents = CreateSpriteImage(unit, scale);
    spriteLayer.contentsScale = scale;

    CALayer *labelLayer = [CALayer layer];
    labelLayer.frame = self.labelRect;
    labelLayer.contentsScale = scale;

    CALayer *sleepLayer = [CALayer layer];
    sleepLayer.frame = self.sleepRect;
    sleepLayer.contentsScale = scale;

    [mover addSublayer:spriteLayer];
    [mover addSublayer:labelLayer];
    [mover addSublayer:sleepLayer];
    [root addSublayer:clock];
    [root addSublayer:mover];
    self.clockLayer = clock;
    self.moverLayer = mover;
    self.spriteLayer = spriteLayer;
    self.labelLayer = labelLayer;
    self.sleepLayer = sleepLayer;

    NSTimeInterval time = CACurrentMediaTime() - self.timeOrigin;
    self.currentOrigin = [self bounceOriginAtTime:time];
    mover.position = self.currentOrigin;
    [CATransaction commit];

    self.working = self.working;
    [self applyAnimationStateAtTime:time];
}

- (NSPoint)bounceOriginAtTime:(NSTimeInterval)time {
    NSSize size = self.builtSize;
    NSSize box = self.boxSize;
    CGFloat scale = self.builtScale > 0.0 ? self.builtScale : 2.0;
    uint64_t state = self.animationSeed;
    CGFloat startX = UnitFromBits(SplitMix64(&state));
    CGFloat startY = UnitFromBits(SplitMix64(&state));
    CGFloat signX = (SplitMix64(&state) & 1) ? 1.0 : -1.0;
    CGFloat signY = (SplitMix64(&state) & 1) ? 1.0 : -1.0;
    // Equal speed on both axes: Clawd always travels at 45 degrees, like the DVD logo.
    CGFloat axisSpeed = self.speed / M_SQRT2;
    CGFloat x = AxisPosition(startX, signX * axisSpeed * time, size.width, box.width);
    CGFloat y = AxisPosition(startY, signY * axisSpeed * time, size.height, box.height);
    return NSMakePoint(Snap(x, scale), Snap(y, scale));
}

- (void)setAnimationSeed:(uint64_t)animationSeed {
    _animationSeed = animationSeed;
    if (self.moverLayer != nil) {
        [self applyAnimationStateAtTime:self.lastAppliedTime];
    }
}

- (void)applyAnimationStateAtTime:(NSTimeInterval)time {
    self.lastAppliedTime = time;
    CALayer *mover = self.moverLayer;
    if (mover == nil) {
        return;
    }
    NSPoint origin = [self bounceOriginAtTime:time];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!NSEqualPoints(origin, self.currentOrigin)) {
        mover.position = origin;
        self.currentOrigin = origin;
    }
    if (self.working) {
        [self updateLabelAtTime:time];
    } else {
        [self updateSleepMarkAtTime:time];
    }
    [self updateClock];
    [CATransaction commit];
}

#pragma mark - Label

- (void)updateLabelAtTime:(NSTimeInterval)time {
    NSInteger glyph = SpinnerGlyphAtTime(time);
    if (glyph == self.labelGlyphIndex || self.labelLayer == nil) {
        return;
    }
    id image = self.labelImages[@(glyph)];
    if (image == nil) {
        image = [self createLabelImageWithGlyph:kSpinnerGlyphs[glyph]];
        if (image != nil) {
            self.labelImages[@(glyph)] = image;
        }
    }
    self.labelLayer.contents = image;
    self.labelGlyphIndex = glyph;
}

- (id)createLabelImageWithGlyph:(NSString *)glyph {
    NSDictionary *attributes = @{
        NSFontAttributeName : self.labelFont,
        NSForegroundColorAttributeName : ClawdColor(),
    };
    CGFloat slot = self.glyphSlotWidth;
    NSSize size = self.labelRect.size;
    return CreateImage(size, self.builtScale, ^{
        NSSize glyphSize = [glyph sizeWithAttributes:attributes];
        NSSize textSize = [kWorkingText sizeWithAttributes:attributes];
        [glyph drawAtPoint:NSMakePoint(floor((slot - glyphSize.width) / 2.0), floor((size.height - glyphSize.height) / 2.0))
            withAttributes:attributes];
        [kWorkingText drawAtPoint:NSMakePoint(slot, floor((size.height - textSize.height) / 2.0))
                   withAttributes:attributes];
    });
}

#pragma mark - Sleep mark

- (void)updateSleepMarkAtTime:(NSTimeInterval)time {
    NSInteger letters = SleepLettersAtTime(time);
    if (letters == self.sleepLetters || self.sleepLayer == nil) {
        return;
    }
    id image = self.sleepImages[@(letters)];
    if (image == nil) {
        image = [self createSleepImageWithLetters:letters];
        if (image != nil) {
            self.sleepImages[@(letters)] = image;
        }
    }
    self.sleepLayer.contents = image;
    self.sleepLetters = letters;
}

- (id)createSleepImageWithLetters:(NSInteger)letters {
    NSArray<NSFont *> *fonts = self.sleepFonts;
    NSArray<NSValue *> *baselines = self.sleepBaselines;
    return CreateImage(self.sleepRect.size, self.builtScale, ^{
        for (NSInteger index = 0; index < MIN(letters, (NSInteger)fonts.count); index++) {
            NSDictionary *attributes = @{
                NSFontAttributeName : fonts[index],
                NSForegroundColorAttributeName : WhiteColor(),
            };
            NSPoint origin = baselines[index].pointValue;
            // Without NSStringDrawingUsesLineFragmentOrigin the rect's origin is the baseline.
            [kSleepLetter drawWithRect:NSMakeRect(origin.x, origin.y, fonts[index].pointSize, fonts[index].pointSize)
                               options:0
                            attributes:attributes
                               context:nil];
        }
    });
}

#pragma mark - Clock

- (void)setClockDate:(nullable NSDate *)clockDate {
    _clockDate = clockDate;
    self.clockString = nil;
}

- (void)updateClock {
    CALayer *clock = self.clockLayer;
    NSFont *font = self.clockFont;
    if (clock == nil || font == nil) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (self.clockString != nil && now - self.lastClockCheck < kClockCheckInterval) {
        return;
    }
    self.lastClockCheck = now;
    NSString *text = [self.timeFormatter stringFromDate:self.clockDate ?: [NSDate date]];
    if ([text isEqualToString:self.clockString]) {
        return;
    }

    NSAttributedString *string = [[NSAttributedString alloc] initWithString:text
                                                                 attributes:@{
                                                                     NSFontAttributeName : font,
                                                                     NSForegroundColorAttributeName : CreamColor(),
                                                                     NSKernAttributeName : @(font.pointSize * 0.04),
                                                                 }];
    CGFloat scale = self.builtScale;
    CGFloat ascent = ceil(font.ascender);
    CGFloat descent = ceil(-font.descender);
    CGFloat glow = font.pointSize * 0.06;
    // Room for the glow on every side, so it fades out inside the image instead of being cut at its edge.
    CGFloat padding = ceil(glow * 3.0);
    NSSize textSize = string.size;
    NSSize imageSize = NSMakeSize(ceil(textSize.width + 2.0 * padding), ascent + descent + 2.0 * padding);
    CGFloat baseline = padding + descent;
    NSColor *glowColor = [CreamColor() colorWithAlphaComponent:0.45];
    clock.contents = CreateImage(imageSize, scale, ^{
        // Shadow sizes are in device pixels, not points: the blur is scaled by hand.
        CGContextSetShadowWithColor([NSGraphicsContext currentContext].CGContext, CGSizeZero, glow * scale,
                                    glowColor.CGColor);
        // Without NSStringDrawingUsesLineFragmentOrigin the rect's origin is the baseline.
        [string drawWithRect:NSMakeRect(padding, baseline, textSize.width, ascent) options:0];
    });
    // The figures' optical centre, half the cap height above the baseline, sits on the centre of the screen.
    NSRect bounds = self.bounds;
    CGFloat x = Snap(NSMidX(bounds) - imageSize.width / 2.0, scale);
    CGFloat y = Snap(NSMidY(bounds) - font.capHeight / 2.0 - baseline, scale);
    clock.frame = NSMakeRect(x, y, imageSize.width, imageSize.height);
    self.clockString = text;
}

#pragma mark - Geometry

- (NSRect)bounceFrame {
    return NSMakeRect(self.currentOrigin.x, self.currentOrigin.y, self.boxSize.width, self.boxSize.height);
}

- (NSRect)spriteFrame {
    return NSOffsetRect(self.spriteRect, self.currentOrigin.x, self.currentOrigin.y);
}

- (NSRect)labelFrame {
    return NSOffsetRect(self.labelRect, self.currentOrigin.x, self.currentOrigin.y);
}

- (NSRect)sleepMarkFrame {
    return NSOffsetRect(self.sleepRect, self.currentOrigin.x, self.currentOrigin.y);
}

- (NSRect)clockFrame {
    return self.clockLayer != nil ? self.clockLayer.frame : NSZeroRect;
}

@end
