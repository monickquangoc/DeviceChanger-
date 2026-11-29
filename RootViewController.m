// RootViewController.m — DeviceChanger Pro 3.0
//
// - Ghi config bằng CFPreferencesSetAppValue (không writeToFile, không system()).
// - Model chỉ trong khung iPhone 7 / 7 Plus / 8 / 8 Plus / X (A10-A11, iOS 15.8).
// - Wipe Shopee/Bee và Backup bằng posix_spawn.

#import "RootViewController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <spawn.h>
#import <sys/wait.h>
#import <fcntl.h>
#import <unistd.h>

extern char **environ;

static CFStringRef const DCPDomainRef = CFSTR("com.outcome.devicechangerpro");
static NSString * const DCPNotifyConfig  = @"com.outcome.devicechanger.configchanged";
static NSString * const DCPNotifyRespring = @"com.outcome.devicechanger.respring";

static const NSInteger DCPStatusSection   = 0;
static const NSInteger DCPIdentitySection = 1;
static const NSInteger DCPLocationSection = 2;
static const NSInteger DCPBatterySection  = 3;
static const NSInteger DCPActionsSection  = 4;

// ─────────────────────────────────────────────────────────────
//  CFPreferences helpers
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
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterPostNotification(center, (__bridge CFStringRef)name, NULL, NULL, true);
}

// ─────────────────────────────────────────────────────────────
//  posix_spawn (KHÔNG dùng system())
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
//  UI
// ─────────────────────────────────────────────────────────────
@interface RootViewController ()
@property (nonatomic, strong) NSMutableDictionary *cfg;
@end

@implementation RootViewController

#pragma mark - Model table (phần cứng cho phép)

// Mỗi entry tương ứng đúng cụm phần cứng: board, số core, RAM, iOS.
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

#pragma mark - Lifecycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"DeviceChanger Pro";
    self.tableView.rowHeight = 48.0;

    [self loadConfig];
    [self seedDefaultsIfNeeded];
    [self saveAll];
    [self.tableView reloadData];
}

- (void)loadConfig {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSArray<NSString *> *keys = @[@"Enabled", @"HideJB", @"model", @"name", @"board", @"ncpu",
                                  @"memsize", @"version", @"serial", @"udid", @"ecid",
                                  @"idfv", @"idfa", @"carrier", @"lat", @"lon",
                                  @"battery", @"batteryState"];
    for (NSString *key in keys) {
        id v = DCPGet(key);
        if (v) d[key] = v;
    }
    self.cfg = d;
}

- (void)seedDefaultsIfNeeded {
    if (!self.cfg[@"Enabled"]) self.cfg[@"Enabled"] = @YES;
    if (!self.cfg[@"HideJB"]) self.cfg[@"HideJB"] = @YES;
    if (!self.cfg[@"model"]) [self randomizeAllValues];
}

- (void)saveAll {
    for (NSString *key in self.cfg.allKeys) {
        DCPSet(key, self.cfg[key]);
    }
    DCPSync();
}

#pragma mark - Random generators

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
    return 8.0 + ((double)arc4random_uniform(100000) / 100000.0) * 14.0;   // 8 .. 22
}

- (double)randomLongitude {
    return 102.0 + ((double)arc4random_uniform(100000) / 100000.0) * 7.0;  // 102 .. 109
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
    self.cfg[@"HideJB"]       = @YES;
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

- (void)randomizeField:(NSString *)key {
    if ([key isEqualToString:@"model"]) {
        NSArray *models = [self supportedModels];
        [self applyModelEntry:models[arc4random_uniform((uint32_t)models.count)]];
    } else if ([key isEqualToString:@"serial"])   self.cfg[key] = [self randomSerial];
    else if ([key isEqualToString:@"udid"])       self.cfg[key] = [self randomUDID];
    else if ([key isEqualToString:@"ecid"])       self.cfg[key] = [self randomECID];
    else if ([key isEqualToString:@"idfv"])       self.cfg[key] = [[NSUUID UUID] UUIDString];
    else if ([key isEqualToString:@"idfa"])       self.cfg[key] = [[NSUUID UUID] UUIDString];
    else if ([key isEqualToString:@"carrier"])    self.cfg[key] = [self randomCarrier];
    else if ([key isEqualToString:@"lat"])        self.cfg[key] = @([self randomLatitude]);
    else if ([key isEqualToString:@"lon"])        self.cfg[key] = @([self randomLongitude]);
    else if ([key isEqualToString:@"battery"])    self.cfg[key] = @((double)(20 + arc4random_uniform(80)) / 100.0);
    else if ([key isEqualToString:@"batteryState"]) self.cfg[key] = (arc4random_uniform(2) == 0) ? @1 : @2;
}

#pragma mark - Actions: wipe / backup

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
    [self showResultTitle:@"Wipe Shopee" message:(status == 0 ? @"Done." : @"Failed to spawn shell.")];
}

