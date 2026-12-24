#import "GSScreen.h"
@import AppKit;
@import MetalKit;
@import IOSurface;
#import <dlfcn.h>
#import <malloc/malloc.h>

// Private runtime interface, checked against Xcode 27.3 on Apple silicon.
@interface NSObject (SimRuntime)
+ (id)sharedServiceContextForDeveloperDir:(NSString *)path
                                    error:(NSError **)error;
- (id)defaultDeviceSetWithError:(NSError **)error;
- (NSArray *)availableDevices;
- (NSUUID *)UDID;
- (id)io;
- (NSArray *)ioPorts;
- (NSArray *)deviceIOPorts;
- (id)descriptor;
- (unsigned)displayClass;
- (id)framebufferSurface;
- (void)registerCallbackWithUUID:(NSUUID *)key
        damageRectanglesCallback:(void (^)(id))block;
- (void)registerCallbackWithUUID:(NSUUID *)key
        ioSurfacesChangeCallback:(void (^)(id))block;
- (void)unregisterDamageRectanglesCallbackWithUUID:(NSUUID *)key;
- (void)unregisterIOSurfacesChangeCallbackWithUUID:(NSUUID *)key;
- (instancetype)initWithDevice:(id)device error:(NSError **)error;
- (void)sendWithMessage:(void *)buffer
           freeWhenDone:(BOOL)free
        completionQueue:(dispatch_queue_t)queue
             completion:(void (^)(NSError *))completion;
@end

static NSString *run(NSString *path, NSArray *args) {
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:path];
  task.arguments = args;
  NSPipe *pipe = [NSPipe pipe];
  task.standardOutput = pipe;
  if (![task launchAndReturnError:nil])
    return nil;
  NSData *data = pipe.fileHandleForReading.readDataToEndOfFile;
  [task waitUntilExit];
  if (task.terminationStatus)
    return nil;
  return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
      stringByTrimmingCharactersInSet:NSCharacterSet
                                          .whitespaceAndNewlineCharacterSet];
}
static void check(BOOL condition, NSString *reason) {
  if (!condition)
    @throw [NSException exceptionWithName:@"Connection"
                                   reason:reason
                                 userInfo:nil];
}
@interface GSScreen () {
  id context, devices, phone, port, hid;
  void *(*mouseMessage)(CGPoint *, CGPoint *, int, int, BOOL);
  void *(*buttonMessage)(int, int, int);
  void *(*keyMessage)(int, int);
  NSString *deviceID;

  id<MTLCommandQueue> queue;
  id<MTLRenderPipelineState> pipeline;
  id<MTLTexture> texture;
  id backing;
  NSUUID *token;
  NSMutableIndexSet *held;
  BOOL touching;
  CGPoint last;
}
- (void)start;
- (void)stop;
- (void)releaseInputs;
@end

@implementation GSScreen
- (void)connectPhone {
  NSString *dev = run(@"/usr/bin/xcode-select", @[ @"-p" ]);
  NSString *kit = [dev.stringByDeletingLastPathComponent
      stringByAppendingPathComponent:
          @"SharedFrameworks/SimulatorKit.framework/SimulatorKit"];
  check(dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/"
               "CoreSimulator",
               RTLD_NOW | RTLD_GLOBAL) != NULL,
        @"CoreSimulator unavailable.");
  void *lib = dlopen(kit.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
  if (!lib)
    check(NO, [NSString stringWithUTF8String:dlerror()]);
  NSError *err = nil;
  context = [NSClassFromString(@"SimServiceContext")
      sharedServiceContextForDeveloperDir:dev
                                    error:&err];
  devices = [context defaultDeviceSetWithError:&err];
  check(devices != nil, err.localizedDescription ?: @"No simulator service.");
  for (id d in [devices availableDevices]) {
    if ([d UDID] && [[[d UDID] UUIDString] isEqual:deviceID])
      phone = d;
  }
  check(phone != nil, @"Device not found.");
  id io = [phone io];
  NSArray *ports = [io respondsToSelector:@selector(ioPorts)]
                       ? [io ioPorts]
                       : [io deviceIOPorts];
  for (id p in ports) {
    id d = [p descriptor];
    if (![d respondsToSelector:@selector(framebufferSurface)])
      continue;
    id state = [d performSelector:@selector(state)];
    if ([state displayClass] == 0) {
      port = d;
      break;
    }
  }
  check(
      port != nil,
      @"No display port. Wait for the simulator to finish booting and retry.");
  id surface = [port framebufferSurface];
  IOSurfaceRef s = (__bridge IOSurfaceRef)surface;
  if (s)
    NSLog(@"Surface %zux%zu, format %08x, bytes/pixel %zu",
          IOSurfaceGetWidth(s), IOSurfaceGetHeight(s),
          IOSurfaceGetPixelFormat(s), IOSurfaceGetBytesPerElement(s));
  mouseMessage = dlsym(lib, "IndigoHIDMessageForMouseNSEvent");
  buttonMessage = dlsym(lib, "IndigoHIDMessageForButton");
  keyMessage = dlsym(lib, "IndigoHIDMessageForKeyboardArbitrary");
  Class client = NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient");
  hid = [[client alloc] initWithDevice:phone error:&err];

  check(hid && mouseMessage && buttonMessage && keyMessage,
        err.localizedDescription ?: @"HID unavailable");
}
- (void)sendHID:(void *)buffer {
  if (!buffer)
    return;
  [hid sendWithMessage:buffer
          freeWhenDone:YES
       completionQueue:dispatch_get_main_queue()
            completion:^(NSError *err) {
              if (err)
                NSLog(@"Input failed: %@", err);
            }];
}
// Xcode 27.3 creates two 160-byte payloads after a 32-byte header.
// Each payload needs normalized, top-left-origin x/y instead of AppKit
// coordinates.
- (void)finger:(CGPoint)location down:(BOOL)down {
  CGPoint point = location;
  uint8_t *m = mouseMessage(&point, NULL, 0x32, down ? 1 : 2, NO);
  if (!m)
    return;
  uint32_t stride = 0;
  if (malloc_size(m) >= 32)
    memcpy(&stride, m + 24, 4);
  if (stride != 160 || malloc_size(m) < 32 + 2 * stride || m[28] != 2) {
    free(m);
    NSLog(@"Unsupported SimulatorKit touch format");
    return;
  }
  for (int i = 0; i < 2; i++)
    memcpy(m + 60 + i * stride, &location, sizeof(location));
  [self sendHID:m];
}
- (void)home {
  [self sendHID:buttonMessage(0, 1, 0x33)];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC),
                 dispatch_get_main_queue(), ^{
                   [self sendHID:self->buttonMessage(0, 2, 0x33)];
                 });
}

