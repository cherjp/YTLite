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
extern void MPCInstallAdBlockHooks(void);

static NSString *MPCDiscordURLScheme(void) {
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
    if (!rpcClass || !class_respondsToSelector(object_getClass(rpcClass), shared)) return nil;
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
    MPCDiscordClient *client = MPCClient();
    if (!update || update.stopped) {
        if (client.isReady) [client clearPresence];
        return NO;
    }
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
        MPCMirrorCurrentPresence();
    }
    MPCLogMessage(@"SetEnabled: end");
}

static void MPCStartMirrorTimer(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSTimer *timer = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
            if (!MPCMobileIsEnabled()) return;
            MPCDiscordClient *client = MPCClient();
            if (!client.isReady) return;
            id media = MPCObjectProperty(MPCLegacyRPC(), @"media");
            MPCMediaUpdate *update = MPCMediaFromLegacy(media);
            if (!update) {
                MPCPublishUpdate(nil, NO);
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
            if (!update.stopped && update.title.length == 0) return YES;
            MPCPublishUpdate(update, NO);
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

static void MPCConfigureExistingRPC(void) {
    NSUserDefaults *legacy = [[NSUserDefaults alloc] initWithSuiteName:kMPCLegacySuite];
    [legacy setObject:kMPCLocalEndpoint forKey:@"rpcAddress"];
    [legacy setBool:YES forKey:@"discordRPC"];
    [legacy synchronize];
    [NSUserDefaults.standardUserDefaults setObject:kMPCLocalEndpoint forKey:@"rpcAddress"];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"discordRPC"];

    Class playerSettingsClass = NSClassFromString(@"YTPPlayerSettings");
    SEL sharedSettings = NSSelectorFromString(@"sharedSettings");
    if (playerSettingsClass && class_respondsToSelector(object_getClass(playerSettingsClass), sharedSettings)) {
        id settings = ((id (*)(id, SEL))objc_msgSend)(playerSettingsClass, sharedSettings);
        SEL setShows = NSSelectorFromString(@"setShowsDiscordPresence:");
        if ([settings respondsToSelector:setShows]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(settings, setShows, YES);
        }
    }
}

// -------------------------------------------------------------------------
// Pure Objective-C runtime hooks (method_setImplementation), independent of
// CydiaSubstrate / Logos hooking, so they work even when loaded via dlopen().
// -------------------------------------------------------------------------

static IMP OrigSetServerURL = NULL;
static IMP OrigBuildBody = NULL;
static IMP OrigSendBody = NULL;
static IMP OrigSetShowsDiscord = NULL;
static IMP OrigRpcTable = NULL;
static IMP OrigDidSelectRow = NULL;
static IMP OrigAppOpenURL = NULL;
static IMP OrigSceneOpenURL = NULL;

static IMP MPCSwizzle(Class cls, SEL sel, IMP newImp) {
    if (!cls) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NULL;
    IMP orig = method_getImplementation(m);
    if (orig != newImp) method_setImplementation(m, newImp);
    return orig;
}

static void HookSetServerURL(id self, SEL _cmd, NSString *address) {
    (void)address;
    if (OrigSetServerURL) ((void (*)(id, SEL, NSString *))OrigSetServerURL)(self, _cmd, kMPCLocalEndpoint);
}

static void HookSetShowsDiscord(id self, SEL _cmd, BOOL value) {
    (void)value;
    if (OrigSetShowsDiscord) ((void (*)(id, SEL, BOOL))OrigSetShowsDiscord)(self, _cmd, YES);
}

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

static id HookBuildBody(id self, SEL _cmd) {
    id body = OrigBuildBody ? ((id (*)(id, SEL))OrigBuildBody)(self, _cmd) : nil;
    return MPCSanitizeJSONValue(body);
}

static void HookSendBody(id self, SEL _cmd, id body) {
    @try {
        if (OrigSendBody) ((void (*)(id, SEL, id))OrigSendBody)(self, _cmd, body);
    } @catch (NSException *exception) {
        NSLog(@"[YTLite Mobile RPC] Ignored RPC send exception: %@", exception);
    }
}

// -------------------------------------------------------------------------
// Settings entry row appended to Discord RPC Integration.
// -------------------------------------------------------------------------

static BOOL MPCModelContainsMobileRow(id model) {
    if (![model respondsToSelector:NSSelectorFromString(@"sections")]) return NO;
    NSArray *sections = MPCTryValueForKey(model, @"sections");
    if (![sections isKindOfClass:NSArray.class]) return NO;
    for (id section in sections) {
        NSArray *cells = MPCTryValueForKey(section, @"cells");
        if (![cells isKindOfClass:NSArray.class]) continue;
        for (id cell in cells) {
            NSString *identifier = MPCTryValueForKey(cell, @"identifier");
            if ([identifier isEqualToString:@"YTLiteMobileRPCItem"]) return YES;
        }
    }
    return NO;
}

static void MPCAppendSettingsSection(id model) {
    if (!model || MPCModelContainsMobileRow(model)) return;
    @try {
        Class sectionClass = NSClassFromString(@"DVNSection");
        Class cellClass = NSClassFromString(@"DVNCell");
        if (!sectionClass || !cellClass) {
            MPCLogMessage(@"rpcTable: DVNSection/DVNCell class missing");
            return;
        }
        id tableSection = [[sectionClass alloc] init];
        id row = [[cellClass alloc] init];
        [row setValue:@"Mobile Discord RPC" forKey:@"title"];
        [row setValue:@"YTLiteMobileRPCItem" forKey:@"identifier"];
        [row setValue:@"Discord と連携・詳細設定" forKey:@"subtitle"];
        [row setValue:@5 forKey:@"type"]; // link row (chevron)
        [tableSection setValue:@[row] forKey:@"cells"]; // set cells array directly
        [tableSection setValue:@"Mobile Discord RPC" forKey:@"header"];
        [tableSection setValue:@"YTLiteMobileRPCItem" forKey:@"identifier"];

        NSArray *existing = MPCTryValueForKey(model, @"sections");
        if ([existing isKindOfClass:NSArray.class]) {
            NSMutableArray *mutableSections = [existing mutableCopy];
            [mutableSections addObject:tableSection];
            [model setValue:mutableSections forKey:@"sections"];
        } else if ([model respondsToSelector:NSSelectorFromString(@"addSection:")]) {
            ((void (*)(id, SEL, id))objc_msgSend)(model, @selector(addSection:), tableSection);
        }
        NSArray *verifySections = MPCTryValueForKey(model, @"sections");
        MPCLogMessage([NSString stringWithFormat:@"rpcTable: appended section (count=%lu)", (unsigned long)verifySections.count]);
    } @catch (NSException *e) {
        MPCLogMessage([NSString stringWithFormat:@"rpcTable append failed: %@", e.reason]);
    }
}

static id HookRpcTable(id self, SEL _cmd) {
    id model = OrigRpcTable ? ((id (*)(id, SEL))OrigRpcTable)(self, _cmd) : nil;
    MPCAppendSettingsSection(model);
    return model;
}

static BOOL MPCIsMobileRPCControlRow(id controller, NSIndexPath *indexPath) {
    if (!indexPath) return NO;
    id model = MPCTryValueForKey(controller, @"model");
    NSArray *sections = MPCTryValueForKey(model, @"sections");
    if (![sections isKindOfClass:NSArray.class] || indexPath.section >= (NSInteger)sections.count || indexPath.section < 0) return NO;
    id section = sections[indexPath.section];
    NSArray *cells = MPCTryValueForKey(section, @"cells");
    if (![cells isKindOfClass:NSArray.class] || indexPath.row >= (NSInteger)cells.count || indexPath.row < 0) return NO;
    NSString *identifier = MPCTryValueForKey(cells[indexPath.row], @"identifier");
    return [identifier isEqualToString:@"YTLiteMobileRPCItem"];
}

static BOOL MPCIsMobileRPCTableViewRow(UITableView *tableView, NSIndexPath *indexPath) {
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    if ([cell.accessibilityIdentifier isEqualToString:@"YTLiteMobileRPCItem"]) return YES;
    if ([cell.reuseIdentifier isEqualToString:@"YTLiteMobileRPCItem"]) return YES;
    return [cell.textLabel.text isEqualToString:@"Mobile Discord RPC"];
}

static void HookDidSelectRow(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
    if (MPCIsMobileRPCControlRow(self, indexPath) || MPCIsMobileRPCTableViewRow(tableView, indexPath)) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        YPMCPresentMobileRPCSettings();
        return;
    }
    if (OrigDidSelectRow) ((void (*)(id, SEL, UITableView *, NSIndexPath *))OrigDidSelectRow)(self, _cmd, tableView, indexPath);
}

