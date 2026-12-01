// Offscreen checks for ScreenISOClawd.saver: session files, sprite, bounce, clock and lifecycle. Also measures CPU
// in a window and streams preview frames. Session files are fakes in a temporary folder. Never installs the saver
// and never starts ScreenSaverEngine.
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <spawn.h>
#import <stdlib.h>
#import <sys/wait.h>

#import "../Clawd/ScreenISOClawdSessions.h"
#import "../Clawd/ScreenISOClawdView.h"
#import "Support.h"

extern char **environ;

static const NSSize kFullSize = {1512.0, 982.0};
static const NSTimeInterval kSpinnerStep = 0.12;
static const NSTimeInterval kSleepStep = 0.6;
static const NSTimeInterval kClockEpoch = 1795449600.0;

// Written out independently of the saver: '#' orange, '.' eye, ' ' background. One character per cell, one unit
// wide and two tall.
static const char *const kExpectedSprite[] = {
    "  ############  ",
    "  ##.######.##  ",
    "################",
    "  ############  ",
    "   # #    # #   ",
};
static const NSInteger kExpectedRows = 5;
static const NSInteger kExpectedColumns = 16;

static BOOL Near(int value, int target, int tolerance) {
    return abs(value - target) <= tolerance;
}

static BOOL IsOrange(const uint8_t *p) {
    return Near(p[0], 217, 10) && Near(p[1], 119, 10) && Near(p[2], 87, 10);
}

static BOOL IsBackground(const uint8_t *p) {
    return Near(p[0], 20, 3) && Near(p[1], 20, 3) && Near(p[2], 19, 3);
}

static BOOL IsNotBackground(const uint8_t *p) {
    return !IsBackground(p);
}

// The sleep mark box overlaps Clawd's corner: its own ink is whatever is neither background nor Clawd.
static BOOL IsMarkInk(const uint8_t *p) {
    return !IsBackground(p) && !IsOrange(p);
}

static BOOL IsCream(const uint8_t *p) {
    return p[0] > 235 && p[1] > 233 && p[2] > 225;
}

// The clock's glow: cream faded over the background, brighter than it but well below the figures.
static BOOL IsGlow(const uint8_t *p) {
    double luminance = Luminance(p);
    return luminance > 28.0 && luminance < 160.0 && p[0] >= p[2];
}

static BOOL IsWhite(const uint8_t *p) {
    return p[0] > 245 && p[1] > 245 && p[2] > 245;
}

// White letters antialiased over the near-neutral background stay grey: no channel strays from the others.
static BOOL IsColouredInk(const uint8_t *p) {
    int high = MAX(p[0], MAX(p[1], p[2]));
    int low = MIN(p[0], MIN(p[1], p[2]));
    return !IsBackground(p) && !IsOrange(p) && high - low > 8;
}

static NSUInteger CountInRect(Frame *frame, NSRect area, BOOL (*predicate)(const uint8_t *)) {
    NSUInteger count = 0;
    CGFloat px = 1.0 / frame.scale;
    for (CGFloat y = NSMinY(area) + px / 2.0; y < NSMaxY(area); y += px) {
        for (CGFloat x = NSMinX(area) + px / 2.0; x < NSMaxX(area); x += px) {
            if (predicate([frame pixelAtPoint:NSMakePoint(x, y)])) {
                count += 1;
            }
        }
    }
    return count;
}

// Vertical extent, in points, of the rows inside `area` that hold at least one matching pixel.
static void RowsMatching(Frame *frame, NSRect area, BOOL (*predicate)(const uint8_t *), CGFloat *minY,
                         CGFloat *maxY) {
    CGFloat px = 1.0 / frame.scale;
    *minY = CGFLOAT_MAX;
    *maxY = -CGFLOAT_MAX;
    for (CGFloat y = NSMinY(area) + px / 2.0; y < NSMaxY(area); y += px) {
        for (CGFloat x = NSMinX(area) + px / 2.0; x < NSMaxX(area); x += px) {
            if (predicate([frame pixelAtPoint:NSMakePoint(x, y)])) {
                *minY = MIN(*minY, y - px / 2.0);
                *maxY = MAX(*maxY, y + px / 2.0);
                break;
            }
        }
    }
}

#pragma mark - Fixtures

static NSString *MakeTemporaryDirectory(void) {
    NSString *path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:@"ScreenISOClawd-%@", [NSUUID UUID].UUIDString]];
    NSError *error = nil;
    Check([[NSFileManager defaultManager] createDirectoryAtPath:path
                                    withIntermediateDirectories:YES
                                                     attributes:nil
                                                          error:&error],
          [NSString stringWithFormat:@"temporary folder created (%@)", error.localizedDescription ?: @"no error"]);
    return path;
}

static void RemoveDirectory(NSString *path) {
    NSError *error = nil;
    if (![[NSFileManager defaultManager] removeItemAtPath:path error:&error]) {
        Check(NO, [NSString stringWithFormat:@"remove %@: %@", path, error.localizedDescription]);
    }
}

static void WriteFile(NSString *directory, NSString *name, NSString *contents) {
    NSError *error = nil;
    BOOL written = [contents writeToFile:[directory stringByAppendingPathComponent:name]
                              atomically:YES
                                encoding:NSUTF8StringEncoding
                                   error:&error];
    if (!written) {
        Check(NO, [NSString stringWithFormat:@"write %@: %@", name, error.localizedDescription]);
    }
}

