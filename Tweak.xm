// Tweak.xm — DeviceChanger Pro 3.0 (rootless, iOS 15.x, ElleKit)
//
// Phạm vi spoof: CHỈ iPhone 7 / 7 Plus / 8 / 8 Plus / X (A10-A11, iOS 15.8)
// => không lệch chip với phần cứng thật (iPhone 7 = A10).
//
// Gồm:
//  - Spoof UIDevice / ASIdentifierManager / CLLocationManager / CTCarrier / WKWebView
//  - Spoof MGCopyAnswer / IOKit / uname / sysctlbyname (model, board, ncpu, memsize)
//  - Anti-JB: hide path (stat/lstat/access/fopen/opendir/dlopen/NSFileManager)
//  - Anti-JB: clear P_TRACED (sysctl) + CS_DEBUGGED/CS_GET_TASK_ALLOW (csops)
//  - Anti-JB: vô hiệu DYLD_INSERT_LIBRARIES qua getenv
//
// Chỉ link Foundation + CoreFoundation + substrate (không kéo UIKit vào daemon).

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <stdio.h>
#import <dirent.h>
#import <errno.h>
#import <string.h>
#import <stdlib.h>
#import <unistd.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif
extern void MSHookFunction(void *symbol, void *replace, void **result);
extern void MSHookMessageEx(Class cls, SEL sel, IMP imp, IMP *result);
#ifdef __cplusplus
}
#endif

// ─────────────────────────────────────────────────────────────
//  CONSTANTS
// ─────────────────────────────────────────────────────────────
#define DCP_DOMAIN        CFSTR("com.outcome.devicechangerpro")
#define DCP_NOTIFY_CONFIG CFSTR("com.outcome.devicechanger.configchanged")
#define DCP_NOTIFY_RESP   CFSTR("com.outcome.devicechanger.respring")
#define DCP_PLIST_PATH    @"/var/mobile/Library/Preferences/com.outcome.devicechangerpro.plist"

#define DCP_P_TRACED          0x00000800
#define DCP_CS_DEBUGGED       0x10000000
#define DCP_CS_GET_TASK_ALLOW 0x00000004
#define DCP_CS_OPS_STATUS     0

// ─────────────────────────────────────────────────────────────
//  CONFIG (CFPreferences)
// ─────────────────────────────────────────────────────────────
static NSDictionary *gConfig = nil;

// Cờ chống đệ quy: trong lúc đọc config, hook stat/fopen cũng chạy — phải bỏ qua hide.
static BOOL gLoadingConfig = NO;

static NSDictionary *DCPLoadConfig(void) {
    if (gLoadingConfig) return @{};
    gLoadingConfig = YES;

    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    @try {
        CFPreferencesAppSynchronize(DCP_DOMAIN);

        NSArray *keys = @[@"Enabled", @"HideJB", @"model", @"name", @"board", @"ncpu", @"memsize",
                          @"version", @"serial", @"udid", @"ecid", @"idfv", @"idfa", @"carrier",
                          @"lat", @"lon", @"battery", @"batteryState", @"js"];
        for (NSString *key in keys) {
            CFPropertyListRef v = CFPreferencesCopyValue((__bridge CFStringRef)key,
                                                         DCP_DOMAIN,
                                                         CFSTR("mobile"),
                                                         kCFPreferencesAnyHost);
            if (!v) v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, DCP_DOMAIN);
            if (v) out[key] = CFBridgingRelease(v);
        }

        if (out.count == 0) {
            NSDictionary *fileCfg = nil;
            @try {
                fileCfg = [NSDictionary dictionaryWithContentsOfFile:DCP_PLIST_PATH];
            } @catch (NSException *e) {
                (void)e;
                fileCfg = nil;
            }
            if (fileCfg.count) [out addEntriesFromDictionary:fileCfg];
        }
    } @catch (NSException *e) {
        (void)e;
    } @finally {
        gLoadingConfig = NO;
    }
    return [out copy];
}

static NSDictionary *DCPConfig(void) {
    if (!gConfig) gConfig = DCPLoadConfig();
    return gConfig ?: @{};
}

static void DCPReloadConfig(void) {
    gConfig = DCPLoadConfig();
}

static BOOL DCPEnabled(void) {
    NSDictionary *c = DCPConfig();
    id enabled = c[@"Enabled"];
    if (enabled && [enabled respondsToSelector:@selector(boolValue)]) return [enabled boolValue];
    return (c[@"model"] != nil) || (c[@"serial"] != nil);
}

