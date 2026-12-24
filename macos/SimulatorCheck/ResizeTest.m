#import "GSPanel.h"

static NSEvent *event(NSWindow *window, NSEventType type, CGFloat x,
                      NSInteger clicks) {
  return [NSEvent mouseEventWithType:type
                            location:NSMakePoint(x, 300)
                       modifierFlags:0
                           timestamp:0
                        windowNumber:window.windowNumber
                             context:nil
                         eventNumber:0
                          clickCount:clicks
                            pressure:1];
}

static void drag(GSPanel *panel, CGFloat distance, NSInteger clicks,
                 CGFloat expected) {
  NSView *divider = [panel valueForKey:@"divider"];
  CGFloat x = NSMinX(panel.frame) + 4;
  NSCAssert([panel.superview hitTest:NSMakePoint(x, 300)] == divider,
            @"Divider unreachable");
  [divider mouseDown:event(panel.window, NSEventTypeLeftMouseDown, x, clicks)];
  if (distance)
    [divider mouseDragged:event(panel.window, NSEventTypeLeftMouseDragged,
                                x + distance, clicks)];
  [divider mouseUp:event(panel.window, NSEventTypeLeftMouseUp, x + distance,
                         clicks)];
  [panel.superview layoutSubtreeIfNeeded];
  NSLog(@"Panel %@", NSStringFromRect(panel.frame));
  NSCAssert(NSWidth(panel.frame) == expected &&
                NSMaxX(panel.frame) == NSWidth(panel.superview.bounds),
            @"unexpected geometry");
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2)
      return 1;
    setenv("HERDR_SOCKET_PATH", "/dev/null", 1);
    [NSApplication sharedApplication];
    NSString *key = @"sim.v1.standalone";
    [NSUserDefaults.standardUserDefaults setObject:@{
      @"visible" : @YES,
      @"udid" : @(argv[1])
    }
                                            forKey:key];
    NSWindow *win =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 700)
                                    styleMask:NSWindowStyleMaskTitled
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    NSView *root = win.contentView;
    GSPanel *panel = [[GSPanel alloc] initWithFrame:NSZeroRect];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:panel];
    [NSLayoutConstraint activateConstraints:@[
      [panel.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
      [panel.topAnchor constraintEqualToAnchor:root.topAnchor],
      [panel.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]
    ]];
    [win orderFront:nil];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
    while (![panel valueForKey:@"screen"] && deadline.timeIntervalSinceNow > 0)
      [NSRunLoop.currentRunLoop
          runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
    [root layoutSubtreeIfNeeded];
    NSView *screen = [panel valueForKey:@"screen"];
    NSScrollView *viewport = [panel valueForKey:@"viewport"];
    CGFloat original = NSHeight(screen.frame);
    NSCAssert(original > 0 && NSWidth(panel.frame) == 380, @"default size");
    drag(panel, 100, 1, 380);
    drag(panel, -150, 1, 530);
    drag(panel, -500, 1, 700);
    NSCAssert(fabs(NSHeight(screen.frame) - original * 700 / 380) < 1,
              @"display did not scale with the panel");
    [viewport.contentView scrollToPoint:NSMakePoint(0, 200)];
    NSCAssert(NSMinY(viewport.documentVisibleRect) > 0, @"cannot scroll");
    drag(panel, 0, 2, 380);
    NSCAssert(NSMinY(viewport.documentVisibleRect) == 0,
              @"reset left display clipped");
    drag(panel, -210, 1, 590);
    [panel toggle];
    [root layoutSubtreeIfNeeded];
    NSCAssert(NSWidth(panel.frame) == 0, @"hidden panel");
    [panel toggle];
    [root layoutSubtreeIfNeeded];
    NSCAssert(NSWidth(panel.frame) == 590, @"failed to restore width");
    [win setContentSize:NSMakeSize(800, 700)];
    [NSRunLoop.currentRunLoop
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]];
    NSLog(@"root %@ panel %@", NSStringFromRect(root.frame),
          NSStringFromRect(panel.frame));
    [root layoutSubtreeIfNeeded];
    NSCAssert(NSWidth(panel.frame) == 560, @"terminal reserve");
    [panel toggle];
    NSLog(@"PASS resized live display, scrolling, reset, persistence, terminal "
          @"reserve");
  }
}
