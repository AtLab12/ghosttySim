#import "Endpoint.h"
#import <CommonCrypto/CommonDigest.h>
#import <errno.h>
#import <stdlib.h>
#import <sys/stat.h>

__attribute__((noreturn)) static void fail(NSString *reason) {
  fprintf(stderr, "gsim: %s\n", reason.UTF8String);
  exit(1);
}

static NSString *trim(NSString *value) {
  return [value
      stringByTrimmingCharactersInSet:NSCharacterSet
                                          .whitespaceAndNewlineCharacterSet];
}

// A deliberately small TOML subset: named sections, double-quoted strings
// and string arrays. Never evaluate config in the shell.
static NSDictionary *parse(NSString *file) {
  NSError *error = nil;
  NSString *text = [NSString stringWithContentsOfFile:file
                                             encoding:NSUTF8StringEncoding
                                                error:&error];
  if (!text)
    fail([NSString
        stringWithFormat:@"%@ — %@", file, error.localizedDescription]);
  NSString *section = nil, *pending = nil;
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  NSMutableDictionary *targets = [NSMutableDictionary dictionary];
  NSMutableDictionary *destination = values;
  NSInteger lineNumber = 0;
  for (NSString *raw in [text componentsSeparatedByString:@"\n"]) {
    lineNumber++;
    NSString *where =
        [NSString stringWithFormat:@"%@:%ld", file, (long)lineNumber];
    BOOL quoted = NO;
    NSUInteger end = raw.length;
    for (NSUInteger i = 0; i < raw.length; i++) {
      unichar c = [raw characterAtIndex:i];
      if (c == '\\' && quoted) {
        i++;
        continue;
      }
      if (c == '"')
        quoted = !quoted;
      if (c == '#' && !quoted) {
        end = i;
        break;
      }
    }
    NSString *line = trim([raw substringToIndex:end]);
    if (!line.length)
      continue;
    if (pending) {
      line = [pending stringByAppendingFormat:@" %@", line];
      pending = nil;
    }
    if ([line isEqual:@"[project]"] || [line isEqual:@"[commands.run]"]) {
      destination = values;
      section = line;
      continue;
    }
    if ([line rangeOfString:@"^\\[targets\\.[A-Za-z0-9_-]+\\]$"
                    options:NSRegularExpressionSearch].location != NSNotFound) {
      NSString *identifier = [line substringWithRange:NSMakeRange(9, line.length - 10)];
      if (targets[identifier])
        fail([where stringByAppendingString:@" — duplicate run target"]);
      destination = targets[identifier] = [NSMutableDictionary dictionary];
      section = line;
      continue;
    }
    NSRange sep = [line rangeOfString:@"="];
    if (!section || sep.location == NSNotFound)
      fail([where
          stringByAppendingString:
              @" — expected [project] or [commands.run] and key = value"]);
    NSString *key = trim([line substringToIndex:sep.location]);
    NSString *value = trim([line substringFromIndex:NSMaxRange(sep)]);
    BOOL array = [key isEqual:@"args"];
    if (!([section isEqual:@"[project]"]
              ? ([key isEqual:@"root"] || [key isEqual:@"default_target"])
              : ([key isEqual:@"command"] || array ||
                 (destination != values && ([key isEqual:@"name"] || [key isEqual:@"path"])))) ||
        destination[key])
      fail([where
          stringByAppendingFormat:@" — unknown or duplicate setting %@", key]);
    if (array && [value hasPrefix:@"["] && ![value hasSuffix:@"]"]) {
      pending = line;
      continue;
    }
    id parsed = [NSJSONSerialization
        JSONObjectWithData:[value dataUsingEncoding:NSUTF8StringEncoding]
                   options:NSJSONReadingFragmentsAllowed
                     error:nil];
    if (array) {
      if (![parsed isKindOfClass:NSArray.class])
        fail([where stringByAppendingString:
                        @" — args must be an array of double-quoted strings"]);
    } else if (![parsed isKindOfClass:NSString.class] || ![parsed length]) {
      fail([where stringByAppendingFormat:
                      @" — %@ must be a nonempty double-quoted string", key]);
    }
    for (id part in array ? parsed : @[ parsed ]) {
      if (![part isKindOfClass:NSString.class] ||
          [part rangeOfString:@"\0"].location != NSNotFound)
        fail([where stringByAppendingString:@" — invalid string"]);
    }
    destination[key] = parsed;
  }
  if (pending)
    fail([file stringByAppendingString:@" — incomplete args array"]);
  if (targets.count || values[@"default_target"]) {
    if (!values[@"root"] || !targets[values[@"default_target"] ?: @""])
      fail([file stringByAppendingString:@" — specify root and a valid default_target"]);
    for (NSDictionary *target in targets.allValues) {
      NSString *path = target[@"path"];
      if (!target[@"name"] || !target[@"command"] || !path ||
          path.isAbsolutePath || [path hasPrefix:@"~"] ||
          [path.pathComponents containsObject:@".."])
        fail([file stringByAppendingString:@" — targets need name, command and checkout-relative path"]);
    }
    values[@"targets"] = targets;
  }
  values[@"source"] = text;
  return values;
}