static NSString *SessionJSON(pid_t pid, NSString *status) {
    return [NSString stringWithFormat:@"{\"pid\":%d,\"sessionId\":\"fake\",\"status\":\"%@\",\"kind\":\"interactive\"}",
                                      pid, status];
}

// A pid that existed a moment ago and no longer does.
static pid_t ExitedPID(void) {
    pid_t pid = 0;
    char *arguments[] = {(char *)"/usr/bin/true", NULL};
    if (posix_spawn(&pid, "/usr/bin/true", NULL, NULL, arguments, environ) != 0) {
        return -1;
    }
    int status = 0;
    waitpid(pid, &status, 0);
    return pid;
}

static ScreenISOClawdView *MakeView(Class cls, NSRect frame, BOOL isPreview) {
    typedef id (*InitFn)(id, SEL, NSRect, BOOL);
    InitFn init = (InitFn)[cls instanceMethodForSelector:@selector(initWithFrame:isPreview:)];
    return init([cls alloc], @selector(initWithFrame:isPreview:), frame, isPreview);
}

static NSDate *ClockDateAt(NSInteger hour, NSInteger minute) {
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSDateComponents *components = [calendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                                               fromDate:[NSDate dateWithTimeIntervalSince1970:kClockEpoch]];
    components.hour = hour;
    components.minute = minute;
    return [calendar dateFromComponents:components];
}

// First instant at which the bouncing box keeps clear of the clock, so every pixel around Clawd is background.
static NSTimeInterval TimeAwayFromClock(ScreenISOClawdView *view, NSTimeInterval from) {
    for (NSTimeInterval t = from; t < from + 900.0; t += 0.25) {
        [view applyAnimationStateAtTime:t];
        if (!NSIntersectsRect(NSInsetRect(view.bounceFrame, -4.0, -4.0), view.clockFrame)) {
            return t;
        }
    }
    return -1.0;
}

static NSUInteger SpriteMismatches(ScreenISOClawdView *view, Frame *frame) {
    NSRect sprite = view.spriteFrame;
    CGFloat unit = view.pixelUnit;
    NSUInteger mismatches = 0;
    for (NSInteger row = 0; row < kExpectedRows; row++) {
        for (NSInteger column = 0; column < kExpectedColumns; column++) {
            NSPoint centre = NSMakePoint(NSMinX(sprite) + ((CGFloat)column + 0.5) * unit,
                                         NSMaxY(sprite) - ((CGFloat)row + 0.5) * 2.0 * unit);
            const uint8_t *pixel = [frame pixelAtPoint:centre];
            BOOL matches = kExpectedSprite[row][column] == '#' ? IsOrange(pixel) : IsBackground(pixel);
            if (!matches) {
                mismatches += 1;
            }
        }
    }
    return mismatches;
}

static NSUInteger ExpectedOrangePixels(ScreenISOClawdView *view, CGFloat scale) {
    NSUInteger cells = 0;
    for (NSInteger row = 0; row < kExpectedRows; row++) {
        for (NSInteger column = 0; column < kExpectedColumns; column++) {
            cells += kExpectedSprite[row][column] == '#' ? 1 : 0;
        }
    }
    CGFloat side = view.pixelUnit * scale;
    return (NSUInteger)lround((CGFloat)cells * side * 2.0 * side);
}

static NSSet<NSString *> *ClassNames(NSString *imagePath) {
    unsigned int count = 0;
    const char **names = objc_copyClassNamesForImage(imagePath.fileSystemRepresentation, &count);
    NSMutableSet<NSString *> *result = [NSMutableSet set];
    for (unsigned int index = 0; index < count; index++) {
        [result addObject:@(names[index])];
    }
    free(names);
    return result;
}

static NSData *ImageBytes(id image, size_t fromColumn, size_t *width, size_t *height) {
    CGImageRef cgImage = (__bridge CGImageRef)image;
    *width = CGImageGetWidth(cgImage);
    *height = CGImageGetHeight(cgImage);
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(cgImage));
    NSData *bytes = CFBridgingRelease(data);
    size_t bytesPerRow = CGImageGetBytesPerRow(cgImage);
    NSMutableData *columns = [NSMutableData data];
    for (size_t row = 0; row < *height; row++) {
        const uint8_t *start = (const uint8_t *)bytes.bytes + row * bytesPerRow + fromColumn * 4;
        [columns appendBytes:start length:(*width - fromColumn) * 4];
    }
    return columns;
}

#pragma mark - Checks

