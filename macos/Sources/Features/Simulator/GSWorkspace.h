#import <Foundation/Foundation.h>

/// One local Herdr session with a single attached client.
@interface GSWorkspace : NSObject
@property(class, readonly) GSWorkspace *shared;
@property(nonatomic, readonly, copy) NSString *key;
- (void)start;
@end
