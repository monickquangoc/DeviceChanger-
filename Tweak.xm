// Tweak.xm - DeviceChanger Pro 7.2
// Filter: Shopee, Bee, Settings + lockdownd/usbmuxd (for AIDA64 over USB).
//
// Settings: ONLY MGCopyAnswer (no file/stat/sysctl hooks -> no crash).
// Daemons (lockdownd, usbmuxd): MGCopyAnswer + IOKit + sysctl only.
// Shopee/Bee: full spoof + JB hiding + WebView + in-process wipe/keychain.

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <stdio.h>
#import <string.h>
#import <stdlib.h>
#import <unistd.h>
#import <errno.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/stat.h>
#import <sys/sysctl.h>

#define DCP_DOMAIN CFSTR("com.outcome.devicechangerpro")
#define DCP_NOTIFY_RESP CFSTR("com.outcome.devicechanger.respring")
#define DCP_NOTIFY_WIPE CFSTR("com.outcome.devicechanger.wipe")
#define DCP_BUILD "19H370"

extern "C" void MSHookFunction(void *symbol, void *replace, void **result);
extern "C" void MSHookMessageEx(Class cls, SEL sel, IMP imp, IMP *result);
extern char **environ;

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
                      @"btmac", @"wifimac", @"KeychainWipe"];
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
//  PATH HIDING (Shopee/Bee only)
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

static int (*orig_stat)(const char *, struct stat *);
static int (*orig_stat64)(const char *, struct stat *);
static int (*orig_lstat)(const char *, struct stat *);
static int (*orig_lstat64)(const char *, struct stat *);
static int (*orig_access)(const char *, int);
static FILE *(*orig_fopen)(const char *, const char *);

static int hk_stat(const char *path, struct stat *buf) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_stat ? orig_stat(path, buf) : -1;
}

static int hk_stat64(const char *path, struct stat *buf) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_stat64 ? orig_stat64(path, buf) : -1;
}

static int hk_lstat(const char *path, struct stat *buf) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_lstat ? orig_lstat(path, buf) : -1;
}

static int hk_lstat64(const char *path, struct stat *buf) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_lstat64 ? orig_lstat64(path, buf) : -1;
}

static int hk_access(const char *path, int mode) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return -1; }
    }
    return orig_access ? orig_access(path, mode) : -1;
}

static FILE *hk_fopen(const char *path, const char *mode) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath(path);
        gInPathHook = NO;
        if (hide) { errno = ENOENT; return NULL; }
    }
    return orig_fopen ? orig_fopen(path, mode) : NULL;
}

// ---------------------------------------------
//  sysctl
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
            if (([k isEqualToString:@"hw.ncpu"] || [k isEqualToString:@"hw.logicalcpu"] ||
                 [k isEqualToString:@"hw.logicalcpu_max"] || [k isEqualToString:@"hw.physicalcpu"] ||
                 [k isEqualToString:@"hw.physicalcpu_max"] || [k isEqualToString:@"hw.activecpu"]) && DCPHas(@"ncpu")) {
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
            if ([k isEqualToString:@"SerialNumber"])                v = DCPStr(@"serial");
            else if ([k isEqualToString:@"ProductType"])            v = DCPStr(@"model");
            else if ([k isEqualToString:@"ProductVersion"])         v = DCPStr(@"version");
            else if ([k isEqualToString:@"UniqueDeviceID"])         v = DCPStr(@"udid");
            else if ([k isEqualToString:@"UserAssignedDeviceName"]) v = DCPStr(@"name");
            else if ([k isEqualToString:@"ProductName"])            v = DCPStr(@"productname");
            else if ([k isEqualToString:@"BluetoothAddress"])       v = DCPStr(@"btmac");
            else if ([k isEqualToString:@"WiFiAddress"])            v = DCPStr(@"wifimac");
            if (v.length) return DCPRetainString(v);
        }
    } @catch (NSException *e) { (void)e; }
    return orig_MG ? orig_MG(key) : NULL;
}


typedef CFStringRef (*MGGetString_t)(CFStringRef);
static MGGetString_t orig_MGGetString = NULL;

