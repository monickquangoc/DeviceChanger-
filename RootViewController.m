// RootViewController.m - DeviceChanger Pro 7.0
// Hardcoded targets (Shopee, Shopee VN, Settings), CFPreferences storage.
// Wipe / keychain clearing is delegated to the tweak in-process (pending flag + Darwin notification).

#import "RootViewController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <spawn.h>
#import <sys/wait.h>
#import <fcntl.h>
#import <unistd.h>

extern char **environ;

static CFStringRef const DCPDomainRef = CFSTR("com.outcome.devicechangerpro");
static NSString * const DCPNotifyRespring = @"com.outcome.devicechanger.respring";
static NSString * const DCPNotifyWipe = @"com.outcome.devicechanger.wipe";

static const NSInteger DCPProfileSection = 0;
static const NSInteger DCPAppsSection    = 1;
static const NSInteger DCPActionsSection = 2;

static char kDCPBundleIDKey;

// ---------------------------------------------
//  CFPreferences
// ---------------------------------------------
static id DCPGet(NSString *key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, DCPDomainRef);
    return v ? CFBridgingRelease(v) : nil;
}

static void DCPSet(NSString *key, id value) {
    if (value == nil) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             DCPDomainRef);
}

static void DCPSync(void) {
    CFPreferencesAppSynchronize(DCPDomainRef);
}

static void DCPPostDarwin(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)name, NULL, NULL, true);
}

// ---------------------------------------------
//  posix_spawn
// ---------------------------------------------
static int DCPRunShell(NSString *script) {
    NSString *sh = @"/var/jb/usr/bin/sh";
    if (access([sh UTF8String], X_OK) != 0) sh = @"/bin/sh";

    const char *shPath = [sh UTF8String];
    const char *cmd = [script UTF8String];
    char *argv[] = { (char *)shPath, (char *)"-c", (char *)cmd, NULL };

    pid_t pid = 0;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

    int rc = posix_spawn(&pid, shPath, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    if (rc != 0) return -1;

    int status = 0;
    waitpid(pid, &status, 0);
    return status;
}

// ---------------------------------------------
//  UI
// ---------------------------------------------
@interface RootViewController ()
@property (nonatomic, strong) NSMutableDictionary *cfg;
@property (nonatomic, strong) NSMutableSet<NSString *> *enabledApps;
@property (nonatomic, strong) NSArray<NSDictionary *> *apps;
@end

@implementation RootViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"DeviceChanger Pro";
    self.tableView.rowHeight = 56.0;

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Clear"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(clearSelection)];

    [self loadConfig];
    [self loadEnabledApps];
    [self seedDefaultsIfNeeded];
    [self saveAll];

    self.apps = [self targetApps];
    [self.tableView reloadData];
}

- (NSArray<NSDictionary *> *)targetApps {
    static NSArray<NSDictionary *> *apps = nil;
    if (!apps) {
        apps = @[
            @{@"bid": @"com.bee.ios",           @"name": @"Shopee"},
            @{@"bid": @"com.shopee.vn",         @"name": @"Shopee VN"},
            @{@"bid": @"com.apple.Preferences", @"name": @"Settings"},
        ];
    }
    return apps;
}

- (void)loadConfig {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSArray<NSString *> *keys = @[@"model", @"name", @"productname", @"version", @"serial",
                                  @"udid", @"ecid", @"board", @"ncpu", @"memsize",
                                  @"idfv", @"idfa", @"carrier", @"lat", @"lon",
                                  @"battery", @"batteryState", @"btmac", @"wifimac"];
    for (NSString *key in keys) {
        id v = DCPGet(key);
        if (v) d[key] = v;
    }
    self.cfg = d;
}

- (void)loadEnabledApps {
    NSArray *saved = DCPGet(@"EnabledApps");
    self.enabledApps = [saved isKindOfClass:[NSArray class]] ? [NSMutableSet setWithArray:saved]
                                                             : [NSMutableSet set];
}

- (void)seedDefaultsIfNeeded {
    if (!self.cfg[@"model"]) [self randomizeAllValues];
}

- (void)saveAll {
    for (NSString *key in self.cfg.allKeys) {
        DCPSet(key, self.cfg[key]);
    }
    DCPSync();
}

- (void)saveEnabledApps {
    DCPSet(@"EnabledApps", [self.enabledApps allObjects]);
    DCPSync();
}

- (void)clearSelection {
    [self.enabledApps removeAllObjects];
    [self saveEnabledApps];
    [self.tableView reloadData];
}

// ---------------------------------------------
//  Random
// ---------------------------------------------
- (NSString *)randomSerial {
    static NSString *alphabet = @"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    NSMutableString *s = [NSMutableString stringWithCapacity:12];
    for (int i = 0; i < 12; i++) {
        uint32_t idx = arc4random_uniform((uint32_t)alphabet.length);
        [s appendFormat:@"%C", [alphabet characterAtIndex:idx]];
    }
    return s;
}

