// Tweak.xm - DeviceChanger Pro 7.0 (Anti-Detect)
// Loaded ONLY into: com.bee.ios, com.shopee.vn, com.apple.Preferences
// No system daemons are touched (hard filter in DCPTweak.plist).
//
// Fake device info + hide jailbreak paths from those 3 apps only.
// Anti-recursion guards around every path hook.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <CoreLocation/CoreLocation.h>
#import <AdSupport/AdSupport.h>
#import <CoreTelephony/CTCarrier.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <stdio.h>
#import <string.h>
#import <stdlib.h>
#import <unistd.h>
#import <errno.h>
#import <sys/stat.h>
#import <sys/sysctl.h>

#define DCP_DOMAIN CFSTR("com.outcome.devicechangerpro")
#define DCP_NOTIFY_RESP CFSTR("com.outcome.devicechanger.respring")
#define DCP_NOTIFY_WIPE CFSTR("com.outcome.devicechanger.wipe")
#define DCP_BUILD "19H370"

extern "C" void MSHookFunction(void *symbol, void *replace, void **result);

static NSDictionary *gCfg = nil;
static BOOL gInPathHook = NO;

// ---------------------------------------------
//  CONFIG
// ---------------------------------------------
static NSDictionary *DCPLoadCfg(void) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    CFPreferencesAppSynchronize(DCP_DOMAIN);

    NSArray *keys = @[@"Enabled", @"model", @"name", @"productname", @"version", @"serial",
                      @"udid", @"ecid", @"board", @"ncpu", @"memsize", @"idfv", @"idfa",
                      @"carrier", @"lat", @"lon", @"battery", @"batteryState",
                      @"btmac", @"wifimac", @"EnabledApps", @"PendingWipe"];
    for (NSString *k in keys) {
        CFPropertyListRef v = CFPreferencesCopyValue((__bridge CFStringRef)k,
                                                     DCP_DOMAIN,
                                                     CFSTR("mobile"),
                                                     kCFPreferencesAnyHost);
        if (!v) v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, DCP_DOMAIN);
        if (v) d[k] = CFBridgingRelease(v);
    }
    return d;
}

static void DCPReloadCfg(void) { gCfg = DCPLoadCfg(); }

static BOOL DCPEnabled(void) {
    id v = gCfg[@"Enabled"];
    if (v && [v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return gCfg[@"model"] != nil;
}

static NSString *DCPStr(NSString *key) {
    id v = gCfg[key];
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return nil;
}

static BOOL DCPHas(NSString *key) { return gCfg[key] != nil; }

static double DCPDouble(NSString *key, double fallback) {
    id v = gCfg[key];
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return fallback;
}

static long DCPInt(NSString *key, long fallback) {
    id v = gCfg[key];
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return fallback;
}

static uint64_t DCPU64(NSString *key, uint64_t fallback) {
    id v = gCfg[key];
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v unsignedLongLongValue];
    if ([v isKindOfClass:[NSString class]]) return strtoull([(NSString *)v UTF8String], NULL, 10);
    return fallback;
}

static CFTypeRef DCPRetainString(NSString *s) {
    if (s.length == 0) return NULL;
    return CFBridgingRetain([s copy]);
}

// ---------------------------------------------
//  PATH HIDING
// ---------------------------------------------
static const char *kDCPHidden[] = {
    "/var/jb",
    "/Applications/Cydia.app",
    "/usr/sbin/sshd",
    "/var/lib/dpkg",
    "/var/lib/apt",
    "/var/cache/apt",
    "/etc/apt",
    "/Library/MobileSubstrate",
    ".jbroot",
    "substrate",
    "Substrate",
    "ElleKit",
    "ellekit",
    "TweakInject",
    NULL
};

static BOOL DCPIsJailbreakPath(const char *path) {
    if (!path) return NO;
    for (int i = 0; kDCPHidden[i] != NULL; i++) {
        if (strstr(path, kDCPHidden[i]) != NULL) return YES;
    }
    return NO;
}

static BOOL DCPHideForThisProcess(void) {
    static int cached = -1;
    if (cached < 0) {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        cached = ([bid isEqualToString:@"com.bee.ios"] ||
                  [bid isEqualToString:@"com.shopee.vn"]) ? 1 : 0;
    }
    return cached == 1;
}

// C hooks
static int (*orig_stat)(const char *, struct stat *);
static int (*orig_stat64)(const char *, struct stat *);
static int (*orig_lstat)(const char *, struct stat *);
static int (*orig_lstat64)(const char *, struct stat *);
static int (*orig_access)(const char *, int);
static FILE *(*orig_fopen)(const char *, const char *);

static int hk_stat(const char *path, struct stat *buf) {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_stat ? orig_stat(path, buf) : -1;
}

static int hk_stat64(const char *path, struct stat *buf) {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_stat64 ? orig_stat64(path, buf) : -1;
}

static int hk_lstat(const char *path, struct stat *buf) {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_lstat ? orig_lstat(path, buf) : -1;
}

static int hk_lstat64(const char *path, struct stat *buf) {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_lstat64 ? orig_lstat64(path, buf) : -1;
}

static int hk_access(const char *path, int mode) {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_access ? orig_access(path, mode) : -1;
}

static FILE *hk_fopen(const char *path, const char *mode) {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return NULL; }
    }
    return orig_fopen ? orig_fopen(path, mode) : NULL;
}

