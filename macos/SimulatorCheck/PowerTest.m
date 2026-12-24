#import "GSPanel.h"

static void waitFor(NSString *stage, BOOL (^test)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:120];
  while (!test() && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
  NSCAssert(test(), @"Timed out: %@", stage);
  NSLog(@"PASS %@", stage);
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2)
      return 1;
    NSString *device = @(argv[1]);
    setenv("HERDR_SOCKET_PATH", "/dev/null", 1);
    [NSApplication sharedApplication];
    [NSUserDefaults.standardUserDefaults
        removeObjectForKey:@"sim.v1.standalone"];
    NSWindow *win =
        [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 700)
                                    styleMask:NSWindowStyleMaskTitled
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    GSPanel *panel = [[GSPanel alloc] initWithFrame:NSMakeRect(0, 0, 380, 700)];
    [win.contentView addSubview:panel];
    [win orderFront:nil];
    [panel toggle];
    NSPopUpButton *picker = [panel valueForKey:@"picker"];
    NSButton *power = [panel valueForKey:@"powerButton"];
    NSButton *start = [panel valueForKey:@"retry"];
    waitFor(@"picker", ^BOOL {
      return picker.enabled;
    });
    NSInteger index = [picker indexOfItemWithRepresentedObject:device];
    NSCAssert(index > 0, @"Missing device");
    [picker selectItemAtIndex:index];
    NSCAssert([picker.selectedItem.toolTip isEqual:@"Shutdown"] &&
                  !picker.selectedItem.image,
              @"Use a powered-off test device");
    [picker sendAction:picker.action to:picker.target];
    waitFor(@"booted with status dot", ^BOOL {
      return power.enabled && picker.selectedItem.image &&
             [panel valueForKey:@"screen"];
    });
    [power performClick:nil];
    waitFor(@"confirmation", ^BOOL {
      return win.attachedSheet != nil;
    });
    [win endSheet:win.attachedSheet returnCode:NSAlertFirstButtonReturn];
    waitFor(@"cancel", ^BOOL {
      return !win.attachedSheet && power.enabled;
    });
    [power performClick:nil];
    waitFor(@"confirmation again", ^BOOL {
      return win.attachedSheet != nil;
    });
    [win endSheet:win.attachedSheet returnCode:NSAlertSecondButtonReturn];
    waitFor(@"shutdown", ^BOOL {
      return !power.enabled && !start.hidden &&
             [start.title isEqual:@"Start"] && !picker.selectedItem.image &&
             ![panel valueForKey:@"screen"];
    });
    [panel toggle];
    [panel toggle];
    waitFor(@"restored stopped selection", ^BOOL {
      return picker.enabled &&
             [picker.selectedItem.representedObject isEqual:device] &&
             [picker.selectedItem.toolTip isEqual:@"Shutdown"] && !start.hidden;
    });
    NSDictionary *response = [panel prepareForRun:nil];
    NSCAssert([response[@"udid"] isEqual:device], @"wrong restart target");
    waitFor(@"gsim restart", ^BOOL {
      return power.enabled && picker.selectedItem.image &&
             [panel valueForKey:@"screen"];
    });
    [power performClick:nil];
    waitFor(@"final confirmation", ^BOOL {
      return win.attachedSheet != nil;
    });
    [win endSheet:win.attachedSheet returnCode:NSAlertSecondButtonReturn];
    waitFor(@"final shutdown", ^BOOL {
      return !start.hidden && !power.enabled && !picker.selectedItem.image;
    });
    [panel toggle];
  }
}