static BOOL DCPHideEnabled(void) {
    NSDictionary *c = DCPConfig();
    id hide = c[@"HideJB"];
    if (hide && [hide respondsToSelector:@selector(boolValue)]) return [hide boolValue];
    return YES; // mặc định bật
}

static NSString *DCPStr(NSString *key) {
    id v = DCPConfig()[key];
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return nil;
}

static BOOL DCPHasValue(NSString *key) {
    id v = DCPConfig()[key];
    return v != nil && ![v isEqual:[NSNull null]];
}

static double DCPDouble(NSString *key, double fallback) {
    id v = DCPConfig()[key];
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return fallback;
}

static long DCPInteger(NSString *key, long fallback) {
    id v = DCPConfig()[key];
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return fallback;
}

static uint64_t DCPU64(NSString *key, uint64_t fallback) {
    id v = DCPConfig()[key];
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v unsignedLongLongValue];
    if ([v isKindOfClass:[NSString class]]) return strtoull([(NSString *)v UTF8String], NULL, 10);
    return fallback;
}

static CFTypeRef DCPRetainedString(NSString *s) {
    if (s.length == 0) return NULL;
    return CFBridgingRetain([s copy]);
}

// ─────────────────────────────────────────────────────────────
//  PROCESS CLASSIFICATION (không hide trong chính tool của JB)
// ─────────────────────────────────────────────────────────────
static NSString *DCPExecutablePath(void) {
    char buf[4096];
    uint32_t size = sizeof(buf);
    if (_NSGetExecutablePath(buf, &size) == 0) {
        return [NSString stringWithUTF8String:buf];
    }
    return nil;
}

// Chỉ hide trong app thứ 3 (Shopee, Bee, app check JB...).
// KHÔNG hide trong Apple daemon/app (amfid, securityd, SpringBoard, Settings...)
// và KHÔNG hide trong tool của jailbreak (dpkg/sh/tar/DCPApp) để tránh tự bắn chân.
static BOOL DCPIsTargetProcess(void) {
    static int cached = -1;
    if (cached < 0) {
        cached = 0;
        NSString *name = [[NSProcessInfo processInfo] processName];
        NSArray *skipNames = @[@"DCPApp", @"SpringBoard", @"Preferences", @"dpkg", @"apt",
                               @"apt-get", @"sh", @"bash", @"ssh", @"tar", @"gzip",
                               @"uicache", @"sbreload", @"launchctl", @"jailbreakd"];
        BOOL skipName = name && [skipNames containsObject:name];

        NSString *exe = DCPExecutablePath();
        BOOL isJBTool = exe && ([exe hasPrefix:@"/var/jb"] || [exe hasPrefix:@"/private/preboot"]);

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        BOOL thirdParty = bid.length > 0 && ![bid hasPrefix:@"com.apple."];

        if (thirdParty && !skipName && !isJBTool) cached = 1;
    }
    return cached == 1;
}

// ─────────────────────────────────────────────────────────────
//  ANTI-JAILBREAK: PATH HIDING
// ─────────────────────────────────────────────────────────────
static const char *kDCPHiddenPaths[] = {
    "/var/jb",
    "/var/lib/dpkg",
    "/var/cache/apt",
    "/var/lib/apt",
    "/etc/apt",
    "/var/lib/cydia",
    "/var/lib/sileo",
    "/var/mobile/Library/Sileo",
    "/var/mobile/Library/Cydia",
    "/Applications/Cydia.app",
    "/Applications/Sileo.app",
    "/Applications/Zebra.app",
    "/usr/sbin/sshd",
    "/usr/bin/ssh",
    "/usr/bin/ssh-keygen",
    "/bin/bash",
    "/bin/sh",
    "/.installed_dopamine",
    "/private/preboot",
    "/Library/MobileSubstrate",
    "Substrate",
    "substrate",
    "ElleKit",
    "ellekit",
    "/usr/lib/libhooker",
    "/usr/lib/libsubstitute",
    "/usr/lib/libellekit",
    "libjailbreak",
    "TweakInject",
    ".jbroot",
    "devicechangerpro",
    NULL
};

