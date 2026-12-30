#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <math.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "MPCActivity.h"
#import "MPCDiscordClient.h"
#import "MPCPhoneServer.h"
#import "MPCUpdateParser.h"

static NSString *const kMPCMobileEnabled = @"mpcLocalEnabled";
static NSString *const kMPCLocalEndpoint = @"http://127.0.0.1:3000/update";
static NSString *const kMPCLegacySuite = @"com.dvntm.ytlite";

extern void YPMCPresentMobileRPCSettings(void);
extern void MPCLogMessage(NSString *message);

static NSString *MPCDiscordURLScheme(void) {
    // The build replaces this placeholder with discord-<numeric Application ID>.
    return @"discord-config_token";
}

static MPCDiscordClient *MPCClient(void) {
    static MPCDiscordClient *client;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        client = [MPCDiscordClient sharedClientForScheme:MPCDiscordURLScheme()];
    });
    return client;
}

static id MPCObjectProperty(id object, NSString *selectorName) {
    if (!object) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static double MPCDoubleProperty(id object, NSString *selectorName) {
    if (!object) return 0;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector]) return 0;
    return ((double (*)(id, SEL))objc_msgSend)(object, selector);
}

static id MPCLegacyRPC(void) {
    Class rpcClass = NSClassFromString(@"YTPDiscordRPC");
    SEL shared = NSSelectorFromString(@"sharedPresence");
    if (!class_respondsToSelector(object_getClass(rpcClass), shared)) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(rpcClass, shared);
}

static MPCMediaUpdate *MPCMediaFromLegacy(id media) {
    if (![media respondsToSelector:NSSelectorFromString(@"isPaused")]) return nil;
    BOOL paused = ((BOOL (*)(id, SEL))objc_msgSend)(media, NSSelectorFromString(@"isPaused"));
    NSString *videoID = MPCObjectProperty(media, @"videoID") ?: @"";
    NSString *thumbnail = MPCObjectProperty(media, @"thumbnailURL") ?: @"";
    if (thumbnail.length == 0 && videoID.length > 0) {
        thumbnail = [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/hqdefault.jpg", videoID];
    }
    return [[MPCMediaUpdate alloc] initWithStopped:NO playing:!paused
                                             title:MPCObjectProperty(media, @"title") ?: @""
                                           channel:MPCObjectProperty(media, @"author") ?: @""
                                           videoID:videoID
                                      thumbnailURL:thumbnail
                                       currentTime:MPCDoubleProperty(media, @"currentTime")
                                         totalTime:MPCDoubleProperty(media, @"totalTime")];
}

static BOOL MPCMobileIsEnabled(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:kMPCMobileEnabled];
}

static id MPCTryValueForKey(id obj, NSString *key) {
    if (!obj || ![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (NSException *e) {
        return nil;
    }
}

static NSString *MPCFindChannelIDInVC(UIViewController *vc, NSUInteger depth) {
    if (!vc || depth > 6) return nil;
    id cid = MPCTryValueForKey(vc, @"channelID");
    if ([cid isKindOfClass:NSString.class] && [cid length] > 2) return cid;
    for (UIViewController *child in vc.childViewControllers) {
        NSString *found = MPCFindChannelIDInVC(child, depth + 1);
        if (found) return found;
    }
    if ([vc isKindOfClass:UINavigationController.class]) {
        return MPCFindChannelIDInVC(((UINavigationController *)vc).visibleViewController, depth + 1);
    }
    if ([vc isKindOfClass:UITabBarController.class]) {
        return MPCFindChannelIDInVC(((UITabBarController *)vc).selectedViewController, depth + 1);
    }
    return nil;
}

static NSString *MPCCurrentChannelURL(NSString *author) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            NSString *cid = MPCFindChannelIDInVC(window.rootViewController, 0);
            if (cid.length > 2) return [NSString stringWithFormat:@"https://www.youtube.com/channel/%@", cid];
        }
    }
    if (author.length) {
        NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
        NSString *q = [author stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
        return [@"https://www.youtube.com/results?search_query=" stringByAppendingString:q];
    }
    return @"https://www.youtube.com";
}

static BOOL MPCPublishUpdate(MPCMediaUpdate *update, BOOL refresh) {
    if (!update || update.stopped) {
        MPCDiscordClient *client = MPCClient();
        if (client.isReady) [client clearPresence];
        return NO;
    }
    MPCDiscordClient *client = MPCClient();
    if (!client || !client.isReady) return NO;
    int64_t now = (int64_t)(NSDate.date.timeIntervalSince1970 * 1000.0);
    MPCActivity *activity = MPCActivityFromUpdateWithConfig(
        update, now, (int64_t)(update.currentTime * 1000.0),
        MPCActivityConfigFromDefaults(), MPCCurrentChannelURL(update.channel));
    if (refresh && activity) [client refreshPresence:activity];
    else [client setPresence:activity];
    return YES;
}

