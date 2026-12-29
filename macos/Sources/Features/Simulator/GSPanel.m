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

static NSDictionary *deviceList(void) {
  NSData *data = simctl(@[ @"list", @"devices", @"available", @"--json" ]);
  return data ? [NSJSONSerialization JSONObjectWithData:data
                                                options:0
                                                  error:nil][@"devices"] : nil;
}

static NSString *offKey(NSString *identifier) {
  return [@"sim.off." stringByAppendingString:identifier];
}

// All windows share a CoreSimulator device, even across workspace changes.
static NSMutableSet<NSString *> *stopping;

static void markDevice(NSMenuItem *item, NSString *state) {
  BOOL running = [state isEqual:@"Booted"];
  item.toolTip = state;
  item.image =
      running ? [NSImage imageWithSize:NSMakeSize(12, 12)
                               flipped:NO
                        drawingHandler:^BOOL(NSRect rect) {
                          [NSColor.systemGreenColor setFill];
                          [[NSBezierPath
                              bezierPathWithOvalInRect:NSInsetRect(rect, 2, 2)]
                              fill];
                          return YES;
                        }]
              : nil;
  item.image.accessibilityDescription = @"Running";
  item.accessibilityLabel =
      [NSString stringWithFormat:@"%@, %@", item.title, state];
}

static const CGFloat panelWidth = 380;
static const CGFloat maximumPanelWidth = 700;
static const CGFloat terminalReserve = 240;

static CGFloat clampWidth(CGFloat width) {
  return MAX(panelWidth, MIN(maximumPanelWidth, width));
}

// Keep the top of a zoomed phone visible when the document grows.
@interface GSPhoneDocument : NSView
@end
@implementation GSPhoneDocument
- (BOOL)isFlipped {
  return YES;
}
@end

@interface GSPanelDivider : NSView
@property(nonatomic, copy) void (^resize)(CGFloat width, BOOL finished);
@end

@implementation GSPanelDivider {
  CGFloat origin, initialWidth;
}
- (BOOL)mouseDownCanMoveWindow {
  return NO;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
  return YES;
}
- (void)resetCursorRects {
  [self addCursorRect:self.bounds cursor:NSCursor.resizeLeftRightCursor];
}
- (void)drawRect:(NSRect)dirty {
  [[NSColor.separatorColor colorWithAlphaComponent:.22] setFill];
  NSRectFillUsingOperation(NSMakeRect(0, 10, 1, MAX(0, NSHeight(self.bounds) - 20)), NSCompositingOperationSourceOver);
  [NSColor.tertiaryLabelColor setFill];
  [[NSBezierPath
      bezierPathWithRoundedRect:NSMakeRect(3, NSMidY(self.bounds) - 18, 3, 36)
                        xRadius:1.5
                        yRadius:1.5] fill];
}
- (void)mouseDown:(NSEvent *)event {
  origin = event.locationInWindow.x;
  initialWidth = NSWidth(self.superview.bounds);
  if (event.clickCount == 2) {
    initialWidth = panelWidth;
    self.resize(panelWidth, YES);
  }
}
- (void)mouseDragged:(NSEvent *)event {
  self.resize(initialWidth + origin - event.locationInWindow.x, NO);
}
- (void)mouseUp:(NSEvent *)event {
  self.resize(initialWidth + origin - event.locationInWindow.x, YES);
}
@end

