#import <Foundation/Foundation.h>

/// One local Herdr session with a single attached client.
@interface GSWorkspace : NSObject
@property(class, readonly) GSWorkspace *shared;
@property(nonatomic, readonly, copy) NSString *key;
@property(nonatomic, readonly, copy) NSString *workspaceLabel;
@property(nonatomic, readonly, copy) NSString *checkout;
@property(nonatomic, readonly, copy) NSString *sidebarKey;
@property(nonatomic, readonly, copy) NSString *socketPath;
+ (NSDictionary *)resourceSnapshotAtPath:(NSString *)path
    NS_SWIFT_NAME(resourceSnapshot(at:));
+ (NSDictionary<NSString *, id> *)sendMethod:(NSString *)method
                                     params:(NSDictionary *)params
                                     atPath:(NSString *)path
    NS_SWIFT_NAME(send(_:params:at:));
- (void)start;
@end
