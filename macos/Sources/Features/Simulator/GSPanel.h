#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface GSPanel : NSView
@property(nonatomic, copy, nullable) void (^returnFocus)(void);
@property(nonatomic, copy, nullable) void (^didRestore)(BOOL openedForRun);
- (void)setSharedHeaderVisible:(BOOL)visible;
- (void)toggle;
- (NSDictionary *)prepareForRun:(nullable NSString *)expected;
@end
NS_ASSUME_NONNULL_END