static BOOL DCPShouldHidePath(const char *path) {
    if (!path) return NO;
    if (gLoadingConfig) return NO;   // chống đệ quy khi chính ta đang đọc config
    if (!DCPEnabled() || !DCPHideEnabled()) return NO;
    if (!DCPIsTargetProcess()) return NO;

    for (int i = 0; kDCPHiddenPaths[i] != NULL; i++) {
        if (strstr(path, kDCPHiddenPaths[i]) != NULL) return YES;
    }
    return NO;
}

// ─────────────────────────────────────────────────────────────
//  LIBC HOOKS
// ─────────────────────────────────────────────────────────────
static int (*orig_stat)(const char *, struct stat *);
static int (*orig_lstat)(const char *, struct stat *);
static int (*orig_stat_inode64)(const char *, struct stat *);
static int (*orig_lstat_inode64)(const char *, struct stat *);
static int (*orig_access)(const char *, int);
static FILE *(*orig_fopen)(const char *, const char *);
static DIR *(*orig_opendir)(const char *);
static void *(*orig_dlopen)(const char *, int);
static char *(*orig_getenv)(const char *);
static const char *(*orig_dyld_image_name)(uint32_t);

static int hk_stat(const char *path, struct stat *buf) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return -1; }
    return orig_stat ? orig_stat(path, buf) : -1;
}

static int hk_stat_inode64(const char *path, struct stat *buf) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return -1; }
    return orig_stat_inode64 ? orig_stat_inode64(path, buf) : -1;
}

static int hk_lstat(const char *path, struct stat *buf) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return -1; }
    return orig_lstat ? orig_lstat(path, buf) : -1;
}

static int hk_lstat_inode64(const char *path, struct stat *buf) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return -1; }
    return orig_lstat_inode64 ? orig_lstat_inode64(path, buf) : -1;
}

static int hk_access(const char *path, int mode) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return -1; }
    return orig_access ? orig_access(path, mode) : -1;
}

static FILE *hk_fopen(const char *path, const char *mode) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return NULL; }
    return orig_fopen ? orig_fopen(path, mode) : NULL;
}

static DIR *hk_opendir(const char *path) {
    if (DCPShouldHidePath(path)) { errno = ENOENT; return NULL; }
    return orig_opendir ? orig_opendir(path) : NULL;
}

static void *hk_dlopen(const char *path, int mode) {
    if (DCPShouldHidePath(path)) return NULL;
    return orig_dlopen ? orig_dlopen(path, mode) : NULL;
}

static char *hk_getenv(const char *name) {
    if (name) {
        if (strcmp(name, "DYLD_INSERT_LIBRARIES") == 0 ||
            strcmp(name, "DYLD_FORCE_FLAT_NAMESPACE") == 0 ||
            strcmp(name, "JAILBREAK") == 0) {
            return NULL;
        }
    }
    return orig_getenv ? orig_getenv(name) : NULL;
}

// Ẩn dylib của jailbreak/tweak khỏi _dyld_get_image_name(3)
// (Shopee hay dò danh sách image để tìm substrate/ellekit)
static const char *hk_dyld_image_name(uint32_t index) {
    const char *name = orig_dyld_image_name ? orig_dyld_image_name(index) : NULL;
    // Chỉ hide khi config đã nạp — tránh gọi CFPreferences quá sớm trong dyld init.
    if (name && gConfig && DCPShouldHidePath(name)) return NULL;
    return name;
}

// ─────────────────────────────────────────────────────────────
//  NSFileManager HOOKS
// ─────────────────────────────────────────────────────────────
static IMP orig_fm_exists = NULL;
static IMP orig_fm_exists_dir = NULL;

static BOOL hk_fm_exists(id self, SEL _cmd, NSString *path) {
    if (path && [path isKindOfClass:[NSString class]] && DCPShouldHidePath([path UTF8String])) return NO;
    return orig_fm_exists ? ((BOOL (*)(id, SEL, id))orig_fm_exists)(self, _cmd, path) : NO;
}

static BOOL hk_fm_exists_dir(id self, SEL _cmd, NSString *path, BOOL *isDir) {
    if (path && [path isKindOfClass:[NSString class]] && DCPShouldHidePath([path UTF8String])) {
        if (isDir) *isDir = NO;
        return NO;
    }
    return orig_fm_exists_dir ? ((BOOL (*)(id, SEL, id, BOOL *))orig_fm_exists_dir)(self, _cmd, path, isDir) : NO;
}