- (NSString *)randomUDID {
    NSMutableString *s = [NSMutableString stringWithCapacity:40];
    for (int i = 0; i < 40; i++) [s appendFormat:@"%x", arc4random_uniform(16)];
    return s;
}

- (NSString *)randomECID {
    uint64_t value = 100000000000000ULL + arc4random_uniform(899999999);
    return [NSString stringWithFormat:@"%llu", value];
}

- (NSString *)randomCarrier {
    NSArray *carriers = @[@"Viettel", @"Vinaphone", @"Mobifone"];
    return carriers[arc4random_uniform((uint32_t)carriers.count)];
}

- (NSString *)randomMAC {
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < 6; i++) {
        [s appendFormat:@"%02x", arc4random_uniform(256)];
        if (i < 5) [s appendString:@":"];
    }
    return s;
}

- (void)randomizeAllValues {
    NSArray *models  = @[@"iPhone9,1", @"iPhone9,3", @"iPhone10,1", @"iPhone10,3"];
    NSArray *names   = @[@"iPhone 7", @"iPhone 7 Plus", @"iPhone 8", @"iPhone X"];
    NSArray *boards  = @[@"D10AP", @"D11AP", @"D20AP", @"D22AP"];
    NSArray *ncpus   = @[@2, @2, @6, @6];
    NSArray *mems    = @[@(2ULL * 1024 * 1024 * 1024), @(3ULL * 1024 * 1024 * 1024),
                         @(2ULL * 1024 * 1024 * 1024), @(3ULL * 1024 * 1024 * 1024)];

    uint32_t idx = arc4random_uniform((uint32_t)models.count);

    self.cfg[@"Enabled"]      = @YES;
    self.cfg[@"model"]        = models[idx];
    self.cfg[@"name"]         = names[idx];
    self.cfg[@"productname"]  = names[idx];
    self.cfg[@"board"]        = boards[idx];
    self.cfg[@"ncpu"]         = ncpus[idx];
    self.cfg[@"memsize"]      = mems[idx];
    self.cfg[@"version"]      = @"15.8";
    self.cfg[@"serial"]       = [self randomSerial];
    self.cfg[@"udid"]         = [self randomUDID];
    self.cfg[@"ecid"]         = [self randomECID];
    self.cfg[@"idfv"]         = [[NSUUID UUID] UUIDString];
    self.cfg[@"idfa"]         = [[NSUUID UUID] UUIDString];
    self.cfg[@"carrier"]      = [self randomCarrier];
    self.cfg[@"btmac"]        = [self randomMAC];
    self.cfg[@"wifimac"]      = [self randomMAC];

    double lat = 8.0 + ((double)arc4random_uniform(100000) / 100000.0) * 14.0;
    double lon = 102.0 + ((double)arc4random_uniform(100000) / 100000.0) * 7.0;
    self.cfg[@"lat"] = @(lat);
    self.cfg[@"lon"] = @(lon);

    self.cfg[@"battery"]      = @((double)(20 + arc4random_uniform(80)) / 100.0);
    self.cfg[@"batteryState"] = (arc4random_uniform(2) == 0) ? @1 : @2;
}

- (void)randomizeAll {
    [self randomizeAllValues];
    [self saveAll];

    // Apply immediately: reload tweak config + restart SpringBoard (and Settings exits).
    DCPPostDarwin(DCPNotifyRespring);
    DCPRunShell(@"/var/jb/usr/bin/killall -9 SpringBoard 2>/dev/null || /var/jb/usr/bin/sbreload 2>/dev/null || true");

    [self showResult:@"Randomized"
             message:[NSString stringWithFormat:@"Applied to %lu selected app(s). Respring in progress.",
                      (unsigned long)self.enabledApps.count]];
}

// ---------------------------------------------
//  Wipe / Keychain / Backup / Respring
// ---------------------------------------------
- (void)wipeShopeeData {
    NSArray *targets = @[@"com.bee.ios", @"com.shopee.vn"];
    DCPSet(@"PendingWipe", targets);
    DCPSync();
    DCPPostDarwin(DCPNotifyWipe);

    [self showResult:@"Wipe Shopee"
             message:@"Request sent. If Shopee/Bee is running it will be wiped and closed now; otherwise it wipes on next launch."];
}

- (void)clearKeychain {
    // Own keychain (app group)
    NSDictionary *q1 = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword};
    NSDictionary *q2 = @{(__bridge id)kSecClass: (__bridge id)kSecClassInternetPassword};
    SecItemDelete((__bridge CFDictionaryRef)q1);
    SecItemDelete((__bridge CFDictionaryRef)q2);

    // Shopee/Bee keychain must be cleared inside their own process
    NSArray *targets = @[@"com.bee.ios", @"com.shopee.vn"];
    DCPSet(@"PendingWipe", targets);
    DCPSync();
    DCPPostDarwin(DCPNotifyWipe);

    [self showResult:@"Keychain"
             message:@"Local keychain cleared. Shopee/Bee keychain will be cleared when their process runs (wipe request sent)."];
}

