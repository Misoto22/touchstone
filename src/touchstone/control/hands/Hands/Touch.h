#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sends events as a finger or a keyboard would, without waiting for an app to come to rest.
/// XCTest can do that, but offers only calls that wait, which takes two seconds for a tap.
@interface Touch : NSObject
/// Each step is a place in points and the second at which the finger is there.
+ (void)moveAlong:(NSArray<NSArray<NSNumber *> *> *)steps orientation:(NSInteger)orientation completionHandler:(void (^)(void))done;
+ (void)type:(NSString *)text completionHandler:(void (^)(void))done;
@end

NS_ASSUME_NONNULL_END
