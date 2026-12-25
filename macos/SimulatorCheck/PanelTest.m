#import "GSPanel.h"
#import "GSScreen.h"
#import "GSWorkspace.h"
static void waitUntil(BOOL (^test)(void), NSString *stage) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:25];
  while (!test() && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
  NSLog(@"%@ %@ %@", test() ? @"PASS" : @"FAIL", stage, GSWorkspace.shared.key);
  if (!test())
    exit(2);
}
static void focus(NSString *wid) {
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL
      fileURLWithPath:[NSHomeDirectory()
                          stringByAppendingPathComponent:@".local/bin/herdr"]];
  task.arguments = @[ @"--session", @"gsimtest", @"workspace", @"focus", wid ];
  task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
  [task launchAndReturnError:nil];
  [task waitUntilExit];
  waitUntil(
      ^BOOL {
        return [GSWorkspace.shared.key hasSuffix:wid];
      },
      @"workspace focus");
}
#include "RunCheck.h"
int main() {
  @autoreleasepool {
    unsetenv("HERDR_SOCKET_PATH");
    setenv("HERDR_SESSION", "gsimtest", 1);
    [NSApplication sharedApplication];
    NSWindow *win =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 700)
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
    waitUntil(
        ^BOOL {
          return GSWorkspace.shared.key != nil;
        },
        @"bootstrap");
    focus(@"w1");
    if (panel.hidden)
      [panel toggle];
    NSPopUpButton *picker = [panel valueForKey:@"picker"];
    waitUntil(
        ^BOOL {
          return picker.enabled;
        },
        @"device picker");
    [picker selectItemWithTitle:@"iPhone 17 Pro · iOS 26.5"];
    NSCAssert(picker.indexOfSelectedItem > 0,
              @"Expected an iPhone 17 Pro on iOS 26.5");
    [picker sendAction:picker.action to:picker.target];
    waitUntil(
        ^BOOL {
          return [panel valueForKey:@"screen"] != nil;
        },
        @"screen attached");
    [root layoutSubtreeIfNeeded];
    NSLog(@"geometry %@", NSStringFromRect(panel.frame));
    NSCAssert(NSWidth(panel.frame) > 200 && NSHeight(panel.frame) == 700 &&
                  NSMaxX(panel.frame) == 1000,
              @"wrong frame");
    CGFloat sharedWidth = NSWidth(panel.frame);
    focus(@"w2");
    [root layoutSubtreeIfNeeded];
    NSCAssert(!panel.hidden && ![panel valueForKey:@"screen"] &&
                  NSWidth(panel.frame) == sharedWidth,
              @"workspace switch changed simulator layout");
    waitUntil(
        ^BOOL {
          return picker.enabled;
        },
        @"second picker");
    NSCAssert(picker.indexOfSelectedItem == 0, @"leaked selection");
    focus(@"w1");
    waitUntil(
        ^BOOL {
          return [panel valueForKey:@"screen"] &&
                 [picker.title hasPrefix:@"iPhone 17 Pro"];
        },
        @"restored visible device");
    [panel toggle];
    focus(@"w2");
    focus(@"w1");
    NSCAssert(panel.hidden, @"did not remember hidden state");
    [panel toggle];
    waitUntil(
        ^BOOL {
          return [panel valueForKey:@"screen"] != nil;
        },
        @"restored hidden selection");
    [panel toggle];
    checkRun(panel);
    NSLog(@"ALL PASS");
  }
}