static NSString *canonical(NSString *path) {
  // The configured app subdirectory may only exist on the linked branch.
  // Resolve the nearest existing parent consistently (including /private/var).
  NSString *full = path.stringByExpandingTildeInPath.stringByStandardizingPath;
  if (!full.isAbsolutePath)
    return full;
  NSString *parent = full;
  while (parent.length > 1 &&
         ![NSFileManager.defaultManager fileExistsAtPath:parent])
    parent = parent.stringByDeletingLastPathComponent;
  NSString *resolved = parent.stringByResolvingSymlinksInPath;
  return [resolved
      stringByAppendingString:[full substringFromIndex:parent.length]];
}

static BOOL containsPath(NSString *root, NSString *path) {
  return [root isEqual:path] || [root isEqual:@"/"] ||
         [path hasPrefix:[root stringByAppendingString:@"/"]];
}

// Ignore inherited Git context (e.g. from a hook). Discovery must describe
// the directory where the user invoked gsim.
static NSString *gitOutput(NSArray *arguments) {
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/git"];
  task.arguments = arguments;
  NSMutableDictionary *env = NSProcessInfo.processInfo.environment.mutableCopy;
  [env removeObjectsForKeys:@[
    @"GIT_DIR", @"GIT_WORK_TREE", @"GIT_COMMON_DIR"
  ]];
  task.environment = env;
  NSPipe *pipe = [NSPipe pipe];
  task.standardOutput = pipe;
  task.standardError = NSFileHandle.fileHandleWithNullDevice;
  if (![task launchAndReturnError:nil])
    return nil;
  NSData *data = pipe.fileHandleForReading.readDataToEndOfFile;
  [task waitUntilExit];
  return task.terminationStatus
             ? nil
             : [[NSString alloc] initWithData:data
                                     encoding:NSUTF8StringEncoding];
}

static NSString *checkoutRoot(NSString *cwd) {
  NSString *top = gitOutput(@[ @"rev-parse", @"--show-toplevel" ]);
  if (![top hasSuffix:@"\n"])
    return nil;
  NSString *path = canonical([top substringToIndex:top.length - 1]);
  return path.isAbsolutePath && containsPath(path, cwd) ? path : nil;
}

// The first porcelain record is the main checkout. Require membership in
// this exact worktree list, never a matching name, remote or branch.
static NSString *primaryCheckout(NSString *checkout) {
  NSString *list = gitOutput(@[ @"worktree", @"list", @"--porcelain", @"-z" ]);
  NSString *primary = nil;
  for (NSString *field in [list componentsSeparatedByString:@"\0"]) {
    if ([field isEqual:@"bare"])
      return nil;
    if (![field hasPrefix:@"worktree "])
      continue;
    NSString *path = canonical([field substringFromIndex:9]);
    if (!primary)
      primary = path;
    if ([path isEqual:checkout])
      return [primary isEqual:checkout] ? nil : primary;
  }
  return nil;
}