static CFStringRef hk_MGGetString(CFStringRef key) {
    @try {
        if (key && DCPEnabled()) {
            NSString *k = (__bridge NSString *)key;
            NSString *v = nil;
            if ([k isEqualToString:@"SerialNumber"])                v = DCPStr(@"serial");
            else if ([k isEqualToString:@"ProductType"])            v = DCPStr(@"model");
            else if ([k isEqualToString:@"ProductVersion"])         v = DCPStr(@"version");
            else if ([k isEqualToString:@"UserAssignedDeviceName"]) v = DCPStr(@"name");
            if (v.length) return (CFStringRef)DCPRetainString(v);
        }
    } @catch (NSException *e) { (void)e; }
    return orig_MGGetString ? orig_MGGetString(key) : NULL;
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

// ---------------------------------------------
//  ObjC hooks
// ---------------------------------------------
static IMP orig_uid_name, orig_uid_model, orig_uid_sysver, orig_uid_idfv,
           orig_uid_batt, orig_uid_battstate;
static IMP orig_idfa, orig_loc_location, orig_carrier_name, orig_webview_init;
static IMP orig_fm_exists, orig_fm_exists_dir;

static NSString *hk_uid_name(id self, SEL _cmd) {
    NSString *v = (DCPEnabled() ? DCPStr(@"name") : nil);
    if (v.length) return v;
    return orig_uid_name ? ((NSString *(*)(id, SEL))orig_uid_name)(self, _cmd) : nil;
}

static NSString *hk_uid_model(id self, SEL _cmd) {
    NSString *v = (DCPEnabled() ? DCPStr(@"model") : nil);
    if (v.length) return v;
    return orig_uid_model ? ((NSString *(*)(id, SEL))orig_uid_model)(self, _cmd) : nil;
}

static NSString *hk_uid_sysver(id self, SEL _cmd) {
    NSString *v = (DCPEnabled() ? DCPStr(@"version") : nil);
    if (v.length) return v;
    return orig_uid_sysver ? ((NSString *(*)(id, SEL))orig_uid_sysver)(self, _cmd) : nil;
}

static id hk_uid_idfv(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *s = DCPStr(@"idfv");
        if (s.length) {
            NSUUID *u = [[NSUUID alloc] initWithUUIDString:s];
            if (u) return u;
        }
    }
    return orig_uid_idfv ? ((id (*)(id, SEL))orig_uid_idfv)(self, _cmd) : nil;
}

static float hk_uid_batt(id self, SEL _cmd) {
    if (DCPEnabled() && DCPHas(@"battery")) return (float)DCPDouble(@"battery", -1.0);
    return orig_uid_batt ? ((float (*)(id, SEL))orig_uid_batt)(self, _cmd) : -1.0f;
}

static long hk_uid_battstate(id self, SEL _cmd) {
    if (DCPEnabled() && DCPHas(@"batteryState")) return (long)[(NSNumber *)gCfg[@"batteryState"] integerValue];
    return orig_uid_battstate ? ((long (*)(id, SEL))orig_uid_battstate)(self, _cmd) : 0;
}

static id hk_idfa(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *s = DCPStr(@"idfa");
        if (s.length) {
            NSUUID *u = [[NSUUID alloc] initWithUUIDString:s];
            if (u) return u;
        }
    }
    return orig_idfa ? ((id (*)(id, SEL))orig_idfa)(self, _cmd) : nil;
}

static id hk_loc_location(id self, SEL _cmd) {
    if (DCPEnabled() && DCPHas(@"lat") && DCPHas(@"lon")) {
        Class cls = objc_getClass("CLLocation");
        if (cls) {
            id allocd = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc"));
            id loc = ((id (*)(id, SEL, double, double))objc_msgSend)(allocd,
                                                                     sel_registerName("initWithLatitude:longitude:"),
                                                                     DCPDouble(@"lat", 0.0),
                                                                     DCPDouble(@"lon", 0.0));
            if (loc) return loc;
        }
    }
    return orig_loc_location ? ((id (*)(id, SEL))orig_loc_location)(self, _cmd) : nil;
}

static NSString *hk_carrier_name(id self, SEL _cmd) {
    NSString *v = (DCPEnabled() ? DCPStr(@"carrier") : nil);
    if (v.length) return v;
    return orig_carrier_name ? ((NSString *(*)(id, SEL))orig_carrier_name)(self, _cmd) : nil;
}

static BOOL hk_fm_exists(id self, SEL _cmd, NSString *path) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath([path UTF8String]);
        gInPathHook = NO;
        if (hide) return NO;
    }
    return orig_fm_exists ? ((BOOL (*)(id, SEL, id))orig_fm_exists)(self, _cmd, path) : NO;
}

static BOOL hk_fm_exists_dir(id self, SEL _cmd, NSString *path, BOOL *isDir) {
    if (!gInPathHook) {
        gInPathHook = YES;
        BOOL hide = DCPIsJailbreakPath([path UTF8String]);
        gInPathHook = NO;
        if (hide) { if (isDir) *isDir = NO; return NO; }
    }
    return orig_fm_exists_dir ? ((BOOL (*)(id, SEL, id, BOOL *))orig_fm_exists_dir)(self, _cmd, path, isDir) : NO;
}

