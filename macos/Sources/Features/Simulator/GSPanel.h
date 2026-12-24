#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface GSPanel : NSView
@property(nonatomic, copy, nullable) void (^returnFocus)(void);
- (void)toggle;
@end
NS_ASSUME_NONNULL_END