static NSString *buildDirectory(NSString *path);

static NSDictionary *configuration(NSString *directory, BOOL inspect) {
  NSString *cwd = canonical(NSFileManager.defaultManager.currentDirectoryPath);
  NSString *checkout = checkoutRoot(cwd);
  NSString *primary = checkout ? primaryCheckout(checkout) : nil;
  NSString *repo = primary ?: checkout;
  NSDictionary *project = nil;
  NSString *projectFile = nil;
  NSString *folder = [directory stringByAppendingPathComponent:@"projects"];
  NSString *global = [directory stringByAppendingPathComponent:@"config.toml"];
  NSString *selected = global, *root = nil;
  NSMutableSet *roots = [NSMutableSet set];
  NSInteger best = 0;
  NSError *error = nil;
  NSArray *files =
      [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder
                                                        error:&error];
  if (!files && error.code != NSFileReadNoSuchFileError)
    fail(error.localizedDescription);
  for (NSString *name in files) {
    if (![name.pathExtension isEqual:@"toml"] || [name hasPrefix:@"."])
      continue;
    NSString *file = [folder stringByAppendingPathComponent:name];
    NSDictionary *entry = parse(file);
    NSString *path = canonical(entry[@"root"]);
    if ([path isEqual:repo]) {
      project = entry;
      projectFile = file;
    }
    if (!path.isAbsolutePath)
      fail([file stringByAppendingString:
                     @" — set [project] root to an absolute path or ~/…"]);
    NSString *candidate = path;
    NSInteger rank = 2;
    // Explicit roots inside this checkout win. Map a main-checkout config
    // even when the linked checkout is nested under the main working tree.
    if (primary && !containsPath(checkout, path) &&
        containsPath(primary, path)) {
      NSString *suffix = [path substringFromIndex:primary.length];
      candidate = canonical([checkout stringByAppendingString:suffix]);
      if (!containsPath(checkout, candidate))
        continue;
      rank = 1;
    }
    if (!containsPath(candidate, cwd))
      continue;
    if ([roots containsObject:path])
      fail([@"Duplicate gsim project root " stringByAppendingString:path]);
    [roots addObject:path];
    if (rank > best || (rank == best && candidate.length > root.length)) {
      best = rank;
      selected = file;
      root = candidate;
    }
  }
  NSDictionary *targets = project[@"targets"];
  if (inspect || targets) {
    if (!repo)
      fail(@"Open a Git checkout to configure run targets.");
    // Git recreates the administrative directory when a worktree is replaced.
    NSString *gitDir = gitOutput(@[ @"rev-parse", @"--absolute-git-dir" ]);
    struct stat info;
    if (![gitDir hasSuffix:@"\n"] ||
        stat([gitDir substringToIndex:gitDir.length - 1].fileSystemRepresentation, &info))
      fail(@"Cannot identify the active Git worktree.");
    NSString *identity = [NSString stringWithFormat:@"%@:%llu:%lld:%ld", checkout,
        (unsigned long long)info.st_ino, (long long)info.st_birthtimespec.tv_sec,
        info.st_birthtimespec.tv_nsec];
    NSString *state = [directory stringByAppendingPathComponent:
        [@"worktrees/" stringByAppendingString:buildDirectory(identity).lastPathComponent]];
    NSString *saved = [NSString stringWithContentsOfFile:state encoding:NSUTF8StringEncoding error:nil];
    NSString *override = saved && targets[saved] ? saved : nil;
    NSString *identifier = override ?: project[@"default_target"];
    if (inspect) {
      NSString *filename = [buildDirectory(repo).lastPathComponent stringByAppendingString:@".toml"];
      return @{
        @"repo": repo, @"checkout": checkout,
        @"file": projectFile ?: [folder stringByAppendingPathComponent:filename],
        @"source": project[@"source"] ?: @"", @"targets": targets ?: @{},
        @"defaultTarget": project[@"default_target"] ?: @"",
        @"override": override ?: @"", @"state": state,
        @"legacyCommand": project[@"command"] ?: @"", @"legacyArgs": project[@"args"] ?: @[]
      };
    }
    NSDictionary *target = targets[identifier];
    root = canonical([checkout stringByAppendingPathComponent:target[@"path"]]);
    BOOL directoryExists = NO;
    if (!containsPath(checkout, root) ||
        ![NSFileManager.defaultManager fileExistsAtPath:root isDirectory:&directoryExists] ||
        !directoryExists)
      fail([NSString stringWithFormat:@"Check target %@ — missing or outside this checkout: %@",
                                     target[@"name"], root]);
    return @{ @"file": projectFile, @"root": root, @"checkout": checkout,
              @"buildRoot": [checkout stringByAppendingFormat:@"\n%@", identifier],
              @"command": target[@"command"], @"args": target[@"args"] ?: @[],
              @"target": identifier };
  }
  if (![NSFileManager.defaultManager fileExistsAtPath:selected])
    fail([NSString
        stringWithFormat:
            @"Create %@ with:\n[commands.run]\ncommand = \"flutter\"\nargs = "
            @"[\"run\", \"-d\", \"{device.udid}\"]",
            global]);
  NSDictionary *config = parse(selected);
  if (!config[@"command"])
    fail([selected
        stringByAppendingString:@" — missing [commands.run] command"]);
  if (!root && config[@"root"])
    fail(@"Move project-specific configuration into gsim/projects/*.toml.");
  return @{
    @"file" : selected,
    @"root" : root ?: cwd,
    @"checkout" : checkout ?: root ?: cwd,
    @"buildRoot" : root ?: checkout ?: cwd,
    @"command" : config[@"command"],
    @"args" : config[@"args"] ?: @[]
  };
}