static void RunSessionChecks(void) {
    Class sessionsClass = NSClassFromString(@"ScreenISOClawdSessions");
    Check(sessionsClass != Nil, @"sessions: reader class is in the bundle");
    if (sessionsClass == Nil) {
        return;
    }
    NSString *directory = MakeTemporaryDirectory();
    ScreenISOClawdSessions *sessions = [[sessionsClass alloc] initWithDirectory:directory];
    pid_t me = getpid();
    pid_t exited = ExitedPID();

    Check(![sessions isAnySessionBusy], @"sessions: an empty folder is not busy");
    WriteFile(directory, @"100.json", SessionJSON(me, @"idle"));
    WriteFile(directory, @"101.json", SessionJSON(me, @"waiting"));
    Check(![sessions isAnySessionBusy], @"sessions: idle and waiting are not busy");
    WriteFile(directory, @"102.json", SessionJSON(exited, @"busy"));
    Check(exited > 0 && ![sessions isAnySessionBusy], @"sessions: busy file left by a process that exited is ignored");
    WriteFile(directory, @"103.json", @"{\"pid\":");
    WriteFile(directory, @"104.json", @"[1, 2]");
    WriteFile(directory, @"105.json", @"{\"pid\":\"105\",\"status\":\"busy\"}");
    WriteFile(directory, @"106.json.tmp", SessionJSON(me, @"busy"));
    WriteFile(directory, @"106.key", SessionJSON(me, @"busy"));
    Check(![sessions isAnySessionBusy],
          @"sessions: malformed files, a pid that is not a number and other extensions are ignored");
    WriteFile(directory, @"107.json", SessionJSON(me, @"busy"));
    Check([sessions isAnySessionBusy], @"sessions: a busy session of a live process is busy");

    ScreenISOClawdSessions *missing =
        [[sessionsClass alloc] initWithDirectory:[directory stringByAppendingPathComponent:@"missing"]];
    Check(![missing isAnySessionBusy], @"sessions: a missing folder is not busy");

    NSString *defaultDirectory = [sessionsClass defaultDirectory];
    Check([defaultDirectory hasSuffix:@"/.claude/sessions"] && ![defaultDirectory containsString:@"/Containers/"],
          [NSString stringWithFormat:@"sessions: default folder is the real ~/.claude/sessions (%@)", defaultDirectory]);
    RemoveDirectory(directory);
}

static void CheckNoSharedClasses(NSString *clawdPath, NSString *truchetPath) {
    NSBundle *truchet = [NSBundle bundleWithPath:truchetPath];
    NSError *error = nil;
    Check(truchet != nil && [truchet loadAndReturnError:&error],
          [NSString stringWithFormat:@"Truchet saver loads in the same process (%@)",
                                     error.localizedDescription ?: @"no error"]);
    NSSet<NSString *> *clawdClasses = ClassNames([NSBundle bundleWithPath:clawdPath].executablePath);
    NSSet<NSString *> *truchetClasses = ClassNames(truchet.executablePath);
    NSMutableSet<NSString *> *shared = [clawdClasses mutableCopy];
    [shared intersectSet:truchetClasses];
    Check(clawdClasses.count > 0 && truchetClasses.count > 0 && shared.count == 0,
          [NSString stringWithFormat:@"the savers share no class, so one host can load both (%lu and %lu classes, "
                                     @"shared: %@)",
                                     (unsigned long)clawdClasses.count, (unsigned long)truchetClasses.count,
                                     [shared.allObjects componentsJoinedByString:@","] ?: @""]);
}

static void CheckStates(ScreenISOClawdView *view, NSString *busyDir, NSString *idleDir, NSString *name,
                        NSString *outputDir) {
    view.sessionsDirectory = busyDir;
    Check(view.isWorking, [NSString stringWithFormat:@"%@: a busy session shows Working", name]);
    NSTimeInterval t = TimeAwayFromClock(view, 3.0);
    Check(t >= 0.0, [NSString stringWithFormat:@"%@: Clawd leaves the clock area (t=%.2f)", name, t]);
    Check(NSContainsRect(view.bounceFrame, view.spriteFrame) && NSContainsRect(view.bounceFrame, view.labelFrame) &&
              NSContainsRect(view.bounceFrame, view.sleepMarkFrame),
          [NSString stringWithFormat:@"%@: sprite, label and sleep mark sit inside the bouncing box", name]);
    Check(NSMaxY(view.labelFrame) < NSMinY(view.spriteFrame) && NSMinY(view.sleepMarkFrame) > NSMidY(view.spriteFrame) &&
              NSMinX(view.sleepMarkFrame) > NSMidX(view.spriteFrame),
          [NSString stringWithFormat:@"%@: label below Clawd, sleep mark at its top right", name]);

    Frame *working = Render(view, 2.0);
    Check([working writePNG:[outputDir stringByAppendingPathComponent:[name stringByAppendingString:@"-working.png"]]],
          [NSString stringWithFormat:@"%@-working: PNG written (t=%.2f)", name, t]);
    Check(SpriteMismatches(view, working) == 0,
          [NSString stringWithFormat:@"%@-working: every one of the 80 sprite cells has the expected colour", name]);
    NSUInteger orange = CountInRect(working, view.spriteFrame, IsOrange);
    NSUInteger expectedOrange = ExpectedOrangePixels(view, 2.0);
    Check(orange == expectedOrange,
          [NSString stringWithFormat:@"%@-working: sprite edges are pixel-sharp (%lu orange px, expected %lu)", name,
                                     (unsigned long)orange, (unsigned long)expectedOrange]);
    NSUInteger labelPixels = CountInRect(working, view.labelFrame, IsOrange);
    Check(labelPixels > 50,
          [NSString stringWithFormat:@"%@-working: Working label drawn (%lu px)", name, (unsigned long)labelPixels]);
    Check(CountInRect(working, view.sleepMarkFrame, IsMarkInk) == 0,
          [NSString stringWithFormat:@"%@-working: no sleep mark", name]);

    NSRect sprite = view.spriteFrame;
    view.sessionsDirectory = idleDir;
    Check(!view.isWorking, [NSString stringWithFormat:@"%@: idle sessions show the sleep mark", name]);
    Check(NSEqualRects(sprite, view.spriteFrame), [NSString stringWithFormat:@"%@: the state change does not move "
                                                                            @"Clawd",
                                                                            name]);
    Frame *sleeping = Render(view, 2.0);
    Check([sleeping writePNG:[outputDir stringByAppendingPathComponent:[name stringByAppendingString:@"-sleeping.png"]]],
          [NSString stringWithFormat:@"%@-sleeping: PNG written", name]);
    Check(SpriteMismatches(view, sleeping) == 0, [NSString stringWithFormat:@"%@-sleeping: sprite unchanged", name]);
    Check(CountInRect(sleeping, view.labelFrame, IsNotBackground) == 0,
          [NSString stringWithFormat:@"%@-sleeping: no Working label", name]);
    NSUInteger markPixels = CountInRect(sleeping, view.sleepMarkFrame, IsMarkInk);
    NSUInteger whitePixels = CountInRect(sleeping, view.sleepMarkFrame, IsWhite);
    Check(markPixels > 20 && whitePixels > 4,
          [NSString stringWithFormat:@"%@-sleeping: sleep mark drawn (%lu px, %lu fully white)", name,
                                     (unsigned long)markPixels, (unsigned long)whitePixels]);
    Check(CountInRect(sleeping, view.sleepMarkFrame, IsColouredInk) == 0,
          [NSString stringWithFormat:@"%@-sleeping: the letters are white, no colour", name]);
}