// ─────────────────────────────────────────────────────────────
//  ANTI-DEBUG: sysctl P_TRACED + csops CS_DEBUGGED
// ─────────────────────────────────────────────────────────────
static int (*orig_sysctl)(int *, unsigned int, void *, size_t *, void *, size_t);
static int (*orig_csops)(pid_t, unsigned int, void *, size_t);

static int hk_sysctl(int *name, unsigned int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    int r = orig_sysctl ? orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen) : -1;
    if (r == 0 && oldp && name && namelen >= 3 &&
        name[0] == CTL_KERN && name[1] == KERN_PROC && name[2] == KERN_PROC_PID) {
        struct kinfo_proc *kp = (struct kinfo_proc *)oldp;
        kp->kp_proc.p_flag &= ~DCP_P_TRACED;
    }
    return r;
}

static int hk_csops(pid_t pid, unsigned int ops, void *addr, size_t size) {
    int r = orig_csops ? orig_csops(pid, ops, addr, size) : -1;
    if (r == 0 && ops == DCP_CS_OPS_STATUS && addr && size >= sizeof(uint32_t)) {
        uint32_t *status = (uint32_t *)addr;
        *status &= ~(DCP_CS_DEBUGGED | DCP_CS_GET_TASK_ALLOW);
    }
    return r;
}

// ─────────────────────────────────────────────────────────────
//  SYSCtlBYNAME / UNAME
// ─────────────────────────────────────────────────────────────
typedef int (*DCPSysctlFn)(const char *, void *, size_t *, void *, size_t);
static DCPSysctlFn orig_sysctlbyname = NULL;

static int DCPWriteCString(const char *value, void *oldp, size_t *oldlenp) {
    if (!value) return -1;
    size_t need = strlen(value) + 1;
    if (!oldp) {
        if (oldlenp) *oldlenp = need;
        return 0;
    }
    if (!oldlenp) return -1;
    size_t cap = *oldlenp;
    size_t n = need < cap ? need : cap;
    memcpy(oldp, value, n);
    ((char *)oldp)[n - 1] = '\0';
    *oldlenp = n;
    return 0;
}

static int DCPWriteInt(int value, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = sizeof(int);
        return 0;
    }
    if (!oldlenp || *oldlenp < sizeof(int)) return -1;
    memcpy(oldp, &value, sizeof(int));
    *oldlenp = sizeof(int);
    return 0;
}

static int DCPWriteU64(uint64_t value, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = sizeof(uint64_t);
        return 0;
    }
    if (!oldlenp || *oldlenp < sizeof(uint64_t)) return -1;
    memcpy(oldp, &value, sizeof(uint64_t));
    *oldlenp = sizeof(uint64_t);
    return 0;
}

static int hk_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (name && DCPEnabled()) {
        NSString *key = [NSString stringWithUTF8String:name];
        NSString *model = DCPStr(@"model");
        NSString *board = DCPStr(@"board");

        if ([key isEqualToString:@"hw.machine"] && model.length) {
            return DCPWriteCString(model.UTF8String, oldp, oldlenp);
        }
        if ([key isEqualToString:@"hw.model"] && board.length) {
            return DCPWriteCString(board.UTF8String, oldp, oldlenp);
        }
        if (([key isEqualToString:@"hw.ncpu"] ||
             [key isEqualToString:@"hw.logicalcpu"] ||
             [key isEqualToString:@"hw.logicalcpu_max"] ||
             [key isEqualToString:@"hw.physicalcpu"] ||
             [key isEqualToString:@"hw.physicalcpu_max"] ||
             [key isEqualToString:@"hw.activecpu"]) && DCPHasValue(@"ncpu")) {
            return DCPWriteInt((int)DCPInteger(@"ncpu", 2), oldp, oldlenp);
        }
        if ([key isEqualToString:@"hw.memsize"] && DCPHasValue(@"memsize")) {
            return DCPWriteU64(DCPU64(@"memsize", 0), oldp, oldlenp);
        }
    }
    return orig_sysctlbyname ? orig_sysctlbyname(name, oldp, oldlenp, newp, newlen) : -1;
}

typedef int (*DCPUnameFn)(struct utsname *);
static DCPUnameFn orig_uname = NULL;