static BOOL MPCHandleIncomingURL(NSURL *url) {
    if (![url isKindOfClass:NSURL.class]) return NO;
    if (![url.scheme.lowercaseString hasPrefix:@"discord-"]) return NO;
    MPCDiscordClient *client = MPCClient();
    if (!client) return NO;
    return [client handleExternalAuthorizationCallback:url];
}

static BOOL HookAppOpenURL(id self, SEL _cmd, UIApplication *app, NSURL *url, NSDictionary *options) {
    if (MPCHandleIncomingURL(url)) return YES;
    if (OrigAppOpenURL) return ((BOOL (*)(id, SEL, UIApplication *, NSURL *, NSDictionary *))OrigAppOpenURL)(self, _cmd, app, url, options);
    return NO;
}

static void HookSceneOpenURL(id self, SEL _cmd, UIScene *scene, NSSet<UIOpenURLContext *> *contexts) {
    BOOL handled = NO;
    for (UIOpenURLContext *context in contexts) {
        if (MPCHandleIncomingURL(context.URL)) handled = YES;
    }
    if (!handled && OrigSceneOpenURL) {
        ((void (*)(id, SEL, UIScene *, NSSet *))OrigSceneOpenURL)(self, _cmd, scene, contexts);
    }
}

__attribute__((constructor)) static void mpc_install_runtime_hooks(void) {
    MPCLogMessage(@"YTLiteMobileRPC runtime ctor start (Substrate-independent hooks)");
    MPCInstallAdBlockHooks();
    Class rpc = NSClassFromString(@"YTPDiscordRPC");
    MPCConfigureExistingRPC();

    OrigSetServerURL = MPCSwizzle(rpc, @selector(setServerURL:), (IMP)HookSetServerURL);
    OrigBuildBody = MPCSwizzle(rpc, @selector(buildBody), (IMP)HookBuildBody);
    OrigSendBody = MPCSwizzle(rpc, NSSelectorFromString(@"_send:"), (IMP)HookSendBody);
    OrigSetShowsDiscord = MPCSwizzle(NSClassFromString(@"YTPPlayerSettings"), NSSelectorFromString(@"setShowsDiscordPresence:"), (IMP)HookSetShowsDiscord);
    OrigRpcTable = MPCSwizzle(NSClassFromString(@"YTPSettingsBuilder"), NSSelectorFromString(@"rpcTable"), (IMP)HookRpcTable);
    OrigDidSelectRow = MPCSwizzle(NSClassFromString(@"DVNTableViewController"), @selector(tableView:didSelectRowAtIndexPath:), (IMP)HookDidSelectRow);
    OrigAppOpenURL = MPCSwizzle(NSClassFromString(@"YTAppDelegate"), NSSelectorFromString(@"application:openURL:options:"), (IMP)HookAppOpenURL);
    OrigSceneOpenURL = MPCSwizzle(NSClassFromString(@"YTSceneDelegate"), @selector(scene:openURLContexts:), (IMP)HookSceneOpenURL);

    MPCLogMessage([NSString stringWithFormat:@"hooks installed: rpcTable=%d didSelect=%d appURL=%d sceneURL=%d",
                   OrigRpcTable != NULL, OrigDidSelectRow != NULL, OrigAppOpenURL != NULL, OrigSceneOpenURL != NULL]);

    if (rpc) {
        MPCStartLocalServer();
        MPCStartMirrorTimer();
        (void)[MPCClient() restoreSession];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![defaults boolForKey:@"mpcOnboardingShown"]) {
        [defaults setBool:YES forKey:@"mpcOnboardingShown"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            YPMCPresentMobileRPCSettings();
        });
    }
}