@implementation GSPanel {
  GSPanelDivider *divider;
  NSScrollView *viewport;
  NSPopUpButton *picker;
  NSButton *closeButton, *homeButton, *screenshotButton, *retry, *powerButton;
  NSTextField *status;
  GSScreen *screen;
  NSString *scope, *layoutKey;
  NSLayoutConstraint *collapsed, *ideal;
  NSUInteger generation, stateQuery;
  BOOL openingForRun;
}
- (instancetype)initWithFrame:(NSRect)frame {
  if (!(self = [super initWithFrame:frame]))
    return nil;
  self.hidden = YES;
  self.wantsLayer = YES;

  self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  divider = [GSPanelDivider new];
  divider.toolTip = @"Drag to resize the simulator. Double-click to reset.";
  __weak GSPanel *weak = self;
  divider.resize = ^(CGFloat width, BOOL finished) {
    [weak resizePanel:width finished:finished];
  };
  [self addSubview:divider];
  viewport = [NSScrollView new];
  viewport.drawsBackground = NO;
  viewport.documentView = [GSPhoneDocument new];
  viewport.hasVerticalScroller = YES;
  viewport.autohidesScrollers = YES;
  viewport.hidden = YES;
  [self addSubview:viewport];
  picker = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  picker.target = self;
  picker.action = @selector(selectPhone:);
  picker.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
  [self addSubview:picker];
  closeButton = [self button:@"xmark"
                       title:@"Hide simulator (⌥⌘S)"
                      action:@selector(toggle)];
  homeButton = [self button:@"house" title:@"Home" action:@selector(home)];
  screenshotButton = [self button:@"camera"
                            title:@"Save simulator screenshot to Downloads"
                           action:@selector(takeScreenshot)];
  screenshotButton.enabled = NO;
  powerButton = [self button:@"power"
                       title:@"Shut down selected simulator"
                      action:@selector(confirmShutdown)];
  powerButton.enabled = NO;
  if (!stopping)
    stopping = [NSMutableSet set];
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(updateStates:)
             name:NSPopUpButtonWillPopUpNotification
           object:picker];
  [NSNotificationCenter.defaultCenter
      addObserver:self
         selector:@selector(updateStates:)
             name:NSApplicationDidBecomeActiveNotification
           object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(powerChanged:)
                                             name:@"GSDevicePowerChanged"
                                           object:nil];
  retry = [NSButton buttonWithTitle:@"Retry"
                             target:self
                             action:@selector(retryDevice)];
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
  ideal = [self.widthAnchor constraintEqualToConstant:panelWidth];
  // Prefer the current window size over a saved width from a larger display.
  ideal.priority = NSLayoutPriorityWindowSizeStayPut - 1;
  ideal.active = !self.hidden;
  NSLayoutConstraint *room = [self.widthAnchor
      constraintLessThanOrEqualToAnchor:self.superview.widthAnchor
                               constant:-terminalReserve];
  room.priority = 950;
  room.active = YES;
  [self.widthAnchor constraintGreaterThanOrEqualToConstant:0].active = YES;
}
- (CGFloat)preferredPanelWidth {
  return ideal.constant;
}
- (void)resizePanel:(CGFloat)width finished:(BOOL)finished {
  if (self.hidden || !scope)
    return;
  if (self.resizeSidebar && self.resizeSidebar(width))
    return;
  ideal.constant =
      clampWidth(MIN(width, NSWidth(self.superview.bounds) - terminalReserve));
  [self.superview layoutSubtreeIfNeeded];
  if (finished)
    [self saveLayout:YES];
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
- (void)setSharedHeaderVisible:(BOOL)visible {
  if (closeButton.hidden == visible)
    return;
  closeButton.hidden = visible;
  self.needsLayout = YES;
}
- (void)layout {
  [super layout];
  CGFloat width = NSWidth(self.bounds), height = NSHeight(self.bounds);
  CGFloat top = height - self.safeAreaInsets.top;
  divider.frame = NSMakeRect(0, 0, 10, top);
  CGFloat controls = width + (closeButton.hidden ? 26 : -6);
  picker.frame = NSMakeRect(16, top - 36, MAX(10, controls - 155), 26);
  powerButton.frame = NSMakeRect(controls - 132, top - 36, 28, 26);
  homeButton.frame = NSMakeRect(controls - 100, top - 36, 28, 26);
  screenshotButton.frame = NSMakeRect(controls - 68, top - 36, 28, 26);
  closeButton.frame = NSMakeRect(width - 42, top - 36, 28, 26);
  status.frame = NSMakeRect(16, height / 2 - 35, MAX(width - 32, 1), 50);
  retry.frame = NSMakeRect(width / 2 - 50, height / 2 - 76, 100, 30);
  if (screen && screen.aspectRatio > 0) {
    // At the default width show the entire phone. Enlarge the actual
    // Metal view beyond that, even on displays too short for a full phone.
    CGFloat available = MAX(0, top - 56);
    CGFloat base = MIN(available, (panelWidth - 20) / screen.aspectRatio);
    CGFloat h = MAX(
        0, MIN(base * width / panelWidth, (width - 20) / screen.aspectRatio));
    CGFloat w = h * screen.aspectRatio;
    CGFloat visible = MIN(available, h);
    viewport.frame = NSMakeRect(10, 10 + (available - visible) / 2,
                                MAX(0, width - 20), visible);
    if (w > viewport.contentSize.width) {
      w = viewport.contentSize.width;
      h = w / screen.aspectRatio;
    }
    NSView *document = viewport.documentView;
    document.frame = NSMakeRect(0, 0, viewport.contentSize.width, h);
    screen.frame = NSMakeRect((NSWidth(document.bounds) - w) / 2, 0, w, h);
    [screen setNeedsDisplay:YES];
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

- (NSURL *)screenshotDirectory {
  return [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory
                                              inDomains:NSUserDomainMask]
      .firstObject;
}

- (void)resetScreenshotIcon {
  [NSObject
      cancelPreviousPerformRequestsWithTarget:self
                                     selector:@selector(resetScreenshotIcon)
                                       object:nil];
  screenshotButton.image =
      [NSImage imageWithSystemSymbolName:@"camera"
                accessibilityDescription:screenshotButton.toolTip];
}

- (void)takeScreenshot {
  NSString *identifier = picker.selectedItem.representedObject;
  if (!screen || !identifier || !screenshotButton.enabled)
    return;

  // Capture the selected device, independent of the panel's scale and scroll.
  NSUInteger current = generation;
  NSURL *directory = self.screenshotDirectory;
  NSDate *date = NSDate.date;
  [self resetScreenshotIcon];
  screenshotButton.enabled = NO;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    // Some simctl versions interpret "-" as a literal filename. Stage a
    // complete PNG before moving it into Downloads without replacing files.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *temporary = [[fm.temporaryDirectory
        URLByAppendingPathComponent:NSUUID.UUID.UUIDString]
        URLByAppendingPathExtension:@"png"];
    BOOL captured =
        simctl(@[
          @"io", identifier, @"screenshot", @"--type=png", temporary.path
        ]) != nil;
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd HH.mm.ss.SSS";
    NSString *name = [NSString
        stringWithFormat:@"GhosttySim %@.png", [formatter stringFromDate:date]];
    NSURL *file = [directory URLByAppendingPathComponent:name];
    NSError *error = nil;
    BOOL saved = captured && file &&
                 [fm moveItemAtURL:temporary toURL:file error:&error];
    if (!saved)
      [fm removeItemAtURL:temporary error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (current != self->generation)
        return;
      self->screenshotButton.enabled = YES;
      if (!saved) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Couldn’t save simulator screenshot";
        alert.informativeText = error.localizedDescription
                                    ?: @"Check that the simulator is running "
                                       @"and Downloads is available.";
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
        return;
      }
      self->screenshotButton.image =
          [NSImage imageWithSystemSymbolName:@"checkmark"
                    accessibilityDescription:@"Screenshot saved to Downloads"];
      [self performSelector:@selector(resetScreenshotIcon)
                 withObject:nil
                 afterDelay:1];
    });
  });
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
  viewport.hidden = YES;
  homeButton.enabled = NO;
  screenshotButton.enabled = NO;
  [self resetScreenshotIcon];
  powerButton.enabled = NO;
}
- (NSDictionary *)settings {
  return [NSUserDefaults.standardUserDefaults dictionaryForKey:scope] ?: @{};
}
- (void)saveLayout:(BOOL)visible {
  NSMutableDictionary *layout = [NSMutableDictionary dictionary];
  if ([layoutKey isEqual:scope])
    layout[@"udid"] = self.settings[@"udid"] ?: @"";
  layout[@"visible"] = @(visible);
  layout[@"width"] = @(ideal.constant);
  [NSUserDefaults.standardUserDefaults setObject:layout forKey:layoutKey];
}
- (void)saveDevice:(NSString *)device {
  NSMutableDictionary *settings = [self.settings mutableCopy];
  settings[@"udid"] = device ?: @"";
  [NSUserDefaults.standardUserDefaults setObject:settings forKey:scope];
}
- (void)restore {
  if (!self.window)
    return;
  scope = GSWorkspace.shared.key ?: @"sim.v1.standalone";
  layoutKey = [GSWorkspace.shared.sidebarKey stringByAppendingString:@".simulator"]
                  ?: scope;
  NSDictionary *layout = [NSUserDefaults.standardUserDefaults dictionaryForKey:layoutKey];
  // Seed the shared layout once from the first active workspace on upgrade.
  NSDictionary *source = layout ?: self.settings;
  ideal.constant = clampWidth([source[@"width"] doubleValue]);
  self.hidden = ![source[@"visible"] boolValue];
  if (!layout)
    [self saveLayout:!self.hidden];
  collapsed.active = self.hidden;
  ideal.active = !self.hidden;
  if (self.didRestore)
    self.didRestore(openingForRun);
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
    openingForRun = YES;
    [self toggle];
    openingForRun = NO;
  }
  if (!identifier.length)
    return
        @{@"error" : @"Select a simulator in the panel, then retry gsim run."};
  if ([stopping containsObject:identifier])
    return @{@"error" : @"Simulator is shutting down. Retry after shutdown."};
  if ([NSUserDefaults.standardUserDefaults boolForKey:offKey(identifier)]) {
    if (expected)
      return @{@"error" : @"Simulator was shut down."};
    [NSUserDefaults.standardUserDefaults removeObjectForKey:offKey(identifier)];
    [self refresh];
  }
  if (!screen) {
    if (!retry.hidden ||
        (picker.enabled && !picker.selectedItem.representedObject))
      return @{@"error" : status.stringValue};
    return @{@"udid" : identifier, @"ready" : @NO};
  }
  return @{@"udid" : identifier, @"ready" : @YES};
}
- (void)toggle {
  [self saveLayout:self.hidden];
  [self restore];
}
- (void)refresh {
  [self detach];
  retry.title = @"Retry";
  status.stringValue = @"Looking for simulators…";
  retry.hidden = YES;
  picker.enabled = NO;
  [picker removeAllItems];
  [picker addItemWithTitle:@"Select a simulator…"];
  NSUInteger current = generation;
  __weak GSPanel *weak = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSDictionary *rows = deviceList();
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
  BOOL booted = NO;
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
      markDevice(picker.lastItem, device[@"state"]);
      if ([preferred isEqual:identifier]) {
        match = picker.lastItem;
        booted = [device[@"state"] isEqual:@"Booted"];
      }
    }
  }
  picker.enabled = picker.numberOfItems > 1;
  if (match) {
    [picker selectItem:match];
    NSString *identifier = match.representedObject;
    if ([stopping containsObject:identifier] ||
        (!booted &&
         [NSUserDefaults.standardUserDefaults boolForKey:offKey(identifier)])) {
      [self showStopped:identifier];
      return;
    }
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
    [self saveDevice:nil];
    [self refresh];
    return;
  }
  [self saveDevice:identifier];
  [self detach];
  if ([stopping containsObject:identifier]) {
    [self showStopped:identifier];
    return;
  }
  [NSUserDefaults.standardUserDefaults removeObjectForKey:offKey(identifier)];
  retry.title = @"Retry";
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
      panel->generation++; // Discard state queries started during boot.
      if (ready) {
        markDevice(panel->picker.selectedItem, @"Booted");
        panel->powerButton.enabled = YES;
        [panel->picker synchronizeTitleAndSelectedItem];
      }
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
      panel->screenshotButton.enabled = YES;
      [panel->viewport.documentView addSubview:view];
      panel->viewport.hidden = NO;
      [panel->viewport.contentView scrollToPoint:NSZeroPoint];
      panel.needsLayout = YES;
    });
  });
}

