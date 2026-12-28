#import <UIKit/UIKit.h>
#import "MPCDiscordClient.h"

NS_ASSUME_NONNULL_BEGIN

static NSString *const kYPMobileRPCEnabled = @"mpcLocalEnabled";

extern void YPMCMobileRPCSetEnabled(BOOL enabled);

static NSString *YPMCStatusText(MPCDiscordClient *client) {
    if (!client) return @"Discord Application ID が設定されていません";
    if (client.isReady) return @"接続済み — YouTube Plus の視聴状態を Discord に表示します";
    if ([client.status isEqualToString:@"connecting"]) return @"Discord に接続しています…";
    if ([client.status isEqualToString:@"refreshing"]) return @"Discord 認証を更新しています…";
    if ([client.status isEqualToString:@"reconnecting"]) return @"Discord に再接続しています…";
    if ([client.status hasPrefix:@"auth_"]) return @"認証の更新が必要です。Discord と再連携してください";
    if ([client.status isEqualToString:@"connected"]) return @"Discord に接続済み（準備中）";
    return @"未連携 — 「Discord と連携」をタップしてください";
}

static NSString *YPCMObtainOverlayScheme(void) {
    // Replaced with the numeric Application ID by scripts/configure-discord.py.
    return @"discord-config_token";
}

static MPCDiscordClient *YPMobileDiscordClient(void) {
    return [MPCDiscordClient sharedClientForScheme:YPCMObtainOverlayScheme()];
}

static UIViewController *YPMCWindowRootController(void) {
    UIViewController *root = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        root = windowScene.windows.firstObject.rootViewController;
        if (root) break;
    }
    if (!root) root = UIApplication.sharedApplication.windows.firstObject.rootViewController;
    return root;
}

extern void MPCLogMessage(NSString *message);

@interface YTLiteMobileRPCSettingsController : UITableViewController
@property (nonatomic, strong) UISwitch *displaySwitch;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, weak) UITableViewCell *statusCell;
@end

@implementation YTLiteMobileRPCSettingsController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mobile Discord RPC";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeTapped)];
    self.displaySwitch = [UISwitch new];
    self.displaySwitch.on = [NSUserDefaults.standardUserDefaults boolForKey:kYPMobileRPCEnabled];
    [self.displaySwitch addTarget:self action:@selector(displayChanged:) forControlEvents:UIControlEventValueChanged];
    self.statusLabel = [UILabel new];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.statusLabel.textColor = UIColor.secondaryLabelColor;
    __weak typeof(self) weakSelf = self;
    YPMobileDiscordClient().statusChanged = ^{
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refreshStatus]; });
    };
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStatus];
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)displayChanged:(UISwitch *)sender {
    BOOL on = sender.isOn;
    MPCLogMessage([NSString stringWithFormat:@"displayChanged(%d)", on]);
    // Do the work after the switch's event handler returns. Calling back into the
    // table view (reloadSections) synchronously from here could deadlock UIKit.
    dispatch_async(dispatch_get_main_queue(), ^{
        YPMCMobileRPCSetEnabled(on);
        MPCLogMessage(@"displayChanged: SetEnabled returned");
        [self refreshStatus];
        MPCLogMessage(@"displayChanged: done");
    });
}

- (void)refreshStatus {
    self.displaySwitch.on = [NSUserDefaults.standardUserDefaults boolForKey:kYPMobileRPCEnabled];
    NSString *text = YPMCStatusText(YPMobileDiscordClient());
    self.statusLabel.text = text;
    self.statusCell.detailTextLabel.text = text;
}

- (void)showTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)connectTapped {
    MPCDiscordClient *client = YPMobileDiscordClient();
    if (!client) {
        [self showTitle:@"Discord 未設定" message:@"このビルドには Discord Application ID が含まれていません。"];
        return;
    }
    if (client.isAuthorizing) return; // Ignore repeated taps while Discord's sheet is open.
    // Use Safari (external browser) instead of the in-app ASWebAuthenticationSession,
    // which YTLite's login workaround closes. The URL is also copied to the pasteboard.
    [client beginExternalAuthorizationWithCompletion:^(NSString *error) {
        [self refreshStatus];
        if (error) [self showTitle:@"Discord と連携できません" message:error];
    }];
    self.statusLabel.text = @"Safari で認可してください（URL をコピーしました）";
}

