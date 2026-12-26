#import "GSWorkspace.h"
#import <sys/socket.h>
#import <sys/un.h>
#import <unistd.h>

static FILE *requestPeer(NSString *path, NSString *json, pid_t *peer) {
  struct sockaddr_un addr = {.sun_family = AF_UNIX};
  if (strlcpy(addr.sun_path, path.fileSystemRepresentation,
              sizeof(addr.sun_path)) >= sizeof(addr.sun_path))
    return NULL;
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0)
    return NULL;
  int on = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
  struct timeval limit = {4, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
  if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
    if (peer) {
      socklen_t size = sizeof(*peer);
      getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, peer, &size);
    }
    NSData *bytes = [[json stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    if (write(fd, bytes.bytes, bytes.length) == (ssize_t)bytes.length) {
      FILE *file = fdopen(fd, "r");
      if (file)
        return file;
    }
  }
  close(fd);
  return NULL;
}

static FILE *request(NSString *path, NSString *json) {
  return requestPeer(path, json, NULL);
}

static NSDictionary *readMessage(FILE *file) {
  if (!file)
    return nil;
  size_t size = 0;
  char *bytes = fgetln(file, &size);
  if (!bytes || !size || bytes[size - 1] != '\n')
    return nil;
  id data = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:bytes
                                                                   length:size]
                                            options:0
                                              error:nil];
  return [data isKindOfClass:NSDictionary.class] && !data[@"error"] ? data
                                                                    : nil;
}

@implementation GSWorkspace {
  NSString *_path;
}
+ (GSWorkspace *)shared {
  static GSWorkspace *instance;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    instance = [GSWorkspace new];
  });
  return instance;
}
- (NSString *)socketPath {
  return _path;
}

+ (NSDictionary *)sendMethod:(NSString *)method params:(NSDictionary *)params atPath:(NSString *)path {
  NSDictionary *payload = @{@"id": @"gsim", @"method": method, @"params": params};
  NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
  if (!json)
    return nil;
  FILE *file = request(path, [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]);
  if (!file)
    return nil;
  id result = readMessage(file)[@"result"];
  fclose(file);
  return [result isKindOfClass:NSDictionary.class] ? result : nil;
}

// One snapshot covers background tabs as well as the visible panes. Discard
// command lines and terminal metadata before returning to the UI.
+ (NSDictionary *)resourceSnapshotAtPath:(NSString *)path {
  pid_t server = 0;
  FILE *query = requestPeer(path, @"{\"id\":\"stats\",\"method\":\"session.snapshot\",\"params\":{}}", &server);
  if (!query)
    return nil;
  NSDictionary *snapshot = readMessage(query)[@"result"][@"snapshot"];
  fclose(query);
  NSArray *spaces = snapshot[@"workspaces"], *panes = snapshot[@"panes"];
  if (![spaces isKindOfClass:NSArray.class] || ![panes isKindOfClass:NSArray.class])
    return nil;

  NSMutableArray *rows = [NSMutableArray array];
  NSMutableDictionary *roots = [NSMutableDictionary dictionary];
  for (NSDictionary *space in spaces) {
    NSString *key = space[@"workspace_id"];
    if (![key isKindOfClass:NSString.class])
      return nil;
    roots[key] = [NSMutableSet set];
    [rows addObject:@{@"id": key, @"title": space[@"label"] ?: key,
                      @"number": space[@"number"] ?: @0, @"focused": space[@"focused"] ?: @NO}];
  }
  BOOL partial = server <= 0;
  for (NSDictionary *pane in panes) {
    @autoreleasepool {
      NSString *identifier = pane[@"pane_id"];
      NSMutableSet *pids = roots[pane[@"workspace_id"]];
      if (!identifier || !pids)
        return nil;
      NSDictionary *result = [self sendMethod:@"pane.process_info"
                                      params:@{@"pane_id": identifier} atPath:path];
      if (!result)
        return nil;
      NSDictionary *info = result[@"process_info"];
      NSNumber *shell = info[@"shell_pid"];
      if ([shell isKindOfClass:NSNumber.class] && shell.intValue > 0)
        [pids addObject:shell];
      else
        partial = YES;
      NSArray *foreground = info[@"foreground_processes"];
      if ([foreground isKindOfClass:NSArray.class])
        for (NSDictionary *process in foreground) {
          NSNumber *pid = process[@"pid"];
          if ([pid isKindOfClass:NSNumber.class] && pid.intValue > 0)
            [pids addObject:pid];
        }
    }
  }
  NSMutableDictionary *owners = [NSMutableDictionary dictionary];
  for (NSString *key in roots)
    for (NSNumber *pid in roots[key])
      owners[pid] = key;
  return @{@"workspaces": rows, @"owners": owners, @"server": @(server), @"partial": @(partial)};
}

