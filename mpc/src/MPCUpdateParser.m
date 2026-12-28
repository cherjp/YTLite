#import "MPCUpdateParser.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>
#import <string.h>

@interface MPCMediaUpdate ()
@property (nonatomic, assign, readwrite) BOOL stopped;
@property (nonatomic, assign, readwrite) BOOL playing;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, readwrite) NSString *channel;
@property (nonatomic, copy, readwrite) NSString *videoID;
@property (nonatomic, copy, readwrite) NSString *thumbnailURL;
@property (nonatomic, assign, readwrite) NSTimeInterval currentTime;
@property (nonatomic, assign, readwrite) NSTimeInterval totalTime;
@end

@implementation MPCMediaUpdate

- (instancetype)initWithStopped:(BOOL)stopped
                        playing:(BOOL)playing
                          title:(NSString *)title
                        channel:(NSString *)channel
                        videoID:(NSString *)videoID
                   thumbnailURL:(NSString *)thumbnailURL
                    currentTime:(NSTimeInterval)currentTime
                      totalTime:(NSTimeInterval)totalTime {
    self = [super init];
    if (self) {
        _stopped = stopped;
        _playing = playing;
        _title = [title copy];
        _channel = [channel copy];
        _videoID = [videoID copy];
        _thumbnailURL = [thumbnailURL copy];
        _currentTime = currentTime;
        _totalTime = totalTime;
    }
    return self;
}

@end

static NSString *MPCString(NSDictionary<NSString *, id> *body, NSString *key) {
    id value = body[key];
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static double MPCFiniteNumber(NSDictionary<NSString *, id> *body, NSString *key) {
    id value = body[key];
    if (![value isKindOfClass:NSNumber.class]) return 0;
    // Booleans are NSNumber subclasses, but are never playback timestamps.
    if (value == (id)kCFBooleanTrue || value == (id)kCFBooleanFalse) return 0;
    const char *type = [value objCType];
    if (type && (strcmp(type, @encode(double)) == 0 || strcmp(type, @encode(float)) == 0)) {
        double number = [value doubleValue];
        return isfinite(number) ? number : 0;
    }
    return 0;
}

MPCMediaUpdate *MPCParseMediaUpdate(NSDictionary<NSString *, id> *body) {
    if (![body isKindOfClass:NSDictionary.class]) return nil;
    id state = body[@"state"];
    // Empty `{}` and an explicitly unknown string must not clear a playing video.
    // Only the old wire format's `stopped` clears presence.
    if (![state isKindOfClass:NSString.class]) return nil;
    if ([state isEqualToString:@"stopped"]) {
        return [[MPCMediaUpdate alloc] initWithStopped:YES playing:NO title:@"" channel:@"" videoID:@"" thumbnailURL:@"" currentTime:0 totalTime:0];
    }
    BOOL playing = [state isEqualToString:@"playing"];
    if (!playing && ![state isEqualToString:@"paused"]) return nil;
    return [[MPCMediaUpdate alloc] initWithStopped:NO playing:playing
                                             title:MPCString(body, @"title")
                                           channel:MPCString(body, @"channel")
                                           videoID:MPCString(body, @"video_id")
                                      thumbnailURL:MPCString(body, @"thumbnail_url")
                                       currentTime:MPCFiniteNumber(body, @"current_time")
                                         totalTime:MPCFiniteNumber(body, @"total_time")];
}