static void CheckBounce(ScreenISOClawdView *view, NSString *name) {
    NSRect bounds = view.bounds;
    NSSize box = view.bounceFrame.size;
    CGFloat rangeX = NSWidth(bounds) - box.width;
    CGFloat rangeY = NSHeight(bounds) - box.height;
    CGFloat axisStep = view.speed / M_SQRT2 / 60.0;
    CGFloat px = 0.5;
    BOOL inside = YES;
    BOOL smooth = YES;
    CGFloat minX = CGFLOAT_MAX, maxX = -CGFLOAT_MAX, minY = CGFLOAT_MAX, maxY = -CGFLOAT_MAX;
    NSInteger turnsX = 0, turnsY = 0;
    CGFloat lastDX = 0.0, lastDY = 0.0;
    NSPoint previous = [view bounceOriginAtTime:0.0];
    for (int frame = 1; frame <= 60 * 900; frame++) {
        NSPoint origin = [view bounceOriginAtTime:(NSTimeInterval)frame / 60.0];
        NSRect rect = NSMakeRect(origin.x, origin.y, box.width, box.height);
        if (!NSContainsRect(bounds, rect)) {
            inside = NO;
        }
        CGFloat dx = origin.x - previous.x;
        CGFloat dy = origin.y - previous.y;
        if (fabs(dx) > axisStep + px + 1e-6 || fabs(dy) > axisStep + px + 1e-6) {
            smooth = NO;
        }
        if (dx != 0.0 && lastDX != 0.0 && (dx > 0.0) != (lastDX > 0.0)) {
            turnsX += 1;
        }
        if (dy != 0.0 && lastDY != 0.0 && (dy > 0.0) != (lastDY > 0.0)) {
            turnsY += 1;
        }
        lastDX = dx != 0.0 ? dx : lastDX;
        lastDY = dy != 0.0 ? dy : lastDY;
        minX = MIN(minX, origin.x);
        maxX = MAX(maxX, origin.x);
        minY = MIN(minY, origin.y);
        maxY = MAX(maxY, origin.y);
        previous = origin;
    }
    Check(inside, [NSString stringWithFormat:@"%@: 15 minutes of bouncing stay inside the screen", name]);
    Check(smooth, [NSString stringWithFormat:@"%@: no frame jumps more than the speed allows (%.2f pt per frame)",
                                             name, axisStep]);
    Check(minX <= px && maxX >= rangeX - px && minY <= px && maxY >= rangeY - px,
          [NSString stringWithFormat:@"%@: Clawd reaches all four edges (x %.1f-%.1f of %.1f, y %.1f-%.1f of %.1f)",
                                     name, minX, maxX, rangeX, minY, maxY, rangeY]);
    Check(turnsX >= 4 && turnsY >= 4,
          [NSString stringWithFormat:@"%@: it turns back at the edges (%ld and %ld turns)", name, (long)turnsX,
                                     (long)turnsY]);
    [view applyAnimationStateAtTime:123.4];
    NSPoint applied = view.bounceFrame.origin;
    Check(NSEqualPoints(applied, [view bounceOriginAtTime:123.4]),
          [NSString stringWithFormat:@"%@: the layer sits where the bounce function says", name]);
}