// Build paths must remain stable across branch changes and separate even
// identically named checkouts. Runners decide how to use this directory.
static NSString *buildDirectory(NSString *path) {
  NSData *bytes = [path dataUsingEncoding:NSUTF8StringEncoding];
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
  NSMutableString *key = [NSMutableString string];
  for (NSUInteger i = 0; i < 16; ++i)
    [key appendFormat:@"%02x", digest[i]];
  return [[NSHomeDirectory() stringByAppendingPathComponent:
                                 @"Library/Caches/dev.atlab12.ghosttysim/build"]
      stringByAppendingPathComponent:key];
}

static NSString *resolveDevice(NSDictionary *env) {
  CFMessagePortRef port =
      CFMessagePortCreateRemote(NULL, (__bridge CFStringRef)GSRunEndpoint());
  if (!port)
    fail(@"Open the updated GhosttySim app first.");
  NSMutableDictionary *request = [@{
    @"session" : env[@"HERDR_SOCKET_PATH"] ?: @"",
    @"workspace" : env[@"HERDR_WORKSPACE_ID"] ?: @""
  } mutableCopy];
  double deadline = NSProcessInfo.processInfo.systemUptime + 180;
  while (NSProcessInfo.processInfo.systemUptime < deadline)
    @autoreleasepool {
      NSData *body = [NSJSONSerialization dataWithJSONObject:request
                                                     options:0
                                                       error:nil];
      CFDataRef reply = NULL;
      SInt32 result =
          CFMessagePortSendRequest(port, 1, (__bridge CFDataRef)body, 3, 15,
                                   kCFRunLoopDefaultMode, &reply);
      if (result != kCFMessagePortSuccess || !reply)
        fail(@"GhosttySim did not respond. Check the app and retry.");
      id response =
          [NSJSONSerialization JSONObjectWithData:CFBridgingRelease(reply)
                                          options:0
                                            error:nil];
      if (![response isKindOfClass:NSDictionary.class])
        fail(@"Invalid GhosttySim response.");
      if (response[@"error"])
        fail(response[@"error"]);
      NSString *udid = response[@"udid"];
      if (![[NSUUID alloc] initWithUUIDString:udid])
        fail(@"Invalid simulator identifier.");
      if ([response[@"ready"] boolValue]) {
        CFRelease(port);
        return udid;
      }
      if (!request[@"expected"])
        fprintf(stderr, "gsim: waiting for simulator %s…\n", udid.UTF8String);
      request[@"expected"] = udid;
      [NSThread sleepForTimeInterval:.2];
    }
  fail(@"Simulator did not become ready in three minutes.");
}