static void MPCMirrorCurrentPresence(void) {
    id media = MPCObjectProperty(MPCLegacyRPC(), @"media");
    MPCMediaUpdate *update = MPCMediaFromLegacy(media);
    if (update && update.title.length > 0) {
        MPCPublishUpdate(update, NO);
    }
}

void MPCRepublishMobileRPCPresence(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        MPCDiscordClient *client = MPCClient();
        if (client.isReady) MPCMirrorCurrentPresence();
    });
}

void YPMCMobileRPCSetEnabled(BOOL enabled) {
    MPCLogMessage([NSString stringWithFormat:@"SetEnabled(%d) begin", enabled]);
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:kMPCMobileEnabled];
    [NSUserDefaults.standardUserDefaults synchronize];
    MPCDiscordClient *client = MPCClient();
    if (!enabled) {
        if (client.isReady) [client clearPresence];
        MPCLogMessage(@"SetEnabled: disabled");
        return;
    }
    if (client) {
        BOOL restored = [client restoreSession];
        MPCLogMessage([NSString stringWithFormat:@"SetEnabled: restoreSession=%d", restored]);
        // The next player update will connect; also push current state if ready.
        MPCMirrorCurrentPresence();
    }
    MPCLogMessage(@"SetEnabled: end");
}

// YTLite's own HTTP updates can stop when the player switches directly from one
// video to another (closing the player first makes it work again). Mirror the
// current RPCMedia on a timer so the Discord presence always follows the player.
static void MPCStartMirrorTimer(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSTimer *timer = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
            if (!MPCMobileIsEnabled()) return;
            MPCDiscordClient *client = MPCClient();
            if (!client.isReady) return;
            id media = MPCObjectProperty(MPCLegacyRPC(), @"media");
            if (!media) return;
            MPCMediaUpdate *update = MPCMediaFromLegacy(media);
            if (!update) {
                MPCPublishUpdate(update, NO);
                return;
            }
            if (update.title.length == 0) return;
            static NSString *lastVideoID;
            static NSString *lastTitle;
            static BOOL lastPlaying;
            static NSTimeInterval lastPublish;
            NSTimeInterval now = NSDate.date.timeIntervalSince1970;
            BOOL changed = ![lastVideoID isEqualToString:update.videoID] ||
                           ![lastTitle isEqualToString:update.title] ||
                           lastPlaying != update.playing;
            if (!changed && now - lastPublish < 5.0) return;
            lastVideoID = [update.videoID copy];
            lastTitle = [update.title copy];
            lastPlaying = update.playing;
            lastPublish = now;
            if (changed) {
                MPCLogMessage([NSString stringWithFormat:@"mirror: video=%@ title=%@", update.videoID, update.title]);
            }
            MPCPublishUpdate(update, NO);
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    });
}

static void MPCStartLocalServer(void) {
    static MPCPhoneServer *server;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        server = [MPCPhoneServer new];
        server.updateSink = ^BOOL(MPCMediaUpdate *update) {
            if (!MPCMobileIsEnabled()) return YES;
            // YTLite sometimes posts a loading/empty update while switching videos.
            // Publishing it would overwrite the presence with "Unknown video"; the
            // mirror timer publishes the real title as soon as it is available.
            if (!update.stopped && update.title.length == 0) return YES;
            MPCPublishUpdate(update, NO);
            // YTLite's existing client expects an accepted local server response.
            // Discord connection state is reported separately by /health.
            return YES;
        };
        server.healthProvider = ^NSDictionary<NSString *, id> *{
            MPCDiscordClient *client = MPCClient();
            return @{
                @"ok": @YES,
                @"rpc": @(client.isReady),
                @"enabled": @(MPCMobileIsEnabled()),
                @"auth": client ? client.status : @"unconfigured",
                @"server": server.baseURL,
            };
        };
        NSError *error = nil;
        if (![server startWithError:&error]) {
            NSLog(@"[YTLite Mobile RPC] %@", error.localizedDescription);
            server = nil;
        }
    });
}