static int hk_uname(struct utsname *buf) {
    int r = orig_uname ? orig_uname(buf) : -1;
    if (r == 0 && buf && DCPEnabled()) {
        NSString *model = DCPStr(@"model");
        if (model.length) {
            strncpy(buf->machine, model.UTF8String, sizeof(buf->machine) - 1);
            buf->machine[sizeof(buf->machine) - 1] = '\0';
        }
    }
    return r;
}

// ─────────────────────────────────────────────────────────────
//  OBJC HOOKS: UIDevice
// ─────────────────────────────────────────────────────────────
static IMP orig_uid_name = NULL;
static IMP orig_uid_systemVersion = NULL;
static IMP orig_uid_model = NULL;
static IMP orig_uid_localizedModel = NULL;
static IMP orig_uid_idfv = NULL;
static IMP orig_uid_batteryLevel = NULL;
static IMP orig_uid_batteryState = NULL;

static NSString *hk_uid_name(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *v = DCPStr(@"name");
        if (v.length) return v;
    }
    return orig_uid_name ? ((NSString *(*)(id, SEL))orig_uid_name)(self, _cmd) : nil;
}

static NSString *hk_uid_systemVersion(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *v = DCPStr(@"version");
        if (v.length) return v;
    }
    return orig_uid_systemVersion ? ((NSString *(*)(id, SEL))orig_uid_systemVersion)(self, _cmd) : nil;
}

static NSString *hk_uid_model(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *v = DCPStr(@"model");
        if (v.length) return v;
    }
    return orig_uid_model ? ((NSString *(*)(id, SEL))orig_uid_model)(self, _cmd) : nil;
}

static NSString *hk_uid_localizedModel(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *v = DCPStr(@"name");
        if (v.length) return v;
    }
    return orig_uid_localizedModel ? ((NSString *(*)(id, SEL))orig_uid_localizedModel)(self, _cmd) : nil;
}

static id hk_uid_idfv(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *s = DCPStr(@"idfv");
        if (s.length) {
            NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
            if (uuid) return uuid;
        }
    }
    return orig_uid_idfv ? ((id (*)(id, SEL))orig_uid_idfv)(self, _cmd) : nil;
}

static float hk_uid_batteryLevel(id self, SEL _cmd) {
    if (DCPEnabled() && DCPHasValue(@"battery")) return (float)DCPDouble(@"battery", -1.0);
    return orig_uid_batteryLevel ? ((float (*)(id, SEL))orig_uid_batteryLevel)(self, _cmd) : -1.0f;
}

static long hk_uid_batteryState(id self, SEL _cmd) {
    if (DCPEnabled() && DCPHasValue(@"batteryState")) return DCPInteger(@"batteryState", 1);
    return orig_uid_batteryState ? ((long (*)(id, SEL))orig_uid_batteryState)(self, _cmd) : 0;
}

// ─────────────────────────────────────────────────────────────
//  OBJC HOOKS: ASIdentifierManager
// ─────────────────────────────────────────────────────────────
static IMP orig_idfa = NULL;

static id hk_advertisingIdentifier(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *s = DCPStr(@"idfa");
        if (s.length) {
            NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
            if (uuid) return uuid;
        }
    }
    return orig_idfa ? ((id (*)(id, SEL))orig_idfa)(self, _cmd) : nil;
}

// ─────────────────────────────────────────────────────────────
//  OBJC HOOKS: CLLocationManager
// ─────────────────────────────────────────────────────────────
static IMP orig_loc_location = NULL;
static IMP orig_loc_start = NULL;

static id DCPMakeLocation(void) {
    if (!DCPHasValue(@"lat") || !DCPHasValue(@"lon")) return nil;
    Class cls = objc_getClass("CLLocation");
    if (!cls) return nil;
    id allocd = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc"));
    return ((id (*)(id, SEL, double, double))objc_msgSend)(allocd,
                                                           sel_registerName("initWithLatitude:longitude:"),
                                                           DCPDouble(@"lat", 0.0),
                                                           DCPDouble(@"lon", 0.0));
}

static id hk_loc_location(id self, SEL _cmd) {
    if (DCPEnabled()) {
        id loc = DCPMakeLocation();
        if (loc) return loc;
    }
    return orig_loc_location ? ((id (*)(id, SEL))orig_loc_location)(self, _cmd) : nil;
}