// ---------------------------------------------
//  SYSCtl HOOKS
// ---------------------------------------------
typedef int (*sysctlbyname_t)(const char *, void *, size_t *, void *, size_t);
static sysctlbyname_t orig_sysctlbyname = NULL;

typedef int (*sysctl_t)(int *, unsigned int, void *, size_t *, void *, size_t);
static sysctl_t orig_sysctl = NULL;

static int DCPWriteStr(const char *v, void *oldp, size_t *oldlenp) {
    if (!v) return -1;
    size_t need = strlen(v) + 1;
    if (!oldp) { if (oldlenp) *oldlenp = need; return 0; }
    if (!oldlenp) return -1;
    size_t cap = *oldlenp;
    size_t n = need < cap ? need : cap;
    memcpy(oldp, v, n);
    ((char *)oldp)[n - 1] = 0;
    *oldlenp = n;
    return 0;
}

static int DCPWriteI(int v, void *oldp, size_t *oldlenp) {
    if (!oldp) { if (oldlenp) *oldlenp = sizeof(int); return 0; }
    if (!oldlenp || *oldlenp < sizeof(int)) return -1;
    memcpy(oldp, &v, sizeof(int));
    *oldlenp = sizeof(int);
    return 0;
}

static int DCPWriteU64(uint64_t v, void *oldp, size_t *oldlenp) {
    if (!oldp) { if (oldlenp) *oldlenp = sizeof(uint64_t); return 0; }
    if (!oldlenp || *oldlenp < sizeof(uint64_t)) return -1;
    memcpy(oldp, &v, sizeof(uint64_t));
    *oldlenp = sizeof(uint64_t);
    return 0;
}

static int hk_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    @try {
        if (name && DCPEnabled()) {
            NSString *k = [NSString stringWithUTF8String:name];
            NSString *model = DCPStr(@"model");
            NSString *board = DCPStr(@"board");

            if ([k isEqualToString:@"hw.machine"] && model.length) return DCPWriteStr(model.UTF8String, oldp, oldlenp);
            if ([k isEqualToString:@"hw.model"] && board.length) return DCPWriteStr(board.UTF8String, oldp, oldlenp);
            if ([k isEqualToString:@"hw.cputype"]) return DCPWriteI(16777228, oldp, oldlenp);
            if ([k isEqualToString:@"hw.cpusubtype"]) return DCPWriteI(0, oldp, oldlenp);
            if ([k isEqualToString:@"kern.osversion"]) return DCPWriteStr(DCP_BUILD, oldp, oldlenp);
            if (([k isEqualToString:@"hw.ncpu"] ||
                 [k isEqualToString:@"hw.logicalcpu"] ||
                 [k isEqualToString:@"hw.logicalcpu_max"] ||
                 [k isEqualToString:@"hw.physicalcpu"] ||
                 [k isEqualToString:@"hw.physicalcpu_max"] ||
                 [k isEqualToString:@"hw.activecpu"]) && DCPHas(@"ncpu")) {
                return DCPWriteI((int)DCPInt(@"ncpu", 2), oldp, oldlenp);
            }
            if ([k isEqualToString:@"hw.memsize"] && DCPHas(@"memsize")) {
                return DCPWriteU64(DCPU64(@"memsize", 0), oldp, oldlenp);
            }
        }
    } @catch (NSException *e) { (void)e; }
    return orig_sysctlbyname ? orig_sysctlbyname(name, oldp, oldlenp, newp, newlen) : -1;
}

