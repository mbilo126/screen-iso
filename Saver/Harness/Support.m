#import "Support.h"

#import <QuartzCore/QuartzCore.h>
#import <sys/resource.h>

int gFailures = 0;
FILE *gReport = NULL;

void Check(BOOL condition, NSString *message) {
    if (!condition) {
        gFailures += 1;
        fprintf(stderr, "FAIL %s\n", message.UTF8String);
    } else {
        fprintf(gReport, "ok   %s\n", message.UTF8String);
    }
}

@implementation Frame

- (const uint8_t *)pixelAtX:(NSInteger)x y:(NSInteger)y {
    x = MAX(0, MIN(x, (NSInteger)self.width - 1));
    y = MAX(0, MIN(y, (NSInteger)self.height - 1));
    return (const uint8_t *)self.pixels.bytes + (size_t)y * self.bytesPerRow + (size_t)x * 4;
}

- (const uint8_t *)pixelAtPoint:(NSPoint)point {
    return [self pixelAtX:(NSInteger)floor(point.x * self.scale)
                        y:(NSInteger)floor((self.pointHeight - point.y) * self.scale)];
}

- (BOOL)writePNG:(NSString *)path {
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)self.pixels);
    CGImageRef image = CGImageCreate(self.width, self.height, 8, 32, self.bytesPerRow, colorSpace,
                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast, provider, NULL, false,
                                     kCGRenderingIntentDefault);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(colorSpace);
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:path atomically:YES];
}

@end

Frame *Render(NSView *view, CGFloat scale) {
    NSSize size = view.bounds.size;
    Frame *frame = [[Frame alloc] init];
    frame.width = (size_t)(size.width * scale);
    frame.height = (size_t)(size.height * scale);
    frame.bytesPerRow = frame.width * 4;
    frame.scale = scale;
    frame.pointHeight = size.height;
    frame.pixels = [NSMutableData dataWithLength:frame.bytesPerRow * frame.height];

    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(frame.pixels.mutableBytes, frame.width, frame.height, 8,
                                                 frame.bytesPerRow, colorSpace,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(colorSpace);
    CGContextScaleCTM(context, scale, scale);
    [view.layer renderInContext:context];
    CGContextRelease(context);
    return frame;
}

double Luminance(const uint8_t *pixel) {
    return 0.2126 * pixel[0] + 0.7152 * pixel[1] + 0.0722 * pixel[2];
}

double ProcessCPUSeconds(void) {
    struct rusage usage;
    getrusage(RUSAGE_SELF, &usage);
    return (double)usage.ru_utime.tv_sec + (double)usage.ru_utime.tv_usec / 1e6 + (double)usage.ru_stime.tv_sec +
           (double)usage.ru_stime.tv_usec / 1e6;
}

Class LoadSaverClass(NSString *bundlePath, NSString *identifier, NSString *className) {
    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
    NSError *loadError = nil;
    Check(bundle != nil && [bundle loadAndReturnError:&loadError],
          [NSString stringWithFormat:@"%@ loads (%@)", bundlePath.lastPathComponent,
                                     loadError.localizedDescription ?: @"no error"]);
    if (gFailures > 0) {
        return Nil;
    }
    Check([bundle.bundleIdentifier isEqualToString:identifier],
          [NSString stringWithFormat:@"bundle identifier %@", identifier]);
    Class principal = bundle.principalClass;
    Check([NSStringFromClass(principal) isEqualToString:className],
          [NSString stringWithFormat:@"principal class name %@", className]);
    Class screenSaverView = NSClassFromString(@"ScreenSaverView");
    Check(screenSaverView != Nil && [principal isSubclassOfClass:screenSaverView],
          @"principal class is a ScreenSaverView");
    return gFailures > 0 ? Nil : principal;
}