static void hk_loc_start(id self, SEL _cmd) {
    if (orig_loc_start) ((void (*)(id, SEL))orig_loc_start)(self, _cmd);
    if (!DCPEnabled()) return;
    id loc = DCPMakeLocation();
    if (!loc) return;

    id delegate = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("delegate"));
    SEL deliver = sel_registerName("locationManager:didUpdateLocations:");
    if (!delegate) return;
    if (!((BOOL (*)(id, SEL, SEL))objc_msgSend)(delegate, sel_registerName("respondsToSelector:"), deliver)) return;
    NSArray *locations = @[loc];
    ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, deliver, self, locations);
}

// ─────────────────────────────────────────────────────────────
//  OBJC HOOKS: CTCarrier
// ─────────────────────────────────────────────────────────────
static IMP orig_carrier_name = NULL;

static NSString *hk_carrier_name(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *v = DCPStr(@"carrier");
        if (v.length) return v;
    }
    return orig_carrier_name ? ((NSString *(*)(id, SEL))orig_carrier_name)(self, _cmd) : nil;
}

// ─────────────────────────────────────────────────────────────
//  OBJC HOOKS: WKWebView (fingerprint JS)
// ─────────────────────────────────────────────────────────────
static IMP orig_webview_init = NULL;

static NSString *DCPDefaultJS(void) {
    static NSString *js = nil;
    if (!js) {
        js = @"(function(){try{"
              "var d=Object.defineProperty;"
              "d(navigator,'hardwareConcurrency',{get:function(){return 6;}});"
              "d(navigator,'deviceMemory',{get:function(){return 3;}});"
              "d(navigator,'platform',{get:function(){return 'iPhone';}});"
              "d(navigator,'vendor',{get:function(){return 'Apple Computer, Inc.';}});"
              "var gp=WebGLRenderingContext.prototype.getParameter;"
              "WebGLRenderingContext.prototype.getParameter=function(p){"
              " if(p===37445){return 'Apple Inc.';}"
              " if(p===37446){return 'Apple GPU';}"
              " return gp.apply(this,arguments);};"
              "var gl2=window.WebGL2RenderingContext;"
              "if(gl2&&gl2.prototype.getParameter){var gp2=gl2.prototype.getParameter;"
              " gl2.prototype.getParameter=function(p){"
              "  if(p===37445){return 'Apple Inc.';}"
              "  if(p===37446){return 'Apple GPU';}"
              "  return gp2.apply(this,arguments);};}"
              "var td=HTMLCanvasElement.prototype.toDataURL;"
              "HTMLCanvasElement.prototype.toDataURL=function(){"
              " return 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';};"
              "var gid=CanvasRenderingContext2D.prototype.getImageData;"
              "CanvasRenderingContext2D.prototype.getImageData=function(x,y,w,h){"
              " var data=gid.apply(this,arguments);"
              " for(var i=0;i<data.data.length;i+=4){data.data[i]=(data.data[i]+1)%256;}"
              " return data;};"
              "}catch(e){}})();";
    }
    return js;
}

static void DCPInjectJS(id configuration) {
    if (!configuration) return;
    id ucc = ((id (*)(id, SEL))objc_msgSend)(configuration, sel_registerName("userContentController"));
    if (!ucc) return;
    Class scriptCls = objc_getClass("WKUserScript");
    if (!scriptCls) return;

    NSString *js = DCPStr(@"js");
    if (js.length == 0) js = DCPDefaultJS();

    id script = ((id (*)(id, SEL))objc_msgSend)((id)scriptCls, sel_registerName("alloc"));
    script = ((id (*)(id, SEL, id, long, BOOL))objc_msgSend)(script,
                                                             sel_registerName("initWithSource:injectionTime:forMainFrameOnly:"),
                                                             js, (long)0, (BOOL)YES);
    if (!script) return;
    ((void (*)(id, SEL, id))objc_msgSend)(ucc, sel_registerName("addUserScript:"), script);
}

static id hk_webview_init(id self, SEL _cmd, CGRect frame, id configuration) {
    id view = orig_webview_init
        ? ((id (*)(id, SEL, CGRect, id))orig_webview_init)(self, _cmd, frame, configuration)
        : nil;
    if (view && DCPEnabled()) DCPInjectJS(configuration);
    return view;
}

// ─────────────────────────────────────────────────────────────
//  C HOOKS: MobileGestalt / IOKit
// ─────────────────────────────────────────────────────────────
typedef CFTypeRef (*DCPMGCopyAnswerFn)(CFStringRef);
static DCPMGCopyAnswerFn orig_MGCopyAnswer = NULL;

