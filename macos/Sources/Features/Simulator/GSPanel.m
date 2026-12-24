#import "GSPanel.h"
#import "GSRunBridge.h"
#import "GSScreen.h"
#import "GSWorkspace.h"

static NSData *simctl(NSArray *arguments) {
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/xcrun"];
  task.arguments = [@[ @"simctl" ] arrayByAddingObjectsFromArray:arguments];
  NSPipe *pipe = [NSPipe pipe];
  task.standardOutput = pipe;
  if (![task launchAndReturnError:nil])
    return nil;
  NSData *output = pipe.fileHandleForReading.readDataToEndOfFile;
  [task waitUntilExit];
  return task.terminationStatus ? nil : output;
}

@implementation GSPanel {
  NSPopUpButton *picker;
  NSButton *closeButton, *homeButton, *retry;
  NSTextField *status;
  GSScreen *screen;
  NSString *scope;
  NSLayoutConstraint *collapsed, *ideal;
  NSUInteger generation;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame]))
    return nil;
  self.hidden = YES;
  self.wantsLayer = YES;
  self.layer.backgroundColor = [NSColor colorWithWhite:.075 alpha:1].CGColor;
  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  picker = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  picker.target = self;
  picker.action = @selector(selectPhone:);
  picker.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
  [self addSubview:picker];
  closeButton = [self button:@"xmark"
                       title:@"Hide simulator (⌘⇧S)"
                      action:@selector(toggle)];
  homeButton = [self button:@"house" title:@"Home" action:@selector(home)];
  retry = [NSButton buttonWithTitle:@"Retry"
                             target:self
                             action:@selector(refresh)];
  [self addSubview:retry];
  status = [NSTextField wrappingLabelWithString:@""];
  status.alignment = NSTextAlignmentCenter;
  status.textColor = NSColor.secondaryLabelColor;
  [self addSubview:status];
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(workspaceChanged:)
                                             name:@"GSWorkspaceChanged"
                                           object:GSWorkspace.shared];
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(deactivate:)
             name:NSApplicationDidResignActiveNotification
           object:nil];
  return self;
}
- (NSButton *)button:(NSString *)symbol
               title:(NSString *)title
              action:(SEL)action {
  NSButton *button =
      [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol
                                          accessibilityDescription:title]
                         target:self
                         action:action];
  button.bordered = NO;
  button.toolTip = title;
  [self addSubview:button];
  return button;
}
- (void)viewDidMoveToSuperview {
  [super viewDidMoveToSuperview];
  if (!self.superview)
    return;
  collapsed = [self.widthAnchor constraintEqualToConstant:0];
  collapsed.active = self.hidden;
  ideal = [self.widthAnchor constraintEqualToConstant:380];
  ideal.priority = 900;
  ideal.active = !self.hidden;
  [NSLayoutConstraint activateConstraints:@[
    [self.widthAnchor
        constraintLessThanOrEqualToAnchor:self.superview.widthAnchor
                               multiplier:0.48]
  ]];
}
- (void)viewDidMoveToWindow {
  [super viewDidMoveToWindow];
  if (self.window) {
    [GSWorkspace.shared start];
    GSRegisterRunPanel(self);
    [self restore];
  } else
    [self detach];
}
- (void)layout {
  [super layout];
  CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
  CGFloat top = height - self.safeAreaInsets.top;
  picker.frame = NSMakeRect(10, top - 36, MAX(10, width - 85), 26);
  homeButton.frame = NSMakeRect(width - 68, top - 36, 28, 26);
  closeButton.frame = NSMakeRect(width - 36, top - 36, 28, 26);
  status.frame = NSMakeRect(16, height / 2 - 35, MAX(width - 32, 1), 50);
  retry.frame = NSMakeRect(width / 2 - 50, height / 2 - 76, 100, 30);
  if (screen && screen.aspectRatio > 0) {
    CGFloat h = MAX(0, MIN(top - 56, (width - 20) / screen.aspectRatio));
    CGFloat w = h * screen.aspectRatio;
    screen.frame = NSIntegralRect(
        NSMakeRect((width - w) / 2, 10 + (top - 56 - h) / 2, w, h));
  }
}
- (void)workspaceChanged:(NSNotification *)note {
  [self restore];
}
- (void)deactivate:(NSNotification *)note {
  [screen releaseInputs];
}
- (void)home {
  [screen home];
}
- (void)detach {
  generation++;
  if (screen && self.window.firstResponder == screen) {
    [self.window makeFirstResponder:nil];
    if (self.returnFocus)
      self.returnFocus();
  }
  [screen stop];
  [screen removeFromSuperview];
  screen = nil;
  homeButton.enabled = NO;
}
- (NSDictionary *)settings {
  return [NSUserDefaults.standardUserDefaults dictionaryForKey:scope] ?: @{};
}
- (void)save:(BOOL)visible device:(NSString *)device {
  [NSUserDefaults.standardUserDefaults
      setObject:@{@"visible" : @(visible), @"udid" : device ?: @""}
         forKey:scope];
}
- (void)restore {
  if (!self.window)
    return;
  scope = GSWorkspace.shared.key ?: @"sim.v1.standalone";
  self.hidden = ![self.settings[@"visible"] boolValue];
  collapsed.active = self.hidden;
  ideal.active = !self.hidden;
  if (self.hidden)
    [self detach];
  else
    [self refresh];
}
- (NSDictionary *)prepareForRun:(NSString *)expected {
  NSString *identifier = self.settings[@"udid"];
  if (expected && ![identifier isEqual:expected])
    return @{@"error" : @"The device selection changed. Retry gsim run."};
  if (self.hidden) {
    if (expected)
      return @{@"error" : @"The simulator panel was closed."};
    [self toggle];
  }
  if (!identifier.length)
    return
        @{@"error" : @"Select a simulator in the panel, then retry gsim run."};
  if (!screen) {
    if (!retry.hidden ||
        (picker.enabled && !picker.selectedItem.representedObject))
      return @{@"error" : status.stringValue};
    return @{@"udid" : identifier, @"ready" : @NO};
  }
  return @{@"udid" : identifier, @"ready" : @YES};
}
- (void)toggle {
  [self save:self.hidden device:self.settings[@"udid"]];
  [self restore];
}
- (void)refresh {
  [self detach];
  status.stringValue = @"Looking for simulators…";
  retry.hidden = YES;
  picker.enabled = NO;
  [picker removeAllItems];
  [picker addItemWithTitle:@"Select a simulator…"];
  NSUInteger current = generation;
  __weak GSPanel *weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSData *data = simctl(@[ @"list", @"devices", @"available", @"--json" ]);
    NSDictionary *rows =
        data ? [NSJSONSerialization JSONObjectWithData:data options:0
                                                 error:nil][@"devices"] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weak populate:rows generation:current];
    });
  });
}
- (void)populate:(NSDictionary *)rows generation:(NSUInteger)current {
  if (current != generation)
    return;
  NSArray *keys = [rows.allKeys
      sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
  NSString *preferred = self.settings[@"udid"];
  NSMenuItem *match = nil;
  for (NSString *runtime in keys.reverseObjectEnumerator) {
    if (![runtime containsString:@".iOS-"])
      continue;
    NSString *version = [[[runtime componentsSeparatedByString:@".iOS-"]
        lastObject] stringByReplacingOccurrencesOfString:@"-" withString:@"."];
    for (NSDictionary *device in rows[runtime]) {
      NSString *identifier = device[@"udid"];
      if (![device[@"isAvailable"] boolValue] || !identifier.length)
        continue;
      NSString *label =
          [NSString stringWithFormat:@"%@ · iOS %@", device[@"name"], version];
      if ([picker itemWithTitle:label])
        label = [label
            stringByAppendingFormat:@" · %@", [identifier substringToIndex:4]];
      [picker addItemWithTitle:label];
      picker.lastItem.representedObject = identifier;
      if ([preferred isEqual:identifier])
        match = picker.lastItem;
    }
  }
  picker.enabled = picker.numberOfItems > 1;
  if (match) {
    [picker selectItem:match];
    [self selectPhone:picker];
    return;
  }
  status.stringValue =
      picker.enabled
          ? (preferred.length
                 ? @"Saved device unavailable. Select another simulator."
                 : @"Select a simulator above.")
          : @"No iOS simulators found. Check Xcode and its runtimes.";
  retry.hidden = picker.enabled;
}
- (void)selectPhone:(id)sender {
  NSString *identifier = picker.selectedItem.representedObject;
  if (!identifier) {
    [self save:YES device:nil];
    [self refresh];
    return;
  }
  [self save:YES device:identifier];
  [self detach];
  status.stringValue = @"Connecting to simulator…";
  retry.hidden = YES;
  NSUInteger current = generation;
  __weak GSPanel *weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    BOOL ready = simctl(@[ @"bootstatus", identifier, @"-b" ]) != nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      GSPanel *panel = weak;
      if (!panel || panel->generation != current)
        return;
      NSString *reason = nil;
      GSScreen *view =
          ready ? [GSScreen openDevice:identifier failure:&reason] : nil;
      if (!view) {
        panel->status.stringValue = reason ?: @"Could not boot simulator.";
        panel->retry.hidden = NO;
        return;
      }
      panel->status.stringValue = @"";
      panel->screen = view;
      panel->homeButton.enabled = YES;
      [panel addSubview:view];
      panel.needsLayout = YES;
    });
  });
}
@end