static id hk_webview_init(id self, SEL _cmd, CGRect frame, id configuration) {
    id view = orig_webview_init
        ? ((id (*)(id, SEL, CGRect, id))orig_webview_init)(self, _cmd, frame, configuration)
        : nil;
    @try {
        if (view && configuration && DCPEnabled()) {
            SEL uccSel = sel_registerName("userContentController");
            id ucc = ((id (*)(id, SEL))objc_msgSend)(configuration, uccSel);
            Class scriptCls = objc_getClass("WKUserScript");
            if (ucc && scriptCls) {
                static const char *js =
                    "(function(){try{"
                    "Object.defineProperty(navigator,'hardwareConcurrency',{get:function(){return 2;}});"
                    "var gp=WebGLRenderingContext.prototype.getParameter;"
                    "WebGLRenderingContext.prototype.getParameter=function(p){"
                    "if(p===37445)return 'Apple Inc.';"
                    "if(p===37446)return 'Apple GPU';"
                    "return gp.apply(this,arguments);};"
                    "HTMLCanvasElement.prototype.toDataURL=function(){"
                    "return 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';};"
                    "}catch(e){}})();";
                id source = [NSString stringWithUTF8String:js];
                id allocd = ((id (*)(id, SEL))objc_msgSend)((id)scriptCls, sel_registerName("alloc"));
                id script = ((id (*)(id, SEL, id, long, BOOL))objc_msgSend)(allocd,
                                                                             sel_registerName("initWithSource:injectionTime:forMainFrameOnly:"),
                                                                             source, (long)0, (BOOL)YES);
                if (script) ((void (*)(id, SEL, id))objc_msgSend)(ucc, sel_registerName("addUserScript:"), script);
            }
        }
    } @catch (NSException *e) { (void)e; }
    return view;
}

// ---------------------------------------------
//  INSTALL
// ---------------------------------------------
static void DCPHookClass(const char *clsName, const char *selName, IMP imp, IMP *orig) {
    Class cls = objc_getClass(clsName);
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    if (!class_getInstanceMethod(cls, sel)) return;
    MSHookMessageEx(cls, sel, imp, orig);
}

static void DCPHookMG(void) {
    void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);

    void *mg = dlsym(RTLD_DEFAULT, "MGCopyAnswer");
    if (!mg && h) mg = dlsym(h, "MGCopyAnswer");
    if (mg) MSHookFunction(mg, (void *)hk_MGCopyAnswer, (void **)&orig_MG);

    void *gs = dlsym(RTLD_DEFAULT, "MGGetStringAnswer");
    if (!gs && h) gs = dlsym(h, "MGGetStringAnswer");
    if (gs) MSHookFunction(gs, (void *)hk_MGGetString, (void **)&orig_MGGetString);
}

static void DCPHookIOKit(void) {
    void *io = dlsym(RTLD_DEFAULT, "IORegistryEntryCreateCFProperty");
    if (!io) {
        void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (h) io = dlsym(h, "IORegistryEntryCreateCFProperty");
    }
    if (io) MSHookFunction(io, (void *)hk_IOReg, (void **)&orig_IOReg);
}

static void DCPHookSysctl(void) {
    void *s;
    s = dlsym(RTLD_DEFAULT, "sysctlbyname");
    if (s) MSHookFunction(s, (void *)hk_sysctlbyname, (void **)&orig_sysctlbyname);
    s = dlsym(RTLD_DEFAULT, "sysctl");
    if (s) MSHookFunction(s, (void *)hk_sysctl, (void **)&orig_sysctl);
}

static void DCPHookPaths(void) {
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
}

static void DCPHookBasic(void) {
    DCPHookClass("UIDevice", "name",                (IMP)hk_uid_name,      &orig_uid_name);
    DCPHookClass("UIDevice", "model",               (IMP)hk_uid_model,     &orig_uid_model);
    DCPHookClass("UIDevice", "systemVersion",       (IMP)hk_uid_sysver,    &orig_uid_sysver);
    DCPHookClass("UIDevice", "identifierForVendor", (IMP)hk_uid_idfv,      &orig_uid_idfv);
    DCPHookClass("UIDevice", "batteryLevel",        (IMP)hk_uid_batt,      &orig_uid_batt);
    DCPHookClass("UIDevice", "batteryState",        (IMP)hk_uid_battstate, &orig_uid_battstate);
    DCPHookClass("ASIdentifierManager", "advertisingIdentifier", (IMP)hk_idfa, &orig_idfa);
    DCPHookClass("CLLocationManager", "location",   (IMP)hk_loc_location,  &orig_loc_location);
    DCPHookClass("CTCarrier", "carrierName",        (IMP)hk_carrier_name,  &orig_carrier_name);
}