- (void)retryDevice {
  if (picker.selectedItem.representedObject)
    [self selectPhone:picker];
  else
    [self refresh];
}

- (void)updateStates:(NSNotification *)note {
  if (!self.window || self.hidden || !picker.enabled)
    return;
  NSUInteger current = generation, query = ++stateQuery;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSDictionary *rows = deviceList();
    NSMutableDictionary *states = [NSMutableDictionary dictionary];
    for (NSArray *devices in rows.allValues)
      for (NSDictionary *device in devices)
        states[device[@"udid"]] = device[@"state"];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (current != self->generation || query != self->stateQuery || !rows)
        return;
      for (NSMenuItem *item in self->picker.itemArray) {
        if (!item.representedObject)
          continue;
        NSString *state = states[item.representedObject] ?: @"Unavailable";
        markDevice(item, state);
        if (item == self->picker.selectedItem && self->screen &&
            [state isEqual:@"Shutdown"])
          [self showStopped:item.representedObject];
      }
      [self->picker synchronizeTitleAndSelectedItem];
    });
  });
}

- (void)showStopped:(NSString *)identifier {
  [self detach];
  BOOL pending = [stopping containsObject:identifier];
  [NSUserDefaults.standardUserDefaults setBool:YES forKey:offKey(identifier)];
  status.stringValue = pending ? @"Shutting down…" : @"Simulator is shut down.";
  retry.title = @"Start";
  retry.hidden = pending;
}

