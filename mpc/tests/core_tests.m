#import <Foundation/Foundation.h>
#import "MPCActivity.h"
#import "MPCUpdateParser.h"

static int failures = 0;

static void check(BOOL condition, NSString *message) {
    if (!condition) {
        failures++;
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
    }
}

static NSDictionary *playing(void) {
    return @{
        @"state": @"playing",
        @"title": @"A test video",
        @"channel": @"Test channel",
        @"video_id": @"dQw4w9WgXcQ",
        @"thumbnail_url": @"https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg",
        @"current_time": @42.5,
        @"total_time": @213.0,
    };
}

int main(void) {
    @autoreleasepool {
        MPCMediaUpdate *update = MPCParseMediaUpdate(playing());
        check(update != nil, @"playing payload parses");
        check(!update.stopped && update.playing, @"playing state");
        check([update.title isEqualToString:@"A test video"], @"title");
        check([update.channel isEqualToString:@"Test channel"], @"channel");
        check([update.videoID isEqualToString:@"dQw4w9WgXcQ"], @"video id");
        check(update.currentTime == 42.5 && update.totalTime == 213.0, @"time values");

        MPCActivity *activity = MPCActivityFromUpdate(update, 100000, 42500);
        check([activity.details isEqualToString:@"A test video"], @"details");
        check([activity.state isEqualToString:@"Test channel"], @"state");
        check([activity.largeImage containsString:@"maxresdefault.jpg"], @"thumbnail");
        check([activity.smallImage isEqualToString:@"play"], @"playing icon");
        check([activity.smallText isEqualToString:@"Playing"], @"playing label");
        check(activity.startTimestamp.longLongValue == 57500, @"start timestamp in ms");
        check(activity.endTimestamp.longLongValue == 270500, @"end timestamp in ms");
        check(activity.buttons.count == 1, @"button present");
        check([activity.buttons[0][@"url"] isEqualToString:@"https://youtu.be/dQw4w9WgXcQ"], @"button URL");

        NSMutableDictionary *pausedBody = [playing() mutableCopy];
        pausedBody[@"state"] = @"paused";
        MPCMediaUpdate *paused = MPCParseMediaUpdate(pausedBody);
        check(paused != nil && !paused.playing && !paused.stopped, @"paused state");
        MPCActivity *pausedActivity = MPCActivityFromUpdate(paused, 100000, 42500);
        check([pausedActivity.smallImage isEqualToString:@"pause"], @"pause icon");
        check(pausedActivity.startTimestamp == nil && pausedActivity.endTimestamp == nil, @"paused has no timer");

        check(MPCParseMediaUpdate(@{@"state": @"stopped"}) != nil, @"stopped parses");
        check(MPCActivityFromUpdate(MPCParseMediaUpdate(@{@"state": @"stopped"}), 0, 0) == nil, @"stopped clears");
        check(MPCParseMediaUpdate(@{}) == nil, @"empty body is not stopped");
        check(MPCParseMediaUpdate(@{@"state": @"bogus"}) == nil, @"unknown state rejected");
        check(MPCParseMediaUpdate((NSDictionary *)@[]) == nil, @"non-dictionary rejected");

        NSMutableDictionary *odd = [playing() mutableCopy];
        odd[@"title"] = @17;
        odd[@"channel"] = @"x";
        odd[@"video_id"] = @"bad/id?x=1";
        odd[@"current_time"] = @YES;
        odd[@"total_time"] = @0;
        odd[@"thumbnail_url"] = @"";
        MPCMediaUpdate *oddUpdate = MPCParseMediaUpdate(odd);
        check(oddUpdate.title.length == 0, @"non-string title becomes empty");
        check(oddUpdate.currentTime == 0, @"boolean time ignored");
        MPCActivity *oddActivity = MPCActivityFromUpdate(oddUpdate, 100000, 0);
        check([oddActivity.details isEqualToString:@"Unknown video"], @"missing title fallback");
        check(oddActivity.state == nil, @"one-character state omitted");
        check([oddActivity.largeImage isEqualToString:@"youtube_logo"], @"thumbnail fallback");
        check(oddActivity.buttons.count == 0, @"unsafe video id creates no button");
        check(oddActivity.startTimestamp == nil, @"zero duration has no timer");

        NSMutableDictionary *oneCharTitle = [playing() mutableCopy];
        oneCharTitle[@"title"] = @"x";
        oneCharTitle[@"total_time"] = @(-1);
        MPCMediaUpdate *oneUpdate = MPCParseMediaUpdate(oneCharTitle);
        MPCActivity *oneActivity = MPCActivityFromUpdate(oneUpdate, 100000, 0);
        check([oneActivity.details isEqualToString:@"x "], @"one-char title padded");
        check(oneActivity.startTimestamp == nil, @"negative duration has no timer");
    }
    if (failures) {
        fprintf(stderr, "%d test(s) failed\n", failures);
        return 1;
    }
    printf("All MPC core tests passed\n");
    return 0;
}