- (NSString *)sidebarKey {
  return _key ? [@"GhosttySim.sidebar.v1." stringByAppendingString:_path] : nil;
}
- (NSString *)keyForID:(NSString *)identifier {
  return [NSString stringWithFormat:@"sim.v1.%@.%@", _path, identifier];
}
- (void)publish:(NSArray *)rows closed:(NSString *)closed {
  NSMutableDictionary *live = [NSMutableDictionary dictionary];
  NSString *focused = nil, *label = nil;
  for (NSDictionary *row in rows) {
    NSString *identifier = row[@"workspace_id"];
    if (![identifier isKindOfClass:NSString.class] || !identifier.length)
      return;
    NSString *key = [self keyForID:identifier];
    NSDictionary *tree = row[@"worktree"];
    NSString *path = [tree isKindOfClass:NSDictionary.class] ? tree[@"checkout_path"] : nil;
    live[key] = [path isKindOfClass:NSString.class] ? path : @"";
    if ([row[@"focused"] boolValue]) {
      focused = key;
      label = [row[@"label"] isKindOfClass:NSString.class] ? row[@"label"] : identifier;
    }
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    NSString *checkout = focused ? live[focused] : nil;
    BOOL changed = !((self->_key == focused || [self->_key isEqual:focused]) &&
                     (self->_checkout == checkout || [self->_checkout isEqual:checkout]));
    self->_key = focused;
    self->_checkout = checkout;
    self->_workspaceLabel = label;
    if (closed)
      [NSUserDefaults.standardUserDefaults removeObjectForKey:closed];
    if (changed)
      [NSNotificationCenter.defaultCenter postNotificationName:@"GSWorkspaceChanged" object:self];
    // Only reconcile after a successful list, never on a socket disconnect.
    if (rows || closed)
      [NSNotificationCenter.defaultCenter postNotificationName:@"GSWorkspaceRoster" object:self
          userInfo:@{@"session": self->_path, @"live": rows ? live : NSNull.null,
                     @"closed": closed ?: @""}];
  });
}
- (BOOL)snapshot:(NSString *)closed {
  FILE *query = request(
      _path, @"{\"id\":\"list\",\"method\":\"workspace.list\",\"params\":{}}");
  NSArray *rows = readMessage(query)[@"result"][@"workspaces"];
  if (query)
    fclose(query);
  if (![rows isKindOfClass:NSArray.class]) {
    if (closed)
      [self publish:nil closed:closed];
    return NO;
  }
  [self publish:rows closed:closed];
  return YES;
}
- (void)watch {
  // Subscribe before taking a snapshot so navigation during startup is queued.
  FILE *events = request(
      _path, @"{\"id\":\"watch\",\"method\":\"events.subscribe\",\"params\":{"
             @"\"subscriptions\":[{\"type\":\"workspace.focused\"},{\"type\":"
             @"\"workspace.closed\"},{\"type\":\"workspace.created\"}]}}");
  if (!events)
    return;
  if (readMessage(events)[@"result"] && [self snapshot:nil]) {
    struct timeval forever = {0, 0};
    setsockopt(fileno(events), SOL_SOCKET, SO_RCVTIMEO, &forever,
               sizeof(forever));
    while (YES)
      @autoreleasepool {
        NSDictionary *msg = readMessage(events);
        if (!msg)
          break;
        NSDictionary *data = msg[@"data"];
        NSString *identifier = data[@"workspace_id"];
        NSString *closed = [msg[@"event"] isEqual:@"workspace_closed"] && identifier
            ? [self keyForID:identifier] : nil;
        if (![self snapshot:closed])
          break;
      }
  }
  fclose(events);
}
- (void)start {
  if (_path)
    return;
  NSDictionary *env = NSProcessInfo.processInfo.environment;
  NSString *dir =
      env[@"XDG_CONFIG_HOME"]
          ?: [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
  dir = [dir stringByAppendingPathComponent:@"herdr"];
  if ([env[@"HERDR_SESSION"] length])
    dir = [dir
        stringByAppendingPathComponent:
            [@"sessions" stringByAppendingPathComponent:env[@"HERDR_SESSION"]]];
  _path = env[@"HERDR_SOCKET_PATH"]
              ?: [dir stringByAppendingPathComponent:@"herdr.sock"];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    while (YES)
      @autoreleasepool {
        [self watch];
        [self publish:nil closed:nil];
        [NSThread sleepForTimeInterval:1];
      }
  });
}
@end