static CFTypeRef hk_MGCopyAnswer(CFStringRef key) {
    if (key && DCPEnabled()) {
        NSString *k = (__bridge NSString *)key;
        NSString *v = nil;
        if ([k isEqualToString:@"SerialNumber"])                v = DCPStr(@"serial");
        else if ([k isEqualToString:@"ProductType"])            v = DCPStr(@"model");
        else if ([k isEqualToString:@"ProductVersion"])         v = DCPStr(@"version");
        else if ([k isEqualToString:@"UserAssignedDeviceName"]) v = DCPStr(@"name");
        else if ([k isEqualToString:@"UniqueDeviceID"])         v = DCPStr(@"udid");
        else if ([k isEqualToString:@"MarketingName"])          v = DCPStr(@"name");
        if (v.length) return DCPRetainedString(v);
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(key) : NULL;
}

typedef CFTypeRef (*DCPIORegFn)(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options);
static DCPIORegFn orig_IOReg = NULL;

static CFTypeRef hk_IOReg(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options) {
    if (key && DCPEnabled()) {
        NSString *k = (__bridge NSString *)key;
        if ([k isEqualToString:@"IOPlatformSerialNumber"]) {
            NSString *s = DCPStr(@"serial");
            if (s.length) return DCPRetainedString(s);
        } else if ([k isEqualToString:@"IOPlatformUUID"]) {
            NSString *s = DCPStr(@"idfv");
            if (s.length) return DCPRetainedString(s);
        } else if ([k isEqualToString:@"target-type"]) {
            NSString *s = DCPStr(@"model");
            if (s.length) return DCPRetainedString(s);
        } else if ([k isEqualToString:@"IOPlatformECID"]) {
            NSString *s = DCPStr(@"ecid");
            if (s.length) return CFBridgingRetain(@(strtoull(s.UTF8String, NULL, 10)));
        }
    }
    return orig_IOReg ? orig_IOReg(entry, key, alloc, options) : NULL;
}

// ─────────────────────────────────────────────────────────────
//  NOTIFICATIONS
// ─────────────────────────────────────────────────────────────
static BOOL DCPIsSpringBoard(void) {
    static int cached = -1;
    if (cached < 0) {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        cached = [bid isEqualToString:@"com.apple.springboard"] ? 1 : 0;
    }
    return cached == 1;
}

static void DCPOnConfigChanged(CFNotificationCenterRef center, void *observer,
                               CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    DCPReloadConfig();
}

static void DCPOnRespring(CFNotificationCenterRef center, void *observer,
                          CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    DCPReloadConfig();
    if (DCPIsSpringBoard()) {
        sleep(1);
        exit(0);
    }
}

// ─────────────────────────────────────────────────────────────
//  INSTALL
// ─────────────────────────────────────────────────────────────
static void DCPHookClassMethod(const char *className, const char *selName, IMP imp, IMP *orig) {
    Class cls = objc_getClass(className);
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    if (!class_getInstanceMethod(cls, sel)) return;
    MSHookMessageEx(cls, sel, imp, orig);
}

static void DCPInstallClassHooks(void) {
    @try {
        DCPHookClassMethod("UIDevice", "name",                (IMP)hk_uid_name,           &orig_uid_name);
        DCPHookClassMethod("UIDevice", "systemVersion",       (IMP)hk_uid_systemVersion,  &orig_uid_systemVersion);
        DCPHookClassMethod("UIDevice", "model",               (IMP)hk_uid_model,          &orig_uid_model);
        DCPHookClassMethod("UIDevice", "localizedModel",      (IMP)hk_uid_localizedModel, &orig_uid_localizedModel);
        DCPHookClassMethod("UIDevice", "identifierForVendor", (IMP)hk_uid_idfv,           &orig_uid_idfv);
        DCPHookClassMethod("UIDevice", "batteryLevel",        (IMP)hk_uid_batteryLevel,   &orig_uid_batteryLevel);
        DCPHookClassMethod("UIDevice", "batteryState",        (IMP)hk_uid_batteryState,   &orig_uid_batteryState);

        DCPHookClassMethod("ASIdentifierManager", "advertisingIdentifier", (IMP)hk_advertisingIdentifier, &orig_idfa);

        DCPHookClassMethod("CLLocationManager", "location",              (IMP)hk_loc_location, &orig_loc_location);
        DCPHookClassMethod("CLLocationManager", "startUpdatingLocation", (IMP)hk_loc_start,    &orig_loc_start);

        DCPHookClassMethod("CTCarrier", "carrierName", (IMP)hk_carrier_name, &orig_carrier_name);

        DCPHookClassMethod("WKWebView", "initWithFrame:configuration:", (IMP)hk_webview_init, &orig_webview_init);

        DCPHookClassMethod("NSFileManager", "fileExistsAtPath:",             (IMP)hk_fm_exists,     &orig_fm_exists);
        DCPHookClassMethod("NSFileManager", "fileExistsAtPath:isDirectory:", (IMP)hk_fm_exists_dir, &orig_fm_exists_dir);
    } @catch (NSException *e) {
        (void)e;
    }
}

static void *DCPSafeSymbol(const char *name) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    return sym;
}