- (void)backupData {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *stamp = [fmt stringFromDate:[NSDate date]];
    NSString *dest = [NSString stringWithFormat:@"/var/mobile/Documents/DCP-Backup-%@.tar.gz", stamp];

    NSString *script = [NSString stringWithFormat:
        @"dest='%@'; tmp=\"/tmp/dcp_backup_$$\"; mkdir -p \"$tmp\" /var/mobile/Documents; "
        @"cp /var/mobile/Library/Preferences/com.outcome.devicechangerpro.plist \"$tmp/\" 2>/dev/null; "
        @"for d in /var/mobile/Containers/Data/Application/*/; do "
        @"meta=\"$d.com.apple.mobile_container_manager.metadata.plist\"; "
        @"[ -f \"$meta\" ] || meta=\"$d/.com.apple.mobile_container_manager.metadata.plist\"; "
        @"[ -f \"$meta\" ] || continue; "
        @"if grep -qE 'com\\.bee\\.ios|com\\.shopee\\.vn' \"$meta\" 2>/dev/null; then "
        @"bid=$(basename \"$d\"); mkdir -p \"$tmp/$bid\"; cp -R \"$d/Documents/.\" \"$tmp/$bid/\" 2>/dev/null; "
        @"fi; done; "
        @"tar -czf \"$dest\" -C \"$tmp\" . 2>/dev/null; "
        @"rm -rf \"$tmp\"", dest];

    int status = DCPRunShell(script);
    [self showResult:@"Backup" message:(status == 0 ? dest : @"Failed to spawn shell.")];
}

- (void)doRespring {
    [self saveAll];
    [self saveEnabledApps];
    DCPPostDarwin(DCPNotifyRespring);
    DCPRunShell(@"/var/jb/usr/bin/killall -9 SpringBoard 2>/dev/null || /var/jb/usr/bin/sbreload 2>/dev/null || true");
    [self showResult:@"Respring" message:@"SpringBoard will restart."];
}

- (void)showResult:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// ---------------------------------------------
//  Table
// ---------------------------------------------
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == DCPProfileSection) return 3;
    if (section == DCPAppsSection)    return (NSInteger)self.apps.count;
    return 5;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == DCPProfileSection) return @"Spoof Profile";
    if (section == DCPAppsSection) {
        return [NSString stringWithFormat:@"Applications (%lu selected)",
                (unsigned long)self.enabledApps.count];
    }
    return @"Actions";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == DCPAppsSection) {
        return @"Toggle an app, then kill and relaunch it (or Respring). Only enabled apps are hooked.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *reuse = @"DCPCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuse];
    }
    cell.accessoryView = nil;
    cell.imageView.image = nil;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.text = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    if (indexPath.section == DCPProfileSection) {
        NSArray *titles = @[@"Model", @"Serial", @"IDFV"];
        NSArray *keys = @[@"model", @"serial", @"idfv"];
        cell.textLabel.text = titles[indexPath.row];
        cell.detailTextLabel.text = [self.cfg[keys[indexPath.row]] description] ?: @"(none)";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    if (indexPath.section == DCPAppsSection) {
        NSDictionary *app = self.apps[indexPath.row];
        NSString *bid = app[@"bid"];
        cell.textLabel.text = app[@"name"];
        cell.detailTextLabel.text = bid;

        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = [self.enabledApps containsObject:bid];
        objc_setAssociatedObject(toggle, &kDCPBundleIDKey, bid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [toggle addTarget:self action:@selector(appSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSArray *titles = @[@"Random All (1-Click)", @"Wipe Shopee", @"Clear Keychain",
                        @"Backup", @"Respring"];
    NSArray *colors = @[[UIColor systemBlueColor], [UIColor systemOrangeColor],
                        [UIColor systemPurpleColor], [UIColor systemGreenColor],
                        [UIColor systemRedColor]];
    cell.textLabel.text = titles[indexPath.row];
    cell.textLabel.textColor = colors[indexPath.row];
    return cell;
}

- (void)appSwitchChanged:(UISwitch *)sender {
    NSString *bid = objc_getAssociatedObject(sender, &kDCPBundleIDKey);
    if (![bid isKindOfClass:[NSString class]]) return;
    if (sender.on) [self.enabledApps addObject:bid];
    else           [self.enabledApps removeObject:bid];
    [self saveEnabledApps];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:DCPAppsSection]
                 withRowAnimation:UITableViewRowAnimationNone];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != DCPActionsSection) return;

    if (indexPath.row == 0) {
        [self randomizeAll];
        [self.tableView reloadData];
    } else if (indexPath.row == 1) {
        [self wipeShopeeData];
    } else if (indexPath.row == 2) {
        [self clearKeychain];
    } else if (indexPath.row == 3) {
        [self backupData];
    } else {
        [self doRespring];
    }
}

@end
