#import <Foundation/Foundation.h>
#import <unistd.h>

// A login-session Mach port, shared by the bundled CLI and the Mac app.
// The integration harness uses a different name from the installed app.
static inline NSString *GSRunEndpoint(void) {
  NSString *suffix =
      NSProcessInfo.processInfo.environment[@"GSIM_TEST_ENDPOINT"]
          ?: @"default";
  return [NSString stringWithFormat:@"dev.atlab12.ghosttysim.run.v1.%u.%@",
                                    getuid(), suffix];
}