- (void)backupData {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *stamp = [fmt stringFromDate:[NSDate date]];
    NSString *dest = [NSString stringWithFormat:@"/var/mobile/Documents/DCP-Backup-%@.tar.gz", stamp];

    NSString *script = [NSString stringWithFormat:
        @"dest='%@'; tmp=\"/tmp/dcp_backup_$$\"; mkdir -p \"$tmp\" /var/mobile/Documents; "
         "cp /var/mobile/Library/Preferences/com.outcome.devicechangerpro.plist \"$tmp/\" 2>/dev/null; "
         "for d in /var/mobile/Containers/Data/Application/*/; do "
         "meta=\"$d.com.apple.mobile_container_manager.metadata.plist\"; "
         "[ -f \"$meta\" ] || meta=\"$d/.com.apple.mobile_container_manager.metadata.plist\"; "
         "[ -f \"$meta\" ] || continue; "
         "if grep -qE 'com\\.bee\\.ios|com\\.shopee\\.vn' \"$meta\" 2>/dev/null; then "
         "bid=$(basename \"$d\"); mkdir -p \"$tmp/$bid\"; cp -R \"$d/Documents/.\" \"$tmp/$bid/\" 2>/dev/null; "
         "fi; done; "
         "tar -czf \"$dest\" -C \"$tmp\" . 2>/dev/null; "
         "rm -rf \"$tmp\"", dest];

    int status = DCPRunShell(script);
    if (status == 0) {
        [self showResultTitle:@"Backup" message:dest];
    } else {
        [self showResultTitle:@"Backup" message:@"Failed to spawn shell."];
    }
}

- (void)showResultTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - String helpers

- (NSString *)valueForKey:(NSString *)key {
    id v = self.cfg[key];
    if (!v) return @"(none)";
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [NSString stringWithFormat:@"%@", v];
    return [v description];
}

- (NSString *)batteryStateString {
    NSInteger state = [self.cfg[@"batteryState"] integerValue];
    if (state == 2) return @"Charging (2)";
    if (state == 3) return @"Full (3)";
    return @"Unplugged (1)";
}

#pragma mark - Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 5;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case DCPStatusSection:   return 2;   // Enabled + Hide Jailbreak
        case DCPIdentitySection: return 7;
        case DCPLocationSection: return 2;
        case DCPBatterySection:  return 2;
        case DCPActionsSection:  return 4;   // Random / Wipe / Backup / Respring
        default: return 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case DCPStatusSection:   return @"Status";
        case DCPIdentitySection: return @"Device Identity";
        case DCPLocationSection: return @"Location";
        case DCPBatterySection:  return @"Battery";
        case DCPActionsSection:  return @"Actions";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == DCPActionsSection) {
        return @"Tap a row to randomize it. Respring to apply system-wide.";
    }
    return nil;
}

- (NSArray<NSString *> *)identityKeys {
    return @[@"model", @"serial", @"udid", @"ecid", @"idfv", @"idfa", @"carrier"];
}