static void CheckSpinner(ScreenISOClawdView *view) {
    view.working = YES;
    NSInteger expected[] = {0, 1, 2, 3, 4, 5, 5, 4, 3, 2, 1, 0, 0, 1};
    BOOL sequence = YES;
    for (int step = 0; step < 14; step++) {
        [view applyAnimationStateAtTime:(96 + step) * kSpinnerStep + 0.01];
        if ([[view valueForKey:@"labelGlyphIndex"] integerValue] != expected[step]) {
            sequence = NO;
        }
    }
    Check(sequence, @"spinner: glyphs play forwards then backwards, one every 0.12 s");

    CALayer *label = [view valueForKey:@"labelLayer"];
    [view applyAnimationStateAtTime:0.01];
    id first = label.contents;
    NSRect firstFrame = label.frame;
    [view applyAnimationStateAtTime:4 * kSpinnerStep + 0.01];
    id star = label.contents;
    [view applyAnimationStateAtTime:12 * kSpinnerStep + 0.01];
    id again = label.contents;
    Check(first != nil && star != nil && first != star && first == again && NSEqualRects(firstFrame, label.frame),
          @"spinner: one cached image per glyph, the label keeps its frame");

    CGFloat scale = 2.0;
    size_t slot = (size_t)ceil([[view valueForKey:@"glyphSlotWidth"] doubleValue] * scale);
    size_t width = 0, height = 0;
    NSData *glyphOnly = ImageBytes(first, 0, &width, &height);
    NSData *otherGlyph = ImageBytes(star, 0, &width, &height);
    NSData *text = ImageBytes(first, slot, &width, &height);
    NSData *otherText = ImageBytes(star, slot, &width, &height);
    Check(![glyphOnly isEqualToData:otherGlyph] && [text isEqualToData:otherText],
          @"spinner: only the glyph changes, the Working text does not shift");
}

typedef struct {
    NSInteger minRow;
    NSInteger maxColumn;
    NSUInteger inkPixels;
} InkExtent;

static InkExtent ImageInk(id image) {
    size_t width = 0, height = 0;
    NSData *bytes = ImageBytes(image, 0, &width, &height);
    const uint8_t *pixels = bytes.bytes;
    InkExtent extent = {(NSInteger)height, -1, 0};
    for (size_t row = 0; row < height; row++) {
        for (size_t column = 0; column < width; column++) {
            if (pixels[(row * width + column) * 4 + 3] > 0) {
                extent.minRow = MIN(extent.minRow, (NSInteger)row);
                extent.maxColumn = MAX(extent.maxColumn, (NSInteger)column);
                extent.inkPixels += 1;
            }
        }
    }
    return extent;
}

// Every pixel inked in `smaller` is identical in `larger`: the earlier letters stay where they were.
static BOOL InkIsKept(id smaller, id larger) {
    size_t width = 0, height = 0;
    NSData *first = ImageBytes(smaller, 0, &width, &height);
    NSData *second = ImageBytes(larger, 0, &width, &height);
    const uint8_t *a = first.bytes;
    const uint8_t *b = second.bytes;
    for (size_t index = 0; index < width * height; index++) {
        if (a[index * 4 + 3] > 0 && memcmp(a + index * 4, b + index * 4, 4) != 0) {
            return NO;
        }
    }
    return YES;
}

static void CheckSleepMark(ScreenISOClawdView *view) {
    view.working = NO;
    NSInteger expected[] = {1, 2, 3, 1, 2, 3, 1};
    BOOL sequence = YES;
    for (int step = 0; step < 7; step++) {
        [view applyAnimationStateAtTime:(30 + step) * kSleepStep + 0.01];
        if ([[view valueForKey:@"sleepLetters"] integerValue] != expected[step]) {
            sequence = NO;
        }
    }
    Check(sequence, @"sleep mark: z, zz, zzz and again, one step every 0.6 s");

    CALayer *mark = [view valueForKey:@"sleepLayer"];
    NSMutableArray *images = [NSMutableArray array];
    NSRect frame = NSZeroRect;
    BOOL steadyFrame = YES;
    for (int letters = 1; letters <= 3; letters++) {
        [view applyAnimationStateAtTime:(30 + letters - 1) * kSleepStep + 0.01];
        if (mark.contents != nil) {
            [images addObject:mark.contents];
        }
        if (letters > 1 && !NSEqualRects(frame, mark.frame)) {
            steadyFrame = NO;
        }
        frame = mark.frame;
    }
    Check(images.count == 3 && steadyFrame, @"sleep mark: one image per step, the mark keeps its frame");
    if (images.count != 3) {
        return;
    }
    InkExtent one = ImageInk(images[0]);
    InkExtent two = ImageInk(images[1]);
    InkExtent three = ImageInk(images[2]);
    Check(one.inkPixels > 0 && one.inkPixels < two.inkPixels && two.inkPixels < three.inkPixels,
          [NSString stringWithFormat:@"sleep mark: each step adds a letter (%lu < %lu < %lu px)",
                                     (unsigned long)one.inkPixels, (unsigned long)two.inkPixels,
                                     (unsigned long)three.inkPixels]);
    Check(one.maxColumn < two.maxColumn && two.maxColumn < three.maxColumn && one.minRow > two.minRow &&
              two.minRow > three.minRow,
          @"sleep mark: each new letter sits further right and higher");
    Check(InkIsKept(images[0], images[1]) && InkIsKept(images[1], images[2]),
          @"sleep mark: the letters already shown do not move");
}