static int hk_sysctl(int *name, unsigned int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    @try {
        if (name && namelen >= 2 && name[0] == CTL_KERN && name[1] == KERN_OSVERSION && DCPEnabled()) {
            return DCPWriteStr(DCP_BUILD, oldp, oldlenp);
        }
    } @catch (NSException *e) { (void)e; }
    return orig_sysctl ? orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen) : -1;
}

// ---------------------------------------------
//  MobileGestalt / IOKit
// ---------------------------------------------
typedef CFTypeRef (*MG_t)(CFStringRef);
static MG_t orig_MG = NULL;

typedef CFTypeRef (*IOReg_t)(uint32_t, CFStringRef, CFAllocatorRef, uint32_t);
static IOReg_t orig_IOReg = NULL;

static CFTypeRef hk_MGCopyAnswer(CFStringRef key) {
    @try {
        if (key && DCPEnabled()) {
            NSString *k = (__bridge NSString *)key;
            NSString *v = nil;
            if ([k isEqualToString:@"SerialNumber"])            v = DCPStr(@"serial");
            else if ([k isEqualToString:@"ProductType"])        v = DCPStr(@"model");
            else if ([k isEqualToString:@"ProductVersion"])     v = DCPStr(@"version");
            else if ([k isEqualToString:@"UniqueDeviceID"])     v = DCPStr(@"udid");
            else if ([k isEqualToString:@"UserAssignedDeviceName"]) v = DCPStr(@"name");
            else if ([k isEqualToString:@"ProductName"])        v = DCPStr(@"productname");
            else if ([k isEqualToString:@"BluetoothAddress"])   v = DCPStr(@"btmac");
            else if ([k isEqualToString:@"WiFiAddress"])        v = DCPStr(@"wifimac");
            if (v.length) return DCPRetainString(v);
        }
    } @catch (NSException *e) { (void)e; }
    return orig_MG ? orig_MG(key) : NULL;
}

static CFTypeRef hk_IOReg(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options) {
    @try {
        if (key && DCPEnabled()) {
            NSString *k = (__bridge NSString *)key;
            if ([k isEqualToString:@"IOPlatformSerialNumber"]) {
                NSString *s = DCPStr(@"serial");
                if (s.length) return DCPRetainString(s);
            } else if ([k isEqualToString:@"IOPlatformUUID"]) {
                NSString *s = DCPStr(@"idfv");
                if (s.length) return DCPRetainString(s);
            } else if ([k isEqualToString:@"target-type"]) {
                NSString *s = DCPStr(@"model");
                if (s.length) return DCPRetainString(s);
            } else if ([k isEqualToString:@"IOPlatformECID"]) {
                NSString *s = DCPStr(@"ecid");
                if (s.length) return CFBridgingRetain(@(strtoull(s.UTF8String, NULL, 10)));
            }
        }
    } @catch (NSException *e) { (void)e; }
    return orig_IOReg ? orig_IOReg(entry, key, alloc, options) : NULL;
}

