#import "GSWorkspace.h"
#import <sys/socket.h>
#import <sys/un.h>
#import <unistd.h>

static FILE *request(NSString *path, NSString *json) {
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
- (NSString *)keyForID:(NSString *)identifier {
  return [NSString stringWithFormat:@"sim.v1.%@.%@", _path, identifier];
}
- (void)selectID:(NSString *)identifier {
  NSString *key = identifier ? [self keyForID:identifier] : nil;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self->_key == key || [self->_key isEqual:key])
      return;
    self->_key = key;
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"GSWorkspaceChanged"
                      object:self];
  });
}
- (BOOL)snapshot {
  FILE *query = request(
      _path, @"{\"id\":\"list\",\"method\":\"workspace.list\",\"params\":{}}");
  NSArray *rows = readMessage(query)[@"result"][@"workspaces"];
  if (query)
    fclose(query);
  if (![rows isKindOfClass:NSArray.class])
    return NO;
  NSString *focused = nil;
  for (NSDictionary *row in rows)
    if ([row[@"focused"] boolValue])
      focused = row[@"workspace_id"];
  [self selectID:focused];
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
  if (readMessage(events)[@"result"] && [self snapshot]) {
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
        if ([msg[@"event"] isEqual:@"workspace_focused"] && identifier) {
          [self selectID:identifier];
        } else if ([msg[@"event"] isEqual:@"workspace_closed"] && identifier) {
          NSString *key = [self keyForID:identifier];
          dispatch_async(dispatch_get_main_queue(), ^{
            [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
          });
          if (![self snapshot])
            break;
        } else if ([data[@"workspace"][@"focused"] boolValue]) {
          [self selectID:data[@"workspace"][@"workspace_id"]];
        }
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
        [self selectID:nil];
        [NSThread sleepForTimeInterval:1];
      }
  });
}
@end