int main(int argc, char **argv) {
  @autoreleasepool {
    BOOL inspect = argc == 2 && !strcmp(argv[1], "--targets");
    if (argc == 4 && !strcmp(argv[1], "run") && !strcmp(argv[2], "--from64")) {
      NSData *data = [[NSData alloc] initWithBase64EncodedString:@(argv[3]) options:0];
      NSString *path = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
      if (!path.isAbsolutePath || chdir(path.fileSystemRepresentation))
        fail(@"Cannot open the active Herdr directory.");
    } else if (!inspect && (argc != 2 || strcmp(argv[1], "run") != 0)) {
      fprintf(stderr, "Usage: gsim run\n");
      return 64;
    }
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    NSString *base = env[@"XDG_CONFIG_HOME"];
    if (!base.isAbsolutePath)
      base = [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
    NSDictionary *config =
        configuration([base stringByAppendingPathComponent:@"gsim"], inspect);
    if (inspect) {
      NSData *json = [NSJSONSerialization dataWithJSONObject:config options:0 error:nil];
      [NSFileHandle.fileHandleWithStandardOutput writeData:json];
      return 0;
    }
    NSString *udid = resolveDevice(env);
    NSString *root = config[@"root"];
    if (chdir(root.fileSystemRepresentation) != 0)
      fail([@"Cannot enter " stringByAppendingString:root]);
    NSString *build = buildDirectory(config[@"buildRoot"]);
    NSDictionary *exports = @{
      @"GSIM_TARGET" : config[@"target"] ?: @"",
      @"GSIM_WORKTREE_ROOT" : config[@"checkout"],
      @"GSIM_BUILD_DIR" : build,
      @"GSIM_DEVICE_UDID" : udid,
      @"GSIM_PROJECT_ROOT" : root,
      @"GSIM_CONFIG_PATH" : config[@"file"],
      @"GSIM_WORKSPACE_ID" : env[@"HERDR_WORKSPACE_ID"] ?: @"",
      @"PWD" : root
    };
    for (NSString *key in exports)
      if (setenv(key.UTF8String, [exports[key] UTF8String], 1))
        fail(@"Could not set run environment.");
    NSString *command = [config[@"command"] stringByExpandingTildeInPath];
    NSArray *args = config[@"args"];
    char **execArgs = calloc(args.count + 2, sizeof(char *));
    if (!execArgs)
      fail(@"Out of memory.");
    execArgs[0] = strdup(command.fileSystemRepresentation);
    for (NSUInteger i = 0; i < args.count; i++) {
      NSString *arg =
          [args[i] stringByReplacingOccurrencesOfString:@"{device.udid}"
                                             withString:udid];
      arg = [arg stringByReplacingOccurrencesOfString:@"{build.dir}"
                                           withString:build];
      execArgs[i + 1] = strdup(arg.UTF8String);
      if (!execArgs[i + 1])
        fail(@"Out of memory.");
    }
    // Preserve the terminal, PATH, signals, interactive input, and exit status.
    execvp(execArgs[0], execArgs);
    int err = errno;
    fprintf(stderr, "gsim: cannot run %s (%s). Check %s\n", execArgs[0],
            strerror(err), [config[@"file"] fileSystemRepresentation]);
    return err == ENOENT ? 127 : 126;
  }
}
