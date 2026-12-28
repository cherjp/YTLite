#import "MPCActivity.h"

@implementation MPCActivity

@synthesize details = _details;
@synthesize state = _state;
@synthesize largeImage = _largeImage;
@synthesize largeText = _largeText;
@synthesize smallImage = _smallImage;
@synthesize smallText = _smallText;
@synthesize startTimestamp = _startTimestamp;
@synthesize endTimestamp = _endTimestamp;
@synthesize buttons = _buttons;

@end

static NSString *MPCLimitText(NSString *text, NSUInteger limit) {
    if (text.length <= limit) return text;
    NSRange range = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, limit)];
    return [text substringWithRange:range];
}

MPCActivity *MPCActivityFromUpdate(MPCMediaUpdate *update, int64_t nowMilliseconds, int64_t positionMilliseconds) {
    if (update.stopped) return nil;
    NSString *title = MPCLimitText(update.title.length ? update.title : @"Unknown video", 128);
    MPCActivity *activity = [MPCActivity new];

    // Discord requires non-empty keyboard fields to be at least 2 characters.
    NSString *details = MPCLimitText(title, 128);
    NSString *state = MPCLimitText(update.channel, 128);
    activity.details = details.length < 2 ? [details stringByAppendingString:@" "] : details;
    activity.state = state.length >= 2 ? state : nil;

    activity.largeImage = update.thumbnailURL.length ? update.thumbnailURL : @"youtube_logo";
    activity.largeText = activity.details;
    activity.smallImage = update.playing ? @"play" : @"pause";
    activity.smallText = update.playing ? @"Playing" : @"Paused";

    if (update.playing && update.totalTime > 0) {
        int64_t position = MAX((int64_t)0, MIN(positionMilliseconds, (int64_t)LLONG_MAX / 2));
        int64_t start = nowMilliseconds - position;
        double durationMs = fmin(update.totalTime * 1000.0, (double)LLONG_MAX / 4);
        int64_t end = start + (int64_t)durationMs;
        if (end > start) {
            activity.startTimestamp = @(start);
            activity.endTimestamp = @(end);
        }
    }

    // Never concatenate an unchecked ID into a URL that Discord may make clickable.
    NSString *identifier = update.videoID;
    NSMutableCharacterSet *validID = [NSMutableCharacterSet alphanumericCharacterSet];
    [validID addCharactersInString:@"_-"];
    if (identifier.length && [identifier rangeOfCharacterFromSet:[validID invertedSet]].location == NSNotFound) {
        activity.buttons = @[@{@"label": @"Watch on YouTube", @"url": [@"https://youtu.be/" stringByAppendingString:identifier]}];
    } else {
        activity.buttons = @[];
    }
    return activity;
}
