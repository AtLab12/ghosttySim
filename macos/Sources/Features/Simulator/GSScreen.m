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
  id context, devices, phone, port;
  NSString *deviceID;

  id<MTLCommandQueue> queue;
  id<MTLRenderPipelineState> pipeline;
  id<MTLTexture> texture;
  id backing;
  NSUUID *token;
}
- (void)start;
- (void)stop;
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
@end