static void DCPInstallCHooks(void) {
    @try {
        void *s;
        s = dlsym(RTLD_DEFAULT, "stat");
        if (s) MSHookFunction(s, (void *)hk_stat, (void **)&orig_stat);
        s = dlsym(RTLD_DEFAULT, "stat$INODE64");
        if (s) MSHookFunction(s, (void *)hk_stat64, (void **)&orig_stat64);
        s = dlsym(RTLD_DEFAULT, "lstat");
        if (s) MSHookFunction(s, (void *)hk_lstat, (void **)&orig_lstat);
        s = dlsym(RTLD_DEFAULT, "lstat$INODE64");
        if (s) MSHookFunction(s, (void *)hk_lstat64, (void **)&orig_lstat64);
        s = dlsym(RTLD_DEFAULT, "access");
        if (s) MSHookFunction(s, (void *)hk_access, (void **)&orig_access);
        s = dlsym(RTLD_DEFAULT, "fopen");
        if (s) MSHookFunction(s, (void *)hk_fopen, (void **)&orig_fopen);
        s = dlsym(RTLD_DEFAULT, "sysctlbyname");
        if (s) MSHookFunction(s, (void *)hk_sysctlbyname, (void **)&orig_sysctlbyname);
        s = dlsym(RTLD_DEFAULT, "sysctl");
        if (s) MSHookFunction(s, (void *)hk_sysctl, (void **)&orig_sysctl);

        void *mg = dlsym(RTLD_DEFAULT, "MGCopyAnswer");
        if (!mg) {
            void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
            if (h) mg = dlsym(h, "MGCopyAnswer");
        }
        if (mg) MSHookFunction(mg, (void *)hk_MGCopyAnswer, (void **)&orig_MG);

        void *io = dlsym(RTLD_DEFAULT, "IORegistryEntryCreateCFProperty");
        if (!io) {
            void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
            if (h) io = dlsym(h, "IORegistryEntryCreateCFProperty");
        }
        if (io) MSHookFunction(io, (void *)hk_IOReg, (void **)&orig_IOReg);
    } @catch (NSException *e) { (void)e; }
}

// ---------------------------------------------
//  WIPE (in-process, has own sandbox + keychain access)
// ---------------------------------------------
static void DCPWipeOwnData(void) {
    @try {
        NSString *home = NSHomeDirectory();
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *subs = @[@"Library/Caches", @"Library/Preferences", @"Library/WebKit",
                          @"Library/HTTPStorages", @"Library/Cookies",
                          @"Library/Saved Application State", @"Documents", @"tmp"];
        for (NSString *sub in subs) {
            NSString *dir = [home stringByAppendingPathComponent:sub];
            NSArray *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
            for (NSString *item in items) {
                [fm removeItemAtPath:[dir stringByAppendingPathComponent:item] error:NULL];
            }
        }

        NSDictionary *q1 = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword};
        NSDictionary *q2 = @{(__bridge id)kSecClass: (__bridge id)kSecClassInternetPassword};
        SecItemDelete((__bridge CFDictionaryRef)q1);
        SecItemDelete((__bridge CFDictionaryRef)q2);

        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        NSArray *pending = gCfg[@"PendingWipe"];
        if ([pending isKindOfClass:[NSArray class]]) {
            NSMutableArray *rest = [NSMutableArray arrayWithArray:pending];
            [rest removeObject:bid];
            CFPreferencesSetAppValue(CFSTR("PendingWipe"),
                                     (__bridge CFPropertyListRef)rest,
                                     DCP_DOMAIN);
            CFPreferencesAppSynchronize(DCP_DOMAIN);
        }
    } @catch (NSException *e) { (void)e; }
}

// ---------------------------------------------
//  UIDevice / ASIdentifierManager / CLLocationManager / CTCarrier
// ---------------------------------------------
%hook UIDevice
- (NSString *)name {
    @try { NSString *v = DCPStr(@"name"); if (v.length) return v; } @catch (NSException *e) { (void)e; }
    return %orig;
}
- (NSString *)model {
    @try { NSString *v = DCPStr(@"model"); if (v.length) return v; } @catch (NSException *e) { (void)e; }
    return %orig;
}
- (NSString *)systemVersion {
    @try { NSString *v = DCPStr(@"version"); if (v.length) return v; } @catch (NSException *e) { (void)e; }
    return %orig;
}
- (NSUUID *)identifierForVendor {
    @try {
        NSString *s = DCPStr(@"idfv");
        if (s.length) { NSUUID *u = [[NSUUID alloc] initWithUUIDString:s]; if (u) return u; }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}
- (float)batteryLevel {
    @try { if (DCPHas(@"battery")) return (float)DCPDouble(@"battery", -1.0); } @catch (NSException *e) { (void)e; }
    return %orig;
}
- (UIDeviceBatteryState)batteryState {
    @try { if (DCPHas(@"batteryState")) return (UIDeviceBatteryState)[(NSNumber *)gCfg[@"batteryState"] integerValue]; } @catch (NSException *e) { (void)e; }
    return %orig;
}
%end

%hook ASIdentifierManager
- (NSUUID *)advertisingIdentifier {
    @try {
        NSString *s = DCPStr(@"idfa");
        if (s.length) { NSUUID *u = [[NSUUID alloc] initWithUUIDString:s]; if (u) return u; }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}
%end

%hook CLLocationManager
- (CLLocation *)location {
    @try {
        if (DCPHas(@"lat") && DCPHas(@"lon")) {
            CLLocation *loc = [[CLLocation alloc] initWithLatitude:[(NSNumber *)gCfg[@"lat"] doubleValue]
                                                        longitude:[(NSNumber *)gCfg[@"lon"] doubleValue]];
            if (loc) return loc;
        }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}
%end

%hook CTCarrier
- (NSString *)carrierName {
    @try { NSString *v = DCPStr(@"carrier"); if (v.length) return v; } @catch (NSException *e) { (void)e; }
    return %orig;
}
%end

// ---------------------------------------------
//  NSFileManager
// ---------------------------------------------
%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath([path UTF8String]);
        gInPathHook = NO;
        if (hide) return NO;
    }
    return %orig;
}
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDir {
    if (!gInPathHook && DCPHideForThisProcess()) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath([path UTF8String]);
        gInPathHook = NO;
        if (hide) { if (isDir) *isDir = NO; return NO; }
    }
    return %orig;
}
%end