// Configure YTLite's existing RPC client to send only to the loopback receiver.
// No player hook is duplicated: YTLite continues to decide which YT player
// events are watchable and builds the title/channel/time payload.
static void MPCConfigureExistingRPC(void) {
    NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:kMPCLegacySuite];
    [legacy setObject:kMPCLocalEndpoint forKey:@"rpcAddress"];
    [legacy setBool:YES forKey:@"discordRPC"];
    [legacy synchronize];
    // Some YTLite builds read the same keys from the app's standard domain.
    [NSUserDefaults.standardUserDefaults setObject:kMPCLocalEndpoint forKey:@"rpcAddress"];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"discordRPC"];

    Class playerSettingsClass = NSClassFromString(@"YTPPlayerSettings");
    SEL sharedSettings = NSSelectorFromString(@"sharedSettings");
    if (class_respondsToSelector(object_getClass(playerSettingsClass), sharedSettings)) {
        id settings = ((id (*)(id, SEL))objc_msgSend)(playerSettingsClass, sharedSettings);
        SEL setShows = NSSelectorFromString(@"setShowsDiscordPresence:");
        if ([settings respondsToSelector:setShows]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, setShows, YES);
        }
    }
}

static void (*OrigSetServerURL)(id, SEL, NSString *);

static void HookSetServerURL(id self, SEL _cmd, NSString *address) {
    // Never let YTLite send to a stale LAN/PC address from its settings.
    (void)address;
    if (OrigSetServerURL) OrigSetServerURL(self, _cmd, kMPCLocalEndpoint);
}

static void MPCInstallRPCRedirect(Class cls) {
    Method method = class_getInstanceMethod(cls, NSSelectorFromString(@"setServerURL:"));
    if (!method) {
        NSLog(@"[YTLite Mobile RPC] YTPDiscordRPC.setServerURL: not found");
        return;
    }
    OrigSetServerURL = (void (*)(id, SEL, NSString *))method_getImplementation(method);
    method_setImplementation(method, (IMP)HookSetServerURL);
}

static BOOL MPCModelContainsMobileRow(id model) {
    if (![model respondsToSelector:NSSelectorFromString(@"sections")]) return NO;
    NSArray *sections = [model valueForKey:@"sections"];
    if (![sections isKindOfClass:NSArray.class]) return NO;
    for (id section in sections) {
        NSArray *cells = [section respondsToSelector:NSSelectorFromString(@"cells")] ? [section valueForKey:@"cells"] : nil;
        if (![cells isKindOfClass:NSArray.class]) continue;
        for (id cell in cells) {
            NSString *identifier = [cell respondsToSelector:NSSelectorFromString(@"identifier")] ? [cell valueForKey:@"identifier"] : nil;
            if ([identifier isEqualToString:@"YTLiteMobileRPCItem"]) return YES;
        }
    }
    return NO;
}

static void MPCAppendSettingsSection(id model) {
    if (!model || MPCModelContainsMobileRow(model)) return;
    Class sectionClass = NSClassFromString(@"DVNSection");
    Class cellClass = NSClassFromString(@"DVNCell");
    if (!sectionClass || !cellClass) return;
    id tableSection = [[sectionClass alloc] init];
    id row = [[cellClass alloc] init];
    [(id)row setValue:@"Mobile Discord RPC" forKey:@"title"];
    [(id)row setValue:@"YTLiteMobileRPCItem" forKey:@"identifier"];
    [(id)row setValue:@"Discord と連携・オン/オフ" forKey:@"subtitle"];
    // DVNCell type 5 is the tappable link/button row (disclosure chevron), as used by
    // +[DVNCell cellWithTitle:subtitle:handler:]. The default type 0 renders a switch.
    [(id)row setValue:@5 forKey:@"type"];
    [(id)tableSection setValue:@"Mobile Discord RPC" forKey:@"header"];
    [(id)tableSection setValue:@"YTLiteMobileRPCItem" forKey:@"identifier"];

    SEL addCell = NSSelectorFromString(@"addCell:");
    if ([(id)tableSection respondsToSelector:addCell]) {
        ((void (*)(id, SEL, id))objc_msgSend)(tableSection, addCell, row);
    }
    SEL addSection = NSSelectorFromString(@"addSection:");
    if ([(id)model respondsToSelector:addSection]) {
        ((void (*)(id, SEL, id))objc_msgSend)(model, addSection, tableSection);
    }
}

