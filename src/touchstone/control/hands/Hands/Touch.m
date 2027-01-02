#import "Touch.h"

// Not in the headers of XCTest. This runs in a simulator and never ships.
@interface XCPointerEventPath : NSObject
- (instancetype)initForTouchAtPoint:(CGPoint)point offset:(double)offset;
- (instancetype)initForTextInput;
- (void)moveToPoint:(CGPoint)point atOffset:(double)offset;
- (void)liftUpAtOffset:(double)offset;
- (void)typeText:(NSString *)text atOffset:(double)offset typingSpeed:(NSUInteger)speed shouldRedact:(BOOL)redact;
@end

@interface XCSynthesizedEventRecord : NSObject
- (instancetype)initWithName:(NSString *)name interfaceOrientation:(NSInteger)orientation;
- (void)addPointerEventPath:(XCPointerEventPath *)path;
@end

@protocol Synthesizer
- (void)synthesizeEvent:(XCSynthesizedEventRecord *)event completion:(void (^)(BOOL, NSError *_Nullable))completion;
@end

@interface NSObject (Hands)
+ (id)sharedDevice;
- (id<Synthesizer>)eventSynthesizer;
@end

@implementation Touch
+ (void)send:(XCPointerEventPath *)path orientation:(NSInteger)orientation completionHandler:(void (^)(void))done {
    XCSynthesizedEventRecord *event = [[NSClassFromString(@"XCSynthesizedEventRecord") alloc] initWithName:@"Touch" interfaceOrientation:orientation];
    [event addPointerEventPath:path];
    id device = [NSClassFromString(@"XCUIDevice") sharedDevice];
    [[device eventSynthesizer] synthesizeEvent:event completion:^(BOOL ok, NSError *error) { done(); }];
}

+ (void)moveAlong:(NSArray<NSArray<NSNumber *> *> *)steps orientation:(NSInteger)orientation completionHandler:(void (^)(void))done {
    CGPoint (^place)(NSArray<NSNumber *> *) = ^(NSArray<NSNumber *> *step) { return CGPointMake(step[0].doubleValue, step[1].doubleValue); };
    XCPointerEventPath *path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTouchAtPoint:place(steps.firstObject) offset:0];
    for (NSUInteger at = 1; at < steps.count; at++) { [path moveToPoint:place(steps[at]) atOffset:steps[at][2].doubleValue]; }
    [path liftUpAtOffset:MAX(steps.lastObject[2].doubleValue, 0.05)];
    [self send:path orientation:orientation completionHandler:done];
}

+ (void)type:(NSString *)text completionHandler:(void (^)(void))done {
    XCPointerEventPath *path = [[NSClassFromString(@"XCPointerEventPath") alloc] initForTextInput];
    [path typeText:text atOffset:0 typingSpeed:60 shouldRedact:NO];
    [self send:path orientation:1 completionHandler:done];
}
@end