static void CheckClock(ScreenISOClawdView *view, NSString *outputDir) {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"it_IT"];
    formatter.timeZone = [NSTimeZone localTimeZone];
    formatter.dateFormat = @"HH:mm";

    NSDate *date = ClockDateAt(11, 11);
    [view setValue:date forKey:@"clockDate"];
    [view applyAnimationStateAtTime:0.0];
    Check([[view valueForKey:@"clockString"] isEqualToString:[formatter stringFromDate:date]],
          [NSString stringWithFormat:@"clock: shows %@", [formatter stringFromDate:date]]);
    NSFont *font = [view valueForKey:@"clockFont"];
    // The descriptor keeps the width trait but not the weight once features are added: the face name has both.
    NSDictionary *traits = [font.fontDescriptor objectForKey:NSFontTraitsAttribute];
    double width = [traits[NSFontWidthTrait] doubleValue];
    Check(width > 0.1 && [font.fontName containsString:@"Expanded"] && [font.fontName containsString:@"Thin"],
          [NSString stringWithFormat:@"clock: expanded thin face (%@ %.0f pt, width %.2f)", font.fontName,
                                     font.pointSize, width]);
    NSRect narrow = view.clockFrame;
    [view setValue:ClockDateAt(8, 8) forKey:@"clockDate"];
    [view applyAnimationStateAtTime:0.0];
    Check(NSEqualRects(narrow, view.clockFrame), @"clock: tabular figures, 11:11 and 08:08 have the same frame");

    NSRect bounds = view.bounds;
    NSTimeInterval t = TimeAwayFromClock(view, 0.0);
    Frame *frame = Render(view, 2.0);
    Check([frame writePNG:[outputDir stringByAppendingPathComponent:@"clock.png"]], @"clock: PNG written");
    NSRect clock = view.clockFrame;
    Check(fabs(NSMidX(clock) - NSMidX(bounds)) <= 1.0,
          [NSString stringWithFormat:@"clock: centred horizontally (%.1f vs %.1f)", NSMidX(clock), NSMidX(bounds)]);
    CGFloat minY = 0.0, maxY = 0.0;
    RowsMatching(frame, clock, IsCream, &minY, &maxY);
    CGFloat inkMiddle = (minY + maxY) / 2.0;
    Check(t >= 0.0 && fabs(inkMiddle - NSMidY(bounds)) <= 3.0,
          [NSString stringWithFormat:@"clock: figures centred vertically (ink %.1f-%.1f, middle %.1f vs %.1f)", minY,
                                     maxY, inkMiddle, NSMidY(bounds)]);
    NSUInteger cream = CountInRect(frame, clock, IsCream);
    Check(cream > 8000, [NSString stringWithFormat:@"clock: drawn in cream (%lu px)", (unsigned long)cream]);
    NSUInteger glow = CountInRect(frame, clock, IsGlow);
    Check(glow > cream / 2, [NSString stringWithFormat:@"clock: glow around the figures (%lu px)", (unsigned long)glow]);
    CGFloat px = 1.0 / frame.scale;
    NSUInteger edge = CountInRect(frame, NSMakeRect(NSMinX(clock), NSMinY(clock), NSWidth(clock), px), IsNotBackground) +
                      CountInRect(frame, NSMakeRect(NSMinX(clock), NSMaxY(clock) - px, NSWidth(clock), px),
                                  IsNotBackground) +
                      CountInRect(frame, NSMakeRect(NSMinX(clock), NSMinY(clock), px, NSHeight(clock)), IsNotBackground) +
                      CountInRect(frame, NSMakeRect(NSMaxX(clock) - px, NSMinY(clock), px, NSHeight(clock)),
                                  IsNotBackground);
    Check(edge == 0, [NSString stringWithFormat:@"clock: the glow fades out before the edge of its image (%lu px "
                                                @"on the edge)",
                                                (unsigned long)edge]);
    [view setValue:[NSDate dateWithTimeIntervalSince1970:kClockEpoch] forKey:@"clockDate"];
}