- (NSArray<NSString *> *)identityTitles {
    return @[@"Model", @"Serial", @"UDID", @"ECID", @"IDFV", @"IDFA", @"Carrier"];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"DCPCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:cellId];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.text = nil;

    NSInteger section = indexPath.section;
    NSInteger row = indexPath.row;

    if (section == DCPStatusSection) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [[UISwitch alloc] init];
        if (row == 0) {
            cell.textLabel.text = @"Enabled";
            toggle.on = [self.cfg[@"Enabled"] boolValue];
            [toggle addTarget:self action:@selector(enabledChanged:) forControlEvents:UIControlEventValueChanged];
        } else {
            cell.textLabel.text = @"Hide Jailbreak";
            toggle.on = [self.cfg[@"HideJB"] boolValue];
            [toggle addTarget:self action:@selector(hideJBChanged:) forControlEvents:UIControlEventValueChanged];
        }
        cell.accessoryView = toggle;
        return cell;
    }

    if (section == DCPIdentitySection) {
        NSArray *keys = [self identityKeys];
        NSArray *titles = [self identityTitles];
        NSString *key = keys[row];
        cell.textLabel.text = titles[row];
        cell.detailTextLabel.text = [self valueForKey:key];
        return cell;
    }

    if (section == DCPLocationSection) {
        cell.textLabel.text = (row == 0) ? @"Latitude" : @"Longitude";
        cell.detailTextLabel.text = [self valueForKey:(row == 0 ? @"lat" : @"lon")];
        return cell;
    }

    if (section == DCPBatterySection) {
        if (row == 0) {
            cell.textLabel.text = @"Level";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f%%",
                                         [self.cfg[@"battery"] doubleValue] * 100.0];
        } else {
            cell.textLabel.text = @"State";
            cell.detailTextLabel.text = [self batteryStateString];
        }
        return cell;
    }

    if (section == DCPActionsSection) {
        if (row == 0) {
            cell.textLabel.text = @"Random All (1-Click)";
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else if (row == 1) {
            cell.textLabel.text = @"Wipe Shopee";
            cell.textLabel.textColor = [UIColor systemOrangeColor];
        } else if (row == 2) {
            cell.textLabel.text = @"Backup";
            cell.textLabel.textColor = [UIColor systemGreenColor];
        } else {
            cell.textLabel.text = @"Respring";
            cell.textLabel.textColor = [UIColor systemRedColor];
        }
        return cell;
    }

    return cell;
}

#pragma mark - Actions

- (void)enabledChanged:(UISwitch *)sender {
    self.cfg[@"Enabled"] = sender.on ? @YES : @NO;
    [self saveAll];
    DCPPostDarwin(DCPNotifyConfig);
}

- (void)hideJBChanged:(UISwitch *)sender {
    self.cfg[@"HideJB"] = sender.on ? @YES : @NO;
    [self saveAll];
    DCPPostDarwin(DCPNotifyConfig);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    NSInteger section = indexPath.section;
    NSInteger row = indexPath.row;

    if (section == DCPStatusSection) return;

    if (section == DCPIdentitySection) {
        NSString *key = [self identityKeys][row];
        [self randomizeField:key];
        [self saveAll];
        DCPPostDarwin(DCPNotifyConfig);
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationFade];
        return;
    }

    if (section == DCPLocationSection) {
        [self randomizeField:(row == 0 ? @"lat" : @"lon")];
        [self saveAll];
        DCPPostDarwin(DCPNotifyConfig);
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:DCPLocationSection]
                 withRowAnimation:UITableViewRowAnimationFade];
        return;
    }

    if (section == DCPBatterySection) {
        [self randomizeField:(row == 0 ? @"battery" : @"batteryState")];
        [self saveAll];
        DCPPostDarwin(DCPNotifyConfig);
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:DCPBatterySection]
                 withRowAnimation:UITableViewRowAnimationFade];
        return;
    }

    if (section == DCPActionsSection) {
        if (row == 0) {
            [self randomizeAll];
            [tableView reloadData];
            [self showResultTitle:@"Device Randomized" message:@"Press Respring to apply system-wide."];
        } else if (row == 1) {
            [self wipeShopeeData];
        } else if (row == 2) {
            [self backupData];
        } else {
            [self saveAll];
            DCPPostDarwin(DCPNotifyRespring);
        }
        return;
    }
}

// Public: dùng cho AppDelegate (Darwin notification)
- (void)randomizeAll {
    [self randomizeAllValues];
    [self saveAll];
    DCPPostDarwin(DCPNotifyConfig);
}

@end
