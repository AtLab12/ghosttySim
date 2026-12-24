#import <MetalKit/MetalKit.h>
@interface GSScreen : MTKView
@property(readonly) CGFloat aspectRatio;
+ (instancetype)openDevice:(NSString *)identifier failure:(NSString **)reason;
- (void)stop;
- (void)home;
- (void)releaseInputs;
@end