static void CheckLifecycle(Class principal, NSString *idleDir, NSString *outputDir) {
    __weak ScreenISOClawdView *weakView = nil;
    NSString *liveDir = MakeTemporaryDirectory();
    WriteFile(liveDir, @"200.json", SessionJSON(getpid(), @"idle"));
    @autoreleasepool {
        ScreenISOClawdView *live = MakeView(principal, NSMakeRect(0, 0, kFullSize.width, kFullSize.height), NO);
        weakView = live;
        live.animationSeed = 0x2A;
        live.sessionsDirectory = liveDir;
        [live setValue:[NSDate dateWithTimeIntervalSince1970:kClockEpoch] forKey:@"clockDate"];
        [live startAnimation];
        Check(live.isAnimating && [live valueForKey:@"redrawTimer"] != nil, @"lifecycle: startAnimation schedules "
                                                                             @"the frame timer");
        Check(!live.isWorking, @"lifecycle: starts asleep with idle sessions");
        WriteFile(liveDir, @"201.json", SessionJSON(getpid(), @"busy"));
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.6]];
        Check(live.isWorking, @"lifecycle: the poll picks up a session that turned busy within 2.6 s");
        NSError *error = nil;
        Check([[NSFileManager defaultManager] removeItemAtPath:[liveDir stringByAppendingPathComponent:@"201.json"]
                                                         error:&error],
              @"lifecycle: busy session removed");
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.6]];
        Check(!live.isWorking, @"lifecycle: and goes back to sleep when it ends");

        [live applyAnimationStateAtTime:42.0];
        Frame *beforeStop = Render(live, 1.0);
        [live performSelector:@selector(screenSaverWillStop:) withObject:nil];
        Check(!live.isAnimating && [live valueForKey:@"redrawTimer"] == nil,
              @"lifecycle: willstop stops the animation and the timer");
        Check(live.layer.sublayers.count == 0 && [live valueForKey:@"moverLayer"] == nil &&
                  [live valueForKey:@"clockLayer"] == nil && [[live valueForKey:@"labelImages"] count] == 0 &&
                  [[live valueForKey:@"sleepImages"] count] == 0,
              @"lifecycle: willstop releases layers and cached images");
        live.frame = NSMakeRect(0, 0, kFullSize.width, kFullSize.height);
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2.5]];
        Check(!live.isAnimating && live.layer.sublayers.count == 0,
              @"lifecycle: a released instance stays empty until restarted");

        [live startAnimation];
        Check(live.isAnimating && live.layer.sublayers.count == 2, @"lifecycle: startAnimation rebuilds the scene");
        [live applyAnimationStateAtTime:42.0];
        Check([beforeStop.pixels isEqualToData:Render(live, 1.0).pixels],
              @"lifecycle: render after rebuild is identical at the same instant");
        Check([Render(live, 2.0) writePNG:[outputDir stringByAppendingPathComponent:@"lifecycle-restart.png"]],
              @"lifecycle: PNG written");
        [live stopAnimation];
        live.sessionsDirectory = idleDir;
    }
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
    Check(weakView == nil, @"lifecycle: view is deallocated (no retain cycle via timer, poll or observers)");
    RemoveDirectory(liveDir);
}

static int RunChecks(Class principal, NSString *clawdPath, NSString *truchetPath, NSString *outputDir) {
    RunSessionChecks();
    CheckNoSharedClasses(clawdPath, truchetPath);

    NSString *busyDir = MakeTemporaryDirectory();
    WriteFile(busyDir, @"1.json", SessionJSON(getpid(), @"idle"));
    WriteFile(busyDir, @"2.json", SessionJSON(getpid(), @"busy"));
    NSString *idleDir = MakeTemporaryDirectory();
    WriteFile(idleDir, @"1.json", SessionJSON(getpid(), @"idle"));

    ScreenISOClawdView *full = MakeView(principal, NSMakeRect(0, 0, kFullSize.width, kFullSize.height), NO);
    full.animationSeed = 0x2A;
    [full setValue:[NSDate dateWithTimeIntervalSince1970:kClockEpoch] forKey:@"clockDate"];
    fprintf(gReport, "full: unit %.1f pt, box %.0fx%.0f pt, speed %.0f pt/s\n", full.pixelUnit,
            NSWidth(full.bounceFrame), NSHeight(full.bounceFrame), full.speed);
    Check(NSWidth(full.spriteFrame) / kFullSize.width > 0.1 && NSWidth(full.spriteFrame) / kFullSize.width < 0.16,
          @"full: Clawd is about an eighth of the screen width");
    CheckStates(full, busyDir, idleDir, @"full", outputDir);
    CheckBounce(full, @"full");
    CheckSpinner(full);
    CheckSleepMark(full);
    CheckClock(full, outputDir);

    full.sessionsDirectory = busyDir;
    [full applyAnimationStateAtTime:17.3];
    Frame *first = Render(full, 1.0);
    [full applyAnimationStateAtTime:250.0];
    [full applyAnimationStateAtTime:3.0];
    [full applyAnimationStateAtTime:17.3];
    Check([first.pixels isEqualToData:Render(full, 1.0).pixels], @"state is a pure function of (time, seed, working)");
    NSPoint seeded = [full bounceOriginAtTime:17.3];
    full.animationSeed = 0x2B;
    Check(!NSEqualPoints(seeded, [full bounceOriginAtTime:17.3]), @"another seed starts Clawd somewhere else");
    full.animationSeed = 0x2A;

    ScreenISOClawdView *preview = MakeView(principal, NSMakeRect(0, 0, 296, 184), YES);
    preview.animationSeed = 0x2A;
    [preview setValue:[NSDate dateWithTimeIntervalSince1970:kClockEpoch] forKey:@"clockDate"];
    Check(preview.pixelUnit < full.pixelUnit && preview.pixelUnit >= 1.0,
          [NSString stringWithFormat:@"preview: smaller cells (%.1f pt)", preview.pixelUnit]);
    CheckStates(preview, busyDir, idleDir, @"preview", outputDir);
    CheckBounce(preview, @"preview");

    ScreenISOClawdView *portrait = MakeView(principal, NSMakeRect(0, 0, 640, 1136), NO);
    portrait.animationSeed = 0x2A;
    [portrait setValue:[NSDate dateWithTimeIntervalSince1970:kClockEpoch] forKey:@"clockDate"];
    CheckStates(portrait, busyDir, idleDir, @"portrait", outputDir);
    CheckBounce(portrait, @"portrait");
    Check(NSContainsRect(portrait.bounds, portrait.clockFrame), @"portrait: the clock fits the width");

    ScreenISOClawdView *ghost = MakeView(principal, NSZeroRect, YES);
    [ghost applyAnimationStateAtTime:5.0];
    [ghost startAnimation];
    [ghost stopAnimation];
    Check(ghost != nil && ghost.pixelUnit == 0.0 && ghost.layer.sublayers.count == 0,
          @"zero-size instance builds nothing and does not crash");

    CheckLifecycle(principal, idleDir, outputDir);
    RemoveDirectory(busyDir);
    RemoveDirectory(idleDir);

    fprintf(gReport, "%s\n", gFailures == 0 ? "all checks passed" : "checks failed");
    return gFailures == 0 ? 0 : 1;
}

