// RootViewController.m — DeviceChanger Pro 4.0 (PER-APP SPOOFING)
//
// - Danh sách app lấy từ LSApplicationWorkspace (private, gọi qua objc runtime).
// - Mỗi app 1 UISwitch; bật/tắt ghi ngay mảng EnabledApps vào CFPreferences.
// - Random All chỉ đổi thông tin spoof, KHÔNG đụng danh sách app đã chọn.
// - Wipe Shopee / Backup chạy bằng posix_spawn (không system()).

#import "RootViewController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <spawn.h>
#import <sys/wait.h>
#import <fcntl.h>
#import <unistd.h>

extern char **environ;

static CFStringRef const DCPDomainRef = CFSTR("com.outcome.devicechangerpro");
static NSString * const DCPNotifyRespring = @"com.outcome.devicechanger.respring";

static const NSInteger DCPProfileSection = 0;
static const NSInteger DCPAppsSection    = 1;
static const NSInteger DCPActionsSection = 2;

static char kDCPBundleIDKey;

// ─────────────────────────────────────────────────────────────
//  CFPreferences
// ─────────────────────────────────────────────────────────────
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

// ─────────────────────────────────────────────────────────────
//  posix_spawn
// ─────────────────────────────────────────────────────────────
static int DCPRunShell(NSString *script) {
    NSString *shPath = @"/var/jb/usr/bin/sh";
    if (access([shPath UTF8String], X_OK) != 0) shPath = @"/bin/sh";

    const char *sh = [shPath UTF8String];
    const char *cmd = [script UTF8String];
    char *argv[] = { (char *)sh, (char *)"-c", (char *)cmd, NULL };

    pid_t pid = 0;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

    int rc = posix_spawn(&pid, sh, &actions, NULL, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    if (rc != 0) return -1;

    int status = 0;
    waitpid(pid, &status, 0);
    return status;
}

// ─────────────────────────────────────────────────────────────
//  App list (LSApplicationWorkspace qua runtime)
// ─────────────────────────────────────────────────────────────
static NSArray<NSDictionary *> *DCPInstalledApps(void) {
    NSMutableArray *apps = [NSMutableArray array];
    @try {
        Class wsCls = objc_getClass("LSApplicationWorkspace");
        if (!wsCls) return apps;

        id ws = ((id (*)(id, SEL))objc_msgSend)((id)wsCls, sel_registerName("defaultWorkspace"));
        if (!ws) return apps;

        SEL selAll = sel_registerName("allInstalledApplications");
        if (!((BOOL (*)(id, SEL, SEL))objc_msgSend)(ws, sel_registerName("respondsToSelector:"), selAll)) return apps;

        NSArray *proxies = ((id (*)(id, SEL))objc_msgSend)(ws, selAll);
        if (![proxies isKindOfClass:[NSArray class]]) return apps;

        for (id proxy in proxies) {
            @try {
                NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, sel_registerName("bundleIdentifier"));
                if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;
                if ([bid hasPrefix:@"com.apple."]) continue;
                if ([bid isEqualToString:@"com.outcome.devicechangerpro"]) continue;

                NSString *name = nil;
                SEL selName = sel_registerName("localizedName");
                if (((BOOL (*)(id, SEL, SEL))objc_msgSend)(proxy, sel_registerName("respondsToSelector:"), selName)) {
                    name = ((id (*)(id, SEL))objc_msgSend)(proxy, selName);
                }
                if (![name isKindOfClass:[NSString class]] || name.length == 0) name = bid;

                [apps addObject:@{@"bid": bid, @"name": name}];
            } @catch (NSException *e) {
                (void)e;
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }

    return [apps sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
}

static UIImage *DCPIconForBundle(NSString *bid) {
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
        if ([app respondsToSelector:sel]) {
            CGFloat scale = [UIScreen mainScreen].scale;
            UIImage *img = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(app, sel, bid, 0, scale);
            if (img) return img;
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return nil;
}

// ─────────────────────────────────────────────────────────────
//  UI
// ─────────────────────────────────────────────────────────────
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

    self.apps = DCPInstalledApps();
    [self.tableView reloadData];
}

- (void)loadConfig {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSArray<NSString *> *keys = @[@"Enabled", @"model", @"name", @"board", @"ncpu", @"memsize",
                                  @"version", @"serial", @"udid", @"ecid", @"idfv", @"idfa",
                                  @"carrier", @"lat", @"lon", @"battery", @"batteryState"];
    for (NSString *key in keys) {
        id v = DCPGet(key);
        if (v) d[key] = v;
    }
    self.cfg = d;
}

- (void)loadEnabledApps {
    NSArray *saved = DCPGet(@"EnabledApps");
    if ([saved isKindOfClass:[NSArray class]]) {
        self.enabledApps = [NSMutableSet setWithArray:saved];
    } else {
        self.enabledApps = [NSMutableSet set];
    }
}

- (void)seedDefaultsIfNeeded {
    if (!self.cfg[@"Enabled"]) self.cfg[@"Enabled"] = @YES;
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

#pragma mark - Random

- (NSArray<NSDictionary *> *)supportedModels {
    static NSArray<NSDictionary *> *models = nil;
    if (!models) {
        models = @[
            @{@"model": @"iPhone9,1",  @"name": @"iPhone 7",      @"board": @"D10AP",
              @"ncpu": @2, @"memsize": @(2ULL * 1024 * 1024 * 1024), @"version": @"15.8"},
            @{@"model": @"iPhone9,3",  @"name": @"iPhone 7 Plus", @"board": @"D11AP",
              @"ncpu": @2, @"memsize": @(3ULL * 1024 * 1024 * 1024), @"version": @"15.8"},
            @{@"model": @"iPhone10,1", @"name": @"iPhone 8",      @"board": @"D20AP",
              @"ncpu": @6, @"memsize": @(2ULL * 1024 * 1024 * 1024), @"version": @"15.8"},
            @{@"model": @"iPhone10,2", @"name": @"iPhone 8 Plus", @"board": @"D21AP",
              @"ncpu": @6, @"memsize": @(3ULL * 1024 * 1024 * 1024), @"version": @"15.8"},
            @{@"model": @"iPhone10,3", @"name": @"iPhone X",      @"board": @"D22AP",
              @"ncpu": @6, @"memsize": @(3ULL * 1024 * 1024 * 1024), @"version": @"15.8"},
        ];
    }
    return models;
}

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
    for (int i = 0; i < 40; i++) {
        [s appendFormat:@"%x", arc4random_uniform(16)];
    }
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

- (double)randomLatitude {
    return 8.0 + ((double)arc4random_uniform(100000) / 100000.0) * 14.0;
}

- (double)randomLongitude {
    return 102.0 + ((double)arc4random_uniform(100000) / 100000.0) * 7.0;
}

- (void)applyModelEntry:(NSDictionary *)entry {
    self.cfg[@"model"]   = entry[@"model"];
    self.cfg[@"name"]    = entry[@"name"];
    self.cfg[@"board"]   = entry[@"board"];
    self.cfg[@"ncpu"]    = entry[@"ncpu"];
    self.cfg[@"memsize"] = entry[@"memsize"];
    self.cfg[@"version"] = entry[@"version"];
}

- (void)randomizeAllValues {
    NSArray *models = [self supportedModels];
    [self applyModelEntry:models[arc4random_uniform((uint32_t)models.count)]];
    self.cfg[@"Enabled"]      = @YES;
    self.cfg[@"serial"]       = [self randomSerial];
    self.cfg[@"udid"]         = [self randomUDID];
    self.cfg[@"ecid"]         = [self randomECID];
    self.cfg[@"idfv"]         = [[NSUUID UUID] UUIDString];
    self.cfg[@"idfa"]         = [[NSUUID UUID] UUIDString];
    self.cfg[@"carrier"]      = [self randomCarrier];
    self.cfg[@"lat"]          = @([self randomLatitude]);
    self.cfg[@"lon"]          = @([self randomLongitude]);
    self.cfg[@"battery"]      = @((double)(20 + arc4random_uniform(80)) / 100.0);
    self.cfg[@"batteryState"] = (arc4random_uniform(2) == 0) ? @1 : @2;
}

- (void)clearSelection {
    [self.enabledApps removeAllObjects];
    [self saveEnabledApps];
    [self.tableView reloadData];
}

#pragma mark - Wipe / Backup

- (void)wipeShopeeData {
    NSString *script =
    @"for d in /var/mobile/Containers/Data/Application/*/; do "
    @"meta=\"$d.com.apple.mobile_container_manager.metadata.plist\"; "
    @"[ -f \"$meta\" ] || meta=\"$d/.com.apple.mobile_container_manager.metadata.plist\"; "
    @"[ -f \"$meta\" ] || continue; "
    @"if grep -qE 'com\\.bee\\.ios|com\\.shopee\\.vn' \"$meta\" 2>/dev/null; then "
    @"rm -rf \"$d/Library/Caches/\"* \"$d/Library/Preferences/\"* \"$d/Documents/\"* \"$d/tmp/\"* 2>/dev/null; "
    @"fi; done";
    int status = DCPRunShell(script);
    [self showResult:@"Wipe Shopee" message:(status == 0 ? @"Done." : @"Failed to spawn shell.")];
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

- (void)showResult:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == DCPProfileSection) return 3;
    if (section == DCPAppsSection)    return (NSInteger)self.apps.count;
    return 4;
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
        return @"Toggle apps to spoof. Unselected apps run 100% stock (no hooks). Respring to apply.";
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
        UIImage *icon = DCPIconForBundle(bid);
        if (icon) cell.imageView.image = icon;

        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.on = [self.enabledApps containsObject:bid];
        objc_setAssociatedObject(toggle, &kDCPBundleIDKey, bid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [toggle addTarget:self action:@selector(appSwitchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }

    NSArray *titles = @[@"Random All (1-Click)", @"Wipe Shopee", @"Backup", @"Respring"];
    NSArray *colors = @[[UIColor systemBlueColor], [UIColor systemOrangeColor],
                        [UIColor systemGreenColor], [UIColor systemRedColor]];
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
        [self randomizeAllValues];
        [self saveAll];
        [self.tableView reloadData];
        [self showResult:@"Randomized"
                 message:[NSString stringWithFormat:@"Applied to %lu selected app(s). Respring to apply.",
                          (unsigned long)self.enabledApps.count]];
    } else if (indexPath.row == 1) {
        [self wipeShopeeData];
    } else if (indexPath.row == 2) {
        [self backupData];
    } else {
        [self saveAll];
        [self saveEnabledApps];
        DCPPostDarwin(DCPNotifyRespring);
    }
}

// Public cho AppDelegate (Darwin randomize notification)
- (void)randomizeAll {
    [self randomizeAllValues];
    [self saveAll];
    [self showResult:@"Randomized"
             message:[NSString stringWithFormat:@"Applied to %lu selected app(s).",
                      (unsigned long)self.enabledApps.count]];
}

@end
