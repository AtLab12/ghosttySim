#import "GSRunBridge.h"
#import "../../../gsim/Endpoint.h"
#import "GSPanel.h"
#import "GSWorkspace.h"

static NSHashTable<GSPanel *> *panels;

static NSDictionary *resolve(NSDictionary *request) {
  NSString *session = request[@"session"];
  NSString *workspace = request[@"workspace"];
  if (![session isKindOfClass:NSString.class] ||
      ![workspace isKindOfClass:NSString.class])
    return @{@"error" : @"Invalid workspace request."};
  NSString *key = GSWorkspace.shared.key;
  if (session.length || workspace.length) {
    if (!session.length || !workspace.length ||
        ![key isEqualToString:[NSString stringWithFormat:@"sim.v1.%@.%@",
                                                         session, workspace]])
      return @{
        @"error" : @"The calling Herdr workspace is not active in GhosttySim. "
                   @"Switch to it and retry."
      };
  } else if (key) {
    return @{@"error" : @"Run from a pane in the active Herdr workspace."};
  }
  GSPanel *target = nil;
  for (GSPanel *panel in panels) {
    if (!panel.window)
      continue;
    if (panel.window.isKeyWindow || panel.window.isMainWindow) {
      target = panel;
      break;
    }
    if (panel.window.isVisible)
      target = panel;
  }
  if (!target)
    return @{@"error" : @"Open a GhosttySim terminal window first."};
  return [target prepareForRun:request[@"expected"]];
}

// Only device discovery and panel presentation cross this boundary.
// No executable, arguments, or working directory are accepted by the GUI.
static CFDataRef receiveRun(CFMessagePortRef port, SInt32 type, CFDataRef bytes,
                            void *info) {
  @autoreleasepool {
    id request = bytes && CFDataGetLength(bytes) < 8192
                     ? [NSJSONSerialization
                           JSONObjectWithData:(__bridge NSData *)bytes
                                      options:0
                                        error:nil]
                     : nil;
    NSDictionary *response = [request isKindOfClass:NSDictionary.class]
                                 ? resolve(request)
                                 : @{@"error" : @"Invalid gsim request."};
    return CFBridgingRetain([NSJSONSerialization dataWithJSONObject:response
                                                            options:0
                                                              error:nil]);
  }
}
void GSRegisterRunPanel(GSPanel *panel) {
  static CFMessagePortRef server;
  if (!panels)
    panels = [NSHashTable weakObjectsHashTable];
  [panels addObject:panel];
  if (server)
    return;
  server = CFMessagePortCreateLocal(NULL, (__bridge CFStringRef)GSRunEndpoint(),
                                    receiveRun, NULL, NULL);
  if (server)
    CFMessagePortSetDispatchQueue(server, dispatch_get_main_queue());
  else
    NSLog(@"gsim: could not register local endpoint. Is GhosttySim already "
          @"running?");
}