#pragma mark - Soak and video

static int RunSoak(Class principal, double seconds) {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSRect screen = [NSScreen mainScreen].frame;
    NSRect frame = NSMakeRect(NSMinX(screen), NSMinY(screen), MIN(kFullSize.width, NSWidth(screen)),
                              MIN(kFullSize.height, NSHeight(screen)));
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    NSString *busyDir = MakeTemporaryDirectory();
    WriteFile(busyDir, @"1.json", SessionJSON(getpid(), @"busy"));
    ScreenISOClawdView *view = MakeView(principal, NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame)), NO);
    view.sessionsDirectory = busyDir;
    window.contentView = view;
    [window orderFrontRegardless];
    [view startAnimation];
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];

    double total = 0.0, peak = 0.0;
    int samples = 0;
    double startCPU = ProcessCPUSeconds();
    CFTimeInterval startWall = CACurrentMediaTime();
    while (CACurrentMediaTime() - startWall < seconds) {
        double cpuBefore = ProcessCPUSeconds();
        CFTimeInterval wallBefore = CACurrentMediaTime();
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
        double share = (ProcessCPUSeconds() - cpuBefore) / (CACurrentMediaTime() - wallBefore) * 100.0;
        samples += 1;
        total += share;
        peak = MAX(peak, share);
        fprintf(gReport, "sample %2d working=%d cpu=%.2f%%\n", samples, view.isWorking, share);
    }
    double overall = (ProcessCPUSeconds() - startCPU) / (CACurrentMediaTime() - startWall) * 100.0;
    [view stopAnimation];
    [window orderOut:nil];
    [window close];
    RemoveDirectory(busyDir);
    fprintf(gReport, "window %.0fx%.0f, scale %.0f, %d s measured\n", NSWidth(frame), NSHeight(frame),
            window.backingScaleFactor, samples);
    fprintf(gReport, "cpu overall %.2f%% of one core, mean %.2f%%, peak %.2f%%\n", overall,
            samples ? total / samples : 0.0, peak);
    return 0;
}

// First half working, second half asleep.
static int RunVideo(Class principal, double seconds, double fps) {
    NSString *busyDir = MakeTemporaryDirectory();
    WriteFile(busyDir, @"1.json", SessionJSON(getpid(), @"busy"));
    ScreenISOClawdView *view = MakeView(principal, NSMakeRect(0, 0, kFullSize.width, kFullSize.height), NO);
    view.animationSeed = 7;
    view.sessionsDirectory = busyDir;
    [view setValue:[NSDate dateWithTimeIntervalSince1970:kClockEpoch] forKey:@"clockDate"];
    int frames = (int)lround(seconds * fps);
    for (int i = 0; i < frames; i++) {
        @autoreleasepool {
            if (i == frames / 2) {
                view.working = NO;
            }
            [view applyAnimationStateAtTime:(double)i / fps];
            Frame *frame = Render(view, 1.0);
            fwrite(frame.pixels.bytes, 1, frame.pixels.length, stdout);
        }
    }
    fflush(stdout);
    RemoveDirectory(busyDir);
    fprintf(stderr, "video: %d frames, working until frame %d\n", frames, frames / 2);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        gReport = stdout;
        if (argc < 3) {
            fprintf(stderr,
                    "usage: %s check <clawd.saver> <truchet.saver> <output-dir>\n"
                    "       %s soak <clawd.saver> <seconds>\n"
                    "       %s video <clawd.saver> <seconds> <fps>   (raw RGBA 1512x982 on stdout)\n",
                    argv[0], argv[0], argv[0]);
            return 2;
        }
        NSString *mode = @(argv[1]);
        if ([mode isEqualToString:@"video"]) {
            gReport = stderr;
        }
        [NSApplication sharedApplication];
        NSString *clawdPath = @(argv[2]);
        Class principal = LoadSaverClass(clawdPath, @"it.yellowtech.screeniso.clawd", @"ScreenISOClawdView");
        if (principal == Nil) {
            return 1;
        }
        if ([mode isEqualToString:@"check"] && argc == 5) {
            return RunChecks(principal, clawdPath, @(argv[3]), @(argv[4]));
        }
        if ([mode isEqualToString:@"soak"] && argc == 4) {
            return RunSoak(principal, atof(argv[3]));
        }
        if ([mode isEqualToString:@"video"] && argc == 5) {
            return RunVideo(principal, atof(argv[3]), atof(argv[4]));
        }
        fprintf(stderr, "unknown mode or wrong arguments\n");
        return 2;
    }
}
