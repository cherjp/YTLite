#import <Foundation/Foundation.h>
#import "MPCUpdateParser.h"

NS_ASSUME_NONNULL_BEGIN

/// SDK-independent Activity values. `startTimestamp` and `endTimestamp`
/// are Unix epoch values. The Discord Social SDK expects milliseconds.
@interface MPCActivity : NSObject {
@private
    NSString *_details;
    NSString *_state;
    NSString *_largeImage;
    NSString *_largeText;
    NSString *_smallImage;
    NSString *_smallText;
    NSNumber *_startTimestamp;
    NSNumber *_endTimestamp;
    NSArray *_buttons;
}
@property (nonatomic, copy) NSString *details;
@property (nonatomic, copy) NSString *state;
@property (nonatomic, copy) NSString *largeImage;
@property (nonatomic, copy) NSString *largeText;
@property (nonatomic, copy) NSString *smallImage;
@property (nonatomic, copy) NSString *smallText;
@property (nonatomic, strong, nullable) NSNumber *startTimestamp;
@property (nonatomic, strong, nullable) NSNumber *endTimestamp;
@property (nonatomic, copy) NSArray<NSDictionary<NSString *, NSString *> *> *buttons;
@end

/// Builds the same default Watching activity as YTPlus-Discord-RPC.
/// Returns nil for a stopped update, which should clear presence instead.
/// `now` and `position` are in milliseconds so a seek does not move the clock.
FOUNDATION_EXPORT MPCActivity * _Nullable MPCActivityFromUpdate(MPCMediaUpdate *update, int64_t nowMilliseconds, int64_t positionMilliseconds);

NS_ASSUME_NONNULL_END