static void DCPHookPathy(void) {
    DCPHookClass("NSFileManager", "fileExistsAtPath:", (IMP)hk_fm_exists, &orig_fm_exists);
    DCPHookClass("NSFileManager", "fileExistsAtPath:isDirectory:", (IMP)hk_fm_exists_dir, &orig_fm_exists_dir);
    DCPHookClass("WKWebView", "initWithFrame:configuration:", (IMP)hk_webview_init, &orig_webview_init);
}

// ---------------------------------------------
//  WIPE
// ---------------------------------------------
static void DCPWipeAppInProcess(void) {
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
    } @catch (NSException *e) { (void)e; }
}

static void DCPWipeContainersAsRoot(void) {
    const char *script =
        "for d in /var/mobile/Containers/Data/Application/*/; do "
        "if grep -qE 'com\\.bee\\.ios|com\\.shopee\\.vn' \"$d.com.apple.mobile_container_manager.metadata.plist\" 2>/dev/null; then "
        "rm -rf \"$d/Library/Caches/\"* \"$d/Library/Preferences/\"* \"$d/Documents/\"* \"$d/tmp/\"*; "
        "fi; done";

    const char *sh = "/var/jb/usr/bin/sh";
    if (access(sh, X_OK) != 0) sh = "/bin/sh";

    char *argv[] = { (char *)sh, (char *)"-c", (char *)script, NULL };
    pid_t pid = 0;
    if (posix_spawn(&pid, sh, NULL, NULL, argv, environ) == 0) {
        int status = 0;
        waitpid(pid, &status, 0);
    }
}

// ---------------------------------------------
//  NOTIFICATIONS
// ---------------------------------------------
static void DCPOnRespring(CFNotificationCenterRef c, void *o, CFStringRef n,
                          const void *obj, CFDictionaryRef u) {
    DCPReloadCfg();
}

static void DCPOnWipe(CFNotificationCenterRef c, void *o, CFStringRef n,
                      const void *obj, CFDictionaryRef u) {
    @try {
        DCPReloadCfg();
        NSString *name = [[NSProcessInfo processInfo] processName];
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];

        if ([name isEqualToString:@"lockdownd"] || [name isEqualToString:@"usbmuxd"]) {
            DCPWipeContainersAsRoot();
            return;
        }
        if ([bid isEqualToString:@"com.bee.ios"] || [bid isEqualToString:@"com.shopee.vn"]) {
            DCPWipeAppInProcess();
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

        NSString *name = [[NSProcessInfo processInfo] processName];
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];

        // lockdownd / usbmuxd: for AIDA64 over USB. Symbols only, no ObjC/file hooks.
        if ([name isEqualToString:@"lockdownd"] || [name isEqualToString:@"usbmuxd"]) {
            DCPHookMG();
            DCPHookIOKit();
            DCPHookSysctl();
            return;
        }

        // Settings: MGCopyAnswer only. No file/stat/sysctl hooks -> no crash.
        if ([bid isEqualToString:@"com.apple.Preferences"]) {
            DCPHookMG();
            DCPHookIOKit();
            DCPHookBasic();
            return;
        }

        // Shopee / Bee: full.
        if ([bid isEqualToString:@"com.bee.ios"] || [bid isEqualToString:@"com.shopee.vn"]) {
            DCPHookMG();
            DCPHookIOKit();
            DCPHookSysctl();
            DCPHookPaths();
            DCPHookBasic();
            DCPHookPathy();

            if (gCfg[@"KeychainWipe"]) {
                NSDictionary *kq1 = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword};
                NSDictionary *kq2 = @{(__bridge id)kSecClass: (__bridge id)kSecClassInternetPassword};
                SecItemDelete((__bridge CFDictionaryRef)kq1);
                SecItemDelete((__bridge CFDictionaryRef)kq2);
                CFPreferencesSetAppValue(CFSTR("KeychainWipe"), NULL, DCP_DOMAIN);
                CFPreferencesAppSynchronize(DCP_DOMAIN);
            }
            return;
        }

        // Unknown bundle id (some system apps): fake basic info too.
        if (!bid || bid.length == 0) {
            DCPHookMG();
            DCPHookIOKit();
            DCPHookBasic();
        }
    } @catch (NSException *e) {
        (void)e;
    }
}