// ---------------------------------------------
//  WKWebView JS
// ---------------------------------------------
static NSString *DCPScript(void) {
    return @"(function(){try{"
            "var d=Object.defineProperty;"
            "d(navigator,'hardwareConcurrency',{get:function(){return 2;}});"
            "d(navigator,'platform',{get:function(){return 'iPhone';}});"
            "var gp=WebGLRenderingContext.prototype.getParameter;"
            "WebGLRenderingContext.prototype.getParameter=function(p){"
            " if(p===37445) return 'Apple Inc.';"
            " if(p===37446) return 'Apple GPU';"
            " return gp.apply(this,arguments);};"
            "var td=HTMLCanvasElement.prototype.toDataURL;"
            "HTMLCanvasElement.prototype.toDataURL=function(){"
            " return 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';};"
            "var gi=CanvasRenderingContext2D.prototype.getImageData;"
            "CanvasRenderingContext2D.prototype.getImageData=function(x,y,w,h){"
            " var data=gi.apply(this,arguments);"
            " for(var i=0;i<data.data.length;i+=4){data.data[i]=(data.data[i]+1)%256;}"
            " return data;};"
            "}catch(e){}})();";
}

%hook WKWebView
- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    WKWebView *v = %orig;
    @try {
        if (configuration && DCPEnabled()) {
            WKUserContentController *ucc = configuration.userContentController;
            if (ucc) {
                WKUserScript *script = [[WKUserScript alloc] initWithSource:DCPScript()
                                                               injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                            forMainFrameOnly:YES];
                [ucc addUserScript:script];
            }
        }
    } @catch (NSException *e) { (void)e; }
    return v;
}
%end

// ---------------------------------------------
//  NOTIFICATIONS
// ---------------------------------------------
static void DCPOnRespring(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    DCPReloadCfg();
    @try {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if ([bid isEqualToString:@"com.apple.Preferences"]) exit(0);
    } @catch (NSException *e) { (void)e; }
}

static void DCPOnWipe(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    @try {
        DCPReloadCfg();
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if ([bid isEqualToString:@"com.bee.ios"] || [bid isEqualToString:@"com.shopee.vn"]) {
            DCPWipeOwnData();
            sleep(1);
            exit(0);
        }
    } @catch (NSException *e) { (void)e; }
}

static void DCPCheckPendingWipe(void) {
    @try {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        NSArray *pending = gCfg[@"PendingWipe"];
        if ([pending isKindOfClass:[NSArray class]] && [pending containsObject:bid]) {
            DCPWipeOwnData();
            sleep(1);
            exit(0);
        }
    } @catch (NSException *e) { (void)e; }
}

// ---------------------------------------------
//  ENTRY
// ---------------------------------------------
%ctor {
    @try {
        DCPReloadCfg();

        CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(center, NULL, DCPOnRespring, DCP_NOTIFY_RESP, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(center, NULL, DCPOnWipe, DCP_NOTIFY_WIPE, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);

        DCPInstallCHooks();
    } @catch (NSException *e) { (void)e; }

    DCPCheckPendingWipe();
}