- (void)signOutTapped {
    MPCDiscordClient *client = YPMobileDiscordClient();
    if (!client) return;
    [client signOut];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kYPMobileRPCEnabled];
    [self refreshStatus];
    [self showTitle:@"連携を解除しました" message:@"Discord の認証情報と表示を取り消しました。"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    return section == 0 ? 2 : 2;
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    return section == 0 ? @"表示" : @"Discord アカウント";
}

- (nullable NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    (void)tableView;
    NSString *base;
    if (section == 0) {
        base = @"有効にすると YTLite の視聴情報をこの iPhone から直接 Discord に送ります。PC 上の RPC アプリや同じ Wi-Fi は不要です。";
        NSString *log = [NSUserDefaults.standardUserDefaults stringForKey:@"mpcDebugLog"] ?: @"";
        return [base stringByAppendingFormat:@"\n\n--- Debug Log ---\n%@", log];
    }
    base = @"初回のみ Discord の認可が必要です。トークンはこのアプリの Keychain にのみ保存され、HTTP 応答には含まれません。";
    return base;
}

- (UITableViewCell *)cellWithStyle:(UITableViewCellStyle)style {
    NSString *identifier = [NSString stringWithFormat:@"mpc-%ld", (long)style];
    UITableViewCell *cell = [self.tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:style reuseIdentifier:identifier];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.textColor = UIColor.labelColor;
    cell.textLabel.text = nil;
    cell.detailTextLabel.text = nil;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0 && indexPath.row == 0) {
        UITableViewCell *cell = [self cellWithStyle:UITableViewCellStyleDefault];
        cell.textLabel.text = @"YouTube Plus の視聴状態を Discord に表示";
        cell.accessoryView = self.displaySwitch;
        return cell;
    }
    if (indexPath.section == 0) {
        UITableViewCell *cell = [self cellWithStyle:UITableViewCellStyleSubtitle];
        cell.textLabel.text = @"Discord 接続状態";
        cell.detailTextLabel.text = YPMCStatusText(YPMobileDiscordClient());
        self.statusCell = cell;
        return cell;
    }
    if (indexPath.row == 0) {
        UITableViewCell *cell = [self cellWithStyle:UITableViewCellStyleSubtitle];
        cell.textLabel.text = @"Discord と連携";
        cell.detailTextLabel.text = @"Discord アプリまたはブラウザで認可します（初回のみ）";
        MPCDiscordClient *client = YPMobileDiscordClient();
        BOOL busy = client.isAuthorizing;
        cell.selectionStyle = busy ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
        cell.accessoryType = busy ? UITableViewCellAccessoryNone : UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    UITableViewCell *cell = [self cellWithStyle:UITableViewCellStyleDefault];
    cell.textLabel.text = @"連携を解除する";
    cell.textLabel.textColor = UIColor.systemRedColor;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    if (indexPath.row == 0) [self connectTapped];
    else [self signOutTapped];
}

@end

void YPMCPresentMobileRPCSettings(void) {
    static NSInteger attempts = 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *presenter = YPMCWindowRootController();
        if (!presenter) {
            if (++attempts < 8) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                    YPMCPresentMobileRPCSettings();
                });
            }
            return;
        }
        attempts = 0;
        while (presenter.presentedViewController) {
            if ([presenter.presentedViewController isKindOfClass:YTLiteMobileRPCSettingsController.class]) return;
            presenter = presenter.presentedViewController;
        }
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[YTLiteMobileRPCSettingsController new]];
        nav.modalPresentationStyle = UIModalPresentationFormSheet;
        [presenter presentViewController:nav animated:YES completion:nil];
    });
}

NS_ASSUME_NONNULL_END