// macOS virtual key positions -> USB HID keyboard page (0x07).
static unsigned usage(unsigned code) {
  static const unsigned char keys[128] = {
      4,          22,         7,          9,         11,        10,
      29,         27,         6,          25,        100,       5,
      20,         26,         8,          21,        28,        23,
      30,         31,         32,         33,        35,        34,
      46,         38,         36,         45,        37,        39,
      48,         18,         24,         47,        12,        19,
      40,         15,         13,         52,        14,        51,
      49,         54,         56,         17,        16,        55,
      43,         44,         53,         42,        0,         41,
      0,          0,          225,        0,         226,       224,
      229,        230,        228,        0,         [76] = 88, [117] = 76,
      [123] = 80, [124] = 79, [125] = 81, [126] = 82};
  return code < 128 ? keys[code] : 0;
}
- (void)keyboard:(unsigned)code down:(BOOL)down {
  if (usage(code))
    [self sendHID:keyMessage(usage(code), down ? 1 : 2)];
}

static NSString *shader =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct Out { float4 position [[position]]; float2 uv; };\n"
     "vertex Out surfaceQuad(uint i [[vertex_id]]) {\n"
     " float2 uv=float2(i & 1, i >> 1);\n"
     " return {float4(uv.x*2-1,1-uv.y*2,0,1),uv}; }\n"
     "fragment float4 pixel(Out in [[stage_in]],texture2d<float> screen "
     "[[texture(0)]]) {\n"
     " constexpr sampler s(filter::linear, address::clamp_to_edge);\n"
     " return float4(screen.sample(s,in.uv).rgb,1); }";