static void DCPInstallSymbolHooks(void) {
    @try {
        void *s;
        s = DCPSafeSymbol("stat");
        if (s) MSHookFunction(s, (void *)hk_stat, (void **)&orig_stat);
        s = DCPSafeSymbol("stat$INODE64");
        if (s && s != DCPSafeSymbol("stat")) MSHookFunction(s, (void *)hk_stat_inode64, (void **)&orig_stat_inode64);
        s = DCPSafeSymbol("lstat");
        if (s) MSHookFunction(s, (void *)hk_lstat, (void **)&orig_lstat);
        s = DCPSafeSymbol("lstat$INODE64");
        if (s && s != DCPSafeSymbol("lstat")) MSHookFunction(s, (void *)hk_lstat_inode64, (void **)&orig_lstat_inode64);
        s = DCPSafeSymbol("access");
        if (s) MSHookFunction(s, (void *)hk_access, (void **)&orig_access);
        s = DCPSafeSymbol("fopen");
        if (s) MSHookFunction(s, (void *)hk_fopen, (void **)&orig_fopen);
        s = DCPSafeSymbol("opendir");
        if (s) MSHookFunction(s, (void *)hk_opendir, (void **)&orig_opendir);
        s = DCPSafeSymbol("dlopen");
        if (s) MSHookFunction(s, (void *)hk_dlopen, (void **)&orig_dlopen);
        s = DCPSafeSymbol("getenv");
        if (s) MSHookFunction(s, (void *)hk_getenv, (void **)&orig_getenv);
        s = DCPSafeSymbol("_dyld_get_image_name");
        if (s) MSHookFunction(s, (void *)hk_dyld_image_name, (void **)&orig_dyld_image_name);
        s = DCPSafeSymbol("sysctl");
        if (s) MSHookFunction(s, (void *)hk_sysctl, (void **)&orig_sysctl);
        s = DCPSafeSymbol("csops");
        if (s) MSHookFunction(s, (void *)hk_csops, (void **)&orig_csops);
        s = DCPSafeSymbol("sysctlbyname");
        if (s) MSHookFunction(s, (void *)hk_sysctlbyname, (void **)&orig_sysctlbyname);
        s = DCPSafeSymbol("uname");
        if (s) MSHookFunction(s, (void *)hk_uname, (void **)&orig_uname);

        void *mg = DCPSafeSymbol("MGCopyAnswer");
        if (!mg) {
            void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
            if (!h) h = dlopen("/System/Library/PrivateFrameworks/MobileGestalt.framework/MobileGestalt", RTLD_LAZY);
            if (h) mg = dlsym(h, "MGCopyAnswer");
        }
        if (mg) MSHookFunction(mg, (void *)hk_MGCopyAnswer, (void **)&orig_MGCopyAnswer);

        void *iokit = DCPSafeSymbol("IORegistryEntryCreateCFProperty");
        if (!iokit) {
            void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
            if (h) iokit = dlsym(h, "IORegistryEntryCreateCFProperty");
        }
        if (iokit) MSHookFunction(iokit, (void *)hk_IOReg, (void **)&orig_IOReg);
    } @catch (NSException *e) {
        (void)e;
    }
}

__attribute__((constructor))
static void DCPInit(void) {
    @autoreleasepool {
        DCPReloadConfig();

        CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(center, NULL, DCPOnConfigChanged,
                                        DCP_NOTIFY_CONFIG, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(center, NULL, DCPOnRespring,
                                        DCP_NOTIFY_RESP, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        DCPInstallClassHooks();
        DCPInstallSymbolHooks();
    }
}
