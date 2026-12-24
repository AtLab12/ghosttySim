// Isolated device selection for CLI tests. Never bind the app's normal port.
#import "../gsim/Endpoint.h"

static CFDataRef reply(CFMessagePortRef port, SInt32 type, CFDataRef data,
                       void *context) {
  NSString *device = NSProcessInfo.processInfo.environment[@"TEST_UDID"];
  NSDictionary *result = @{@"udid" : device, @"ready" : @YES};
  return CFBridgingRetain([NSJSONSerialization dataWithJSONObject:result
                                                          options:0
                                                            error:nil]);
}

int main(void) {
  @autoreleasepool {
    NSString *suffix =
        NSProcessInfo.processInfo.environment[@"GSIM_TEST_ENDPOINT"];
    if (![suffix hasPrefix:@"worktree-"] ||
        !NSProcessInfo.processInfo.environment[@"TEST_UDID"])
      return 1;
    CFMessagePortRef port = CFMessagePortCreateLocal(
        NULL, (__bridge CFStringRef)GSRunEndpoint(), reply, NULL, NULL);
    if (!port)
      return 1;
    CFMessagePortSetDispatchQueue(port, dispatch_get_main_queue());
    puts("ready");
    fflush(stdout);
    dispatch_main();
  }
}