+ (instancetype)openDevice:(NSString *)identifier failure:(NSString **)reason {
  GSScreen *screen =
      [[self alloc] initWithFrame:NSZeroRect
                           device:MTLCreateSystemDefaultDevice()];
  @try {
    check(screen != nil, @"Metal unavailable.");
    screen->deviceID = [identifier copy];
    [screen connectPhone];
    [screen start];
    return screen;
  } @catch (NSException *exception) {
    [screen stop];
    *reason = exception.reason;
    return nil;
  }
}
- (BOOL)resignFirstResponder {
  [self releaseInputs];
  return [super resignFirstResponder];
}
- (BOOL)acceptsFirstResponder {
  return YES;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
  return YES;
}
- (void)useSurface:(id)value {
  if (!token || !value)
    return;
  IOSurfaceRef s = (__bridge IOSurfaceRef)value;
  check(IOSurfaceGetPixelFormat(s) == 0x42475241, @"Expected a BGRA display.");
  MTLTextureDescriptor *desc = [MTLTextureDescriptor
      texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                   width:IOSurfaceGetWidth(s)
                                  height:IOSurfaceGetHeight(s)
                               mipmapped:NO];
  desc.storageMode = MTLStorageModeShared;
  desc.usage = MTLTextureUsageShaderRead;
  texture = [self.device newTextureWithDescriptor:desc iosurface:s plane:0];
  check(texture != nil, @"Cannot import IOSurface into Metal.");
  backing = value;
  _aspectRatio = (CGFloat)texture.width / texture.height;
  self.superview.needsLayout = YES;
  [self setNeedsDisplay:YES];
}
- (void)start {
  held = [NSMutableIndexSet indexSet];
  self.paused = YES;

  self.enableSetNeedsDisplay = YES;
  self.clearColor = MTLClearColorMake(.02, .02, .02, 1);
  NSError *err = nil;
  id<MTLLibrary> lib = [self.device newLibraryWithSource:shader
                                                 options:nil
                                                   error:&err];
  check(lib != nil, err.localizedDescription ?: @"Metal unavailable");
  MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
  desc.vertexFunction = [lib newFunctionWithName:@"surfaceQuad"];
  desc.fragmentFunction = [lib newFunctionWithName:@"pixel"];
  desc.colorAttachments[0].pixelFormat = self.colorPixelFormat;
  pipeline = [self.device newRenderPipelineStateWithDescriptor:desc error:&err];
  check(pipeline != nil, err.localizedDescription ?: @"Metal pipeline failed");
  queue = [self.device newCommandQueue];
  token = [NSUUID UUID];
  __weak GSScreen *weak = self;
  [port registerCallbackWithUUID:token
        damageRectanglesCallback:^(id rects) {
          dispatch_async(dispatch_get_main_queue(), ^{
            [weak setNeedsDisplay:YES];
          });
        }];
  [port registerCallbackWithUUID:token
        ioSurfacesChangeCallback:^(id value) {
          dispatch_async(dispatch_get_main_queue(), ^{
            GSScreen *view = weak;
            if (!view || !view->token)
              return;
            @try {
              [view useSurface:[view->port framebufferSurface]];
            } @catch (NSException *exception) {
              NSLog(@"Simulator surface: %@", exception.reason);
            }
          });
        }];
  [self useSurface:[port framebufferSurface]];
  check(texture != nil, @"No display yet. Please retry.");
}
- (void)stop {
  [self releaseInputs];
  if (token) {
    @try {
      [port unregisterDamageRectanglesCallbackWithUUID:token];
      [port unregisterIOSurfacesChangeCallbackWithUUID:token];
    } @catch (NSException *exception) {
      NSLog(@"Simulator cleanup: %@", exception.reason);
    }
    token = nil;
  }
}
- (void)drawRect:(NSRect)rect {
  if (!texture)
    return;
  MTLRenderPassDescriptor *pass = self.currentRenderPassDescriptor;
  if (!pass)
    return;
  id<MTLCommandBuffer> cb = [queue commandBuffer];
  id<MTLRenderCommandEncoder> enc =
      [cb renderCommandEncoderWithDescriptor:pass];
  [enc setRenderPipelineState:pipeline];
  [enc setFragmentTexture:texture atIndex:0];
  [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
          vertexStart:0
          vertexCount:4];
  [enc endEncoding];

  [cb presentDrawable:self.currentDrawable];
  [cb commit];
}
- (void)touch:(NSEvent *)event down:(BOOL)down {
  CGPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  last = CGPointMake(
      fmax(0, fmin(1, p.x / self.bounds.size.width)),
      fmax(0, fmin(1, self.isFlipped ? p.y / self.bounds.size.height
                                     : 1 - p.y / self.bounds.size.height)));
  [self finger:last down:down];
  touching = down;
}
- (void)mouseDown:(NSEvent *)e {
  [self.window makeFirstResponder:self];
  [self touch:e down:YES];
}
- (void)mouseDragged:(NSEvent *)e {
  if (touching)
    [self touch:e down:YES];
}
- (void)mouseUp:(NSEvent *)e {
  if (touching)
    [self touch:e down:NO];
}
- (void)rightMouseDown:(NSEvent *)e {
  [self home];
}
- (void)keyDown:(NSEvent *)e {
  if (e.keyCode == 53) {
    [self home];
    return;
  }
  if (e.modifierFlags & NSEventModifierFlagCommand) {
    [super keyDown:e];
    return;
  }
  [held addIndex:e.keyCode];
  [self keyboard:e.keyCode down:YES];
}
- (void)keyUp:(NSEvent *)e {
  if ([held containsIndex:e.keyCode]) {
    [self keyboard:e.keyCode down:NO];
    [held removeIndex:e.keyCode];
  }
}
- (void)flagsChanged:(NSEvent *)e {
  if (!usage(e.keyCode))
    return;
  if ([held containsIndex:e.keyCode])
    [self keyUp:e];
  else {
    [held addIndex:e.keyCode];
    [self keyboard:e.keyCode down:YES];
  }
}
- (void)releaseInputs {
  if (touching) {
    [self finger:last down:NO];
    touching = NO;
  }
  [held enumerateIndexesUsingBlock:^(NSUInteger code, BOOL *stop) {
    [self keyboard:(unsigned)code down:NO];
  }];
  [held removeAllIndexes];
}
@end
