#import "GSPanel.h"
#import <Metal/Metal.h>

// Exercise the real camera action without writing into the user's Downloads.
@interface GSPanel (ScreenshotTest)
- (NSURL *)screenshotDirectory;
@end
@interface TestPanel : GSPanel
@property(nonatomic, strong) NSURL *output;
@end
@implementation TestPanel
- (NSURL *)screenshotDirectory {
  NSURL *downloads =
      [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory
                                           inDomains:NSUserDomainMask]
          .firstObject;
  NSAssert([[super screenshotDirectory] isEqual:downloads],
           @"Wrong destination");
  return self.output;
}
@end

static void waitFor(BOOL (^ready)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
  while (!ready() && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
  NSCAssert(ready(), @"Timed out");
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2)
      return 1;
    setenv("HERDR_SOCKET_PATH", "/dev/null", 1);
    setenv("GSIM_TEST_ENDPOINT", "screenshot-test", 1);
    [NSApplication sharedApplication];
    [NSUserDefaults.standardUserDefaults setObject:@{
      @"visible" : @YES,
      @"udid" : @(argv[1])
    }
                                            forKey:@"sim.v1.standalone"];
    NSWindow *win =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 600)
                                    styleMask:NSWindowStyleMaskTitled
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    TestPanel *panel =
        [[TestPanel alloc] initWithFrame:NSMakeRect(0, 0, 380, 600)];
    NSFileManager *fm = NSFileManager.defaultManager;
    panel.output = [fm.temporaryDirectory
        URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSCAssert([fm createDirectoryAtURL:panel.output
                  withIntermediateDirectories:NO
                                   attributes:nil
                                        error:nil],
              @"Temporary directory");
    @try {
      NSButton *camera = [panel valueForKey:@"screenshotButton"];
      NSCAssert(!camera.enabled, @"Camera enabled before connection");
      [win.contentView addSubview:panel];
      waitFor(^BOOL {
        return camera.enabled;
      });
      id<MTLTexture> texture =
          [[panel valueForKey:@"screen"] valueForKey:@"texture"];
      NSButton *home = [panel valueForKey:@"homeButton"];
      NSButton *close = [panel valueForKey:@"closeButton"];
      for (int i = 0; i < 2; i++) {
        [panel setSharedHeaderVisible:i != 0];
        [panel layoutSubtreeIfNeeded];
        NSCAssert(
            NSMinX(camera.frame) > NSMaxX(home.frame) &&
                NSMaxX(camera.frame) <= NSWidth(panel.bounds) &&
                (close.hidden || NSMaxX(camera.frame) < NSMinX(close.frame)),
            @"Toolbar overlap");
        [camera performClick:nil];
        NSCAssert(!camera.enabled, @"Duplicate capture allowed");
        waitFor(^BOOL {
          return camera.enabled;
        });
        NSCAssert(!win.attachedSheet, @"Screenshot failed");
        NSCAssert([camera.image.accessibilityDescription
                      isEqual:@"Screenshot saved to Downloads"],
                  @"Missing confirmation");
      }
      NSArray *files = [fm contentsOfDirectoryAtURL:panel.output
                         includingPropertiesForKeys:nil
                                            options:0
                                              error:nil];
      NSCAssert(files.count == 2, @"Expected two unique screenshots");
      for (NSURL *file in files) {
        NSData *data = [NSData dataWithContentsOfURL:file];
        NSBitmapImageRep *image = [NSBitmapImageRep imageRepWithData:data];
        NSCAssert([file.pathExtension isEqual:@"png"] && data.length >= 8 &&
                      !memcmp(data.bytes, "\x89PNG\r\n\x1a\n", 8) &&
                      image.pixelsWide == texture.width &&
                      image.pixelsHigh == texture.height,
                  @"Expected a native-resolution PNG");
        NSLog(@"PASS %@ %ld x %ld", file.lastPathComponent, image.pixelsWide,
              image.pixelsHigh);
      }
      waitFor(^BOOL {
        return [camera.image.accessibilityDescription isEqual:camera.toolTip];
      });
      NSURL *original = panel.output;
      panel.output = [original URLByAppendingPathComponent:@"missing"];
      [camera performClick:nil];
      panel.output = original;
      waitFor(^BOOL {
        return camera.enabled && win.attachedSheet != nil;
      });
      [win endSheet:win.attachedSheet];
      NSLog(@"PASS missing destination reported");
      [panel toggle];
      NSCAssert(!camera.enabled, @"Camera still enabled after detach");
    } @finally {
      [fm removeItemAtURL:panel.output error:nil];
    }
  }
}
