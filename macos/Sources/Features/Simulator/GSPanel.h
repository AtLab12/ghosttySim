#import <AppKit/AppKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface GSPanel : NSView
@property(nonatomic, copy, nullable) void (^returnFocus)(void);
@property(nonatomic, copy, nullable) void (^didRestore)(BOOL openedForRun);
@property(nonatomic, copy, nullable) BOOL (^resizeSidebar)(CGFloat width);
@property(nonatomic, readonly) CGFloat preferredPanelWidth;
- (void)setSharedHeaderVisible:(BOOL)visible;
- (void)toggle;
- (NSDictionary *)prepareForRun:(nullable NSString *)expected;
@end
NS_ASSUME_NONNULL_END