static BOOL MPCIsMobileRPCControlRow(id controller, NSIndexPath *indexPath) {
    if (!indexPath) return NO;
    id model = [controller respondsToSelector:NSSelectorFromString(@"model")] ? [controller valueForKey:@"model"] : nil;
    NSArray *sections = [model respondsToSelector:NSSelectorFromString(@"sections")] ? [model valueForKey:@"sections"] : nil;
    if (![sections isKindOfClass:NSArray.class] || indexPath.section >= (NSInteger)sections.count) return NO;
    id section = sections[indexPath.section];
    NSArray *cells = [section respondsToSelector:NSSelectorFromString(@"cells")] ? [section valueForKey:@"cells"] : nil;
    if (![cells isKindOfClass:NSArray.class] || indexPath.row >= (NSInteger)cells.count) return NO;
    id row = cells[indexPath.row];
    NSString *identifier = [row respondsToSelector:NSSelectorFromString(@"identifier")] ? [row valueForKey:@"identifier"] : nil;
    return [identifier isEqualToString:@"YTLiteMobileRPCItem"];
}

static BOOL MPCIsMobileRPCTableViewRow(UITableView *tableView, NSIndexPath *indexPath) {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    if ([cell.accessibilityIdentifier isEqualToString:@"YTLiteMobileRPCItem"]) return YES;
    if ([cell.reuseIdentifier isEqualToString:@"YTLiteMobileRPCItem"]) return YES;
    return [cell.textLabel.text isEqualToString:@"Mobile Discord RPC"];
}

// YTLite's YTPDiscordRPC puts media.currentTime / media.totalTime into the JSON
// body with -[NSNumber numberWithDouble:]. On live streams one of those can be
// NaN/Inf, and NSJSONSerialization throws an uncaught NSInvalidArgumentException
// ("Invalid number value (NaN) in JSON write"), crashing the app. Sanitize the
// body before it is serialized.
static id MPCSanitizeJSONValue(id value) {
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *dictionary = (NSDictionary *)value;
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:dictionary.count];
        for (id key in dictionary) {
            out[key] = MPCSanitizeJSONValue(dictionary[key]);
        }
        return out;
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSArray *array = (NSArray *)value;
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:array.count];
        for (id item in array) {
            [out addObject:MPCSanitizeJSONValue(item)];
        }
        return out;
    }
    if ([value isKindOfClass:NSNumber.class]) {
        double number = [(NSNumber *)value doubleValue];
        if (!isfinite(number)) return @0;
        return value;
    }
    return value;
}

%hook YTPDiscordRPC
- (id)buildBody {
    return MPCSanitizeJSONValue(%orig);
}
- (void)_send:(id)body {
    @try {
        %orig;
    } @catch (NSException *exception) {
        NSLog(@"[YTLite Mobile RPC] Ignored RPC send exception: %@", exception);
    }
}
%end

%hook YTPPlayerSettings
- (void)setShowsDiscordPresence:(BOOL)value {
    // This private IPA is dedicated to the on-device receiver. Keep YTLite's
    // own publisher enabled, while MPC's separate switch decides visibility.
    %orig(YES);
}
%end

%hook YTPSettingsBuilder
- (id)rpcTable {
    id model = %orig;
    MPCAppendSettingsSection(model);
    return model;
}
%end

%hook DVNTableViewController
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (MPCIsMobileRPCControlRow(self, indexPath) || MPCIsMobileRPCTableViewRow(tableView, indexPath)) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        YPMCPresentMobileRPCSettings();
        return;
    }
    %orig;
}
%end

static BOOL MPCHandleIncomingURL(NSURL *url) {
    if (![url isKindOfClass:NSURL.class]) return NO;
    if (![url.scheme.lowercaseString hasPrefix:@"discord-"]) return NO;
    MPCDiscordClient *client = MPCClient();
    if (!client) return NO;
    return [client handleExternalAuthorizationCallback:url];
}

%hook YTAppDelegate
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    if (MPCHandleIncomingURL(url)) return YES;
    return %orig;
}
%end

%hook YTSceneDelegate
- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)URLContexts {
    BOOL handled = NO;
    for (UIOpenURLContext *context in URLContexts) {
        if (MPCHandleIncomingURL(context.URL)) handled = YES;
    }
    if (!handled) %orig;
}
%end

%ctor {
    Class rpc = NSClassFromString(@"YTPDiscordRPC");
    if (!rpc) return;
    MPCConfigureExistingRPC();
    MPCInstallRPCRedirect(rpc);
    MPCStartLocalServer();
    MPCStartMirrorTimer();
    // Always restore the Discord session so the link status is correct after a
    // relaunch, even when the "show on Discord" switch is still off.
    (void)[MPCClient() restoreSession];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:@"mpcOnboardingShown"]) {
        [defaults setBool:YES forKey:@"mpcOnboardingShown"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            YPMCPresentMobileRPCSettings();
        });
    }
}