- (void)powerChanged:(NSNotification *)note {
  NSString *identifier = note.object;
  if (self.hidden || !self.window)
    return;
  if (![picker.selectedItem.representedObject isEqual:identifier]) {
    [self updateStates:nil];
    return;
  }
  if ([note.userInfo[@"failed"] boolValue]) {
    [self detach];
    status.stringValue = @"Shutdown failed. Reconnect and try again.";
    retry.title = @"Reconnect";
    retry.hidden = NO;
    [self updateStates:nil];
    return;
  }
  [self showStopped:identifier];
  markDevice(picker.selectedItem, [stopping containsObject:identifier]
                                      ? @"Shutting down"
                                      : @"Shutdown");
  [picker synchronizeTitleAndSelectedItem];
}

- (void)confirmShutdown {
  NSString *identifier = picker.selectedItem.representedObject;
  if (!identifier || !powerButton.enabled)
    return;
  NSUInteger current = generation;
  NSAlert *alert = [NSAlert new];
  alert.messageText =
      [NSString stringWithFormat:@"Shut down %@?", picker.title];
  alert.informativeText =
      @"This stops all apps on this simulator in every workspace that uses it. "
      @"Installed apps and data stay on the device.";
  [alert addButtonWithTitle:@"Cancel"];
  [alert addButtonWithTitle:@"Shut Down"].hasDestructiveAction = YES;
  [alert beginSheetModalForWindow:self.window
                completionHandler:^(NSModalResponse result) {
                  if (result == NSAlertSecondButtonReturn &&
                      current == self->generation)
                    [self shutdownDevice:identifier];
                }];
}

- (void)shutdownDevice:(NSString *)identifier {
  if (![picker.selectedItem.representedObject isEqual:identifier] ||
      !powerButton.enabled || [stopping containsObject:identifier])
    return;
  [stopping addObject:identifier];
  [NSNotificationCenter.defaultCenter
      postNotificationName:@"GSDevicePowerChanged"
                    object:identifier];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    BOOL success = simctl(@[ @"shutdown", identifier ]) != nil;
    dispatch_async(dispatch_get_main_queue(), ^{
      [stopping removeObject:identifier];
      if (!success)
        [NSUserDefaults.standardUserDefaults
            removeObjectForKey:offKey(identifier)];
      [NSNotificationCenter.defaultCenter
          postNotificationName:@"GSDevicePowerChanged"
                        object:identifier
                      userInfo:@{
                        @"failed" : @(!success)
                      }];
    });
  });
}
@end
