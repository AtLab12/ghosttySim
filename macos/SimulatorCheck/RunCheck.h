// Run only against the dedicated gsimtest server. The child processes exercise
// the real CLI and simulator panel with temporary configs and no project edits.
static void checkRun(GSPanel *panel) {
  NSString *binary =
      NSProcessInfo.processInfo.environment[@"GSIM_CHECK_BINARY"];
  if (!binary)
    return;
  NSString *tmp = [NSTemporaryDirectory()
      stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  NSString *project = [tmp stringByAppendingPathComponent:@"Example App"];
  NSString *sub = [project stringByAppendingPathComponent:@"Sources"];
  NSString *configs = [tmp stringByAppendingPathComponent:@"gsim/projects"];
  NSFileManager *fm = NSFileManager.defaultManager;
  for (NSString *path in @[ sub, configs ])
    NSCAssert([fm createDirectoryAtPath:path
                  withIntermediateDirectories:YES
                                   attributes:nil
                                        error:nil],
              @"create test folder");
  void (^writeConfig)(NSString *, NSString *) =
      ^(NSString *name, NSString *config) {
        NSCAssert([config writeToFile:[tmp stringByAppendingPathComponent:name]
                           atomically:YES
                             encoding:NSUTF8StringEncoding
                                error:nil],
                  @"write config");
      };
  writeConfig(@"gsim/config.toml",
              @"[commands.run]\ncommand=\"/usr/bin/printf\"\nargs=[\"global "
              @"%s\",\"{device.udid}\"]");
  NSString *socket =
      [NSHomeDirectory() stringByAppendingPathComponent:
                             @".config/herdr/sessions/gsimtest/herdr.sock"];
  NSString *udid = @"7025A137-BB03-45D7-BBB5-9B9F27BED910";
  void (^run)(NSString *, int, NSString *, BOOL) =
      ^(NSString *workspace, int code, NSString *expected, BOOL change) {
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:binary];
        task.currentDirectoryURL = [NSURL fileURLWithPath:sub];
        task.arguments = @[ @"run" ];
        NSMutableDictionary *env =
            NSProcessInfo.processInfo.environment.mutableCopy;
        env[@"XDG_CONFIG_HOME"] = tmp;
        env[@"HERDR_WORKSPACE_ID"] = workspace;
        env[@"HERDR_SOCKET_PATH"] = socket;
        task.environment = env;
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        NSCAssert([task launchAndReturnError:nil], @"launch cli");
        if (change) {
          waitUntil(
              ^BOOL {
                return [fm fileExistsAtPath:
                               [tmp stringByAppendingPathComponent:@"started"]];
              },
              @"runner started");
          focus(@"w2");
          [fm createFileAtPath:[tmp stringByAppendingPathComponent:@"finish"]
                      contents:nil
                    attributes:nil];
        }
        waitUntil(
            ^BOOL {
              return !task.running;
            },
            @"runner completed");
        NSString *actual = [[NSString alloc]
            initWithData:pipe.fileHandleForReading.readDataToEndOfFile
                encoding:NSUTF8StringEncoding];
        NSLog(@"exit %d, output %@", task.terminationStatus, actual);
        NSCAssert(task.terminationStatus == code && [actual isEqual:expected],
                  @"unexpected CLI output");
      };
  run(@"w2", 1, @"", NO);
  NSCAssert(panel.hidden, @"wrong workspace must stay closed");
  run(@"w1", 0, [@"global " stringByAppendingString:udid], NO);
  NSCAssert(!panel.hidden, @"run reveals saved device");
  writeConfig(
      @"gsim/projects/wide.toml",
      [NSString
          stringWithFormat:
              @"[project]\nroot=\"%@\"\n[commands.run]\ncommand=\"false\"",
              tmp]);
  writeConfig(
      @"gsim/projects/nested.toml",
      [NSString
          stringWithFormat:@"[project]\nroot=\"%@\"\n[commands.run]\ncommand="
                           @"\"/bin/sh\"\nargs=[\n\"-c\",\n\"touch ../started "
                           @"&& while [ ! -e ../finish ]; do sleep 0.1; done; "
                           @"echo $GSIM_WORKSPACE_ID $GSIM_DEVICE_UDID $1; "
                           @"exit 42\",\n\"test\",\"prefix {device.udid}\"]",
                           project]);
  run(@"w1", 42, [NSString stringWithFormat:@"w1 %@ prefix %@\n", udid, udid],
      YES);
  NSCAssert(panel.hidden, @"runner did not steal focus");
  run(@"w2", 1, @"", NO);
  NSCAssert(!panel.hidden, @"missing assignment reveals picker");
  [panel toggle];
  focus(@"w1");
  if (!panel.hidden)
    [panel toggle];
  [fm removeItemAtPath:tmp error:nil];
}
