// Tweak.xm — DeviceChanger Pro 4.0 (PER-APP spoofing)
//
// Nguyên tắc an toàn:
//   1. Constructor chạy trong MỌI process (vì plist không filter).
//   2. Lấy bundleIdentifier hiện tại.
//   3. Nếu bundle id rỗng / bắt đầu com.apple. / KHÔNG nằm trong EnabledApps
//      => return ngay, KHÔNG cài hook gì cả.
//   4. Chỉ khi app được chọn mới hook: UIDevice, ASIdentifierManager,
//      CLLocationManager, CTCarrier, MGCopyAnswer, IOKit, sysctlbyname.
//
// KHÔNG có hook stat/fopen/access/opendir/dlopen/getenv/sysctl/csops/_dyld_*.
// KHÔNG có anti-jailbreak gì trong file này => không thể làm văng app khác.

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <string.h>
#import <stdlib.h>
#import <unistd.h>

#ifdef __cplusplus
extern "C" {
#endif
extern void MSHookFunction(void *symbol, void *replace, void **result);
extern void MSHookMessageEx(Class cls, SEL sel, IMP imp, IMP *result);
#ifdef __cplusplus
}
#endif

#define DCP_DOMAIN      CFSTR("com.outcome.devicechangerpro")
#define DCP_NOTIFY_RESP CFSTR("com.outcome.devicechanger.respring")

// ─────────────────────────────────────────────────────────────
//  CONFIG
// ─────────────────────────────────────────────────────────────
static NSDictionary *gConfig = nil;
static BOOL gLoading = NO;

static NSArray *DCPReadEnabledApps(void) {
    CFPropertyListRef v = CFPreferencesCopyValue(CFSTR("EnabledApps"),
                                                 DCP_DOMAIN,
                                                 CFSTR("mobile"),
                                                 kCFPreferencesAnyHost);
    if (!v) v = CFPreferencesCopyAppValue(CFSTR("EnabledApps"), DCP_DOMAIN);
    if (!v) return @[];
    id obj = CFBridgingRelease(v);
    return [obj isKindOfClass:[NSArray class]] ? (NSArray *)obj : @[];
}

static NSDictionary *DCPLoadConfig(void) {
    if (gLoading) return @{};
    gLoading = YES;

    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    @try {
        CFPreferencesAppSynchronize(DCP_DOMAIN);
        NSArray *keys = @[@"Enabled", @"model", @"name", @"board", @"ncpu", @"memsize",
                          @"version", @"serial", @"udid", @"ecid", @"idfv", @"idfa",
                          @"carrier", @"lat", @"lon", @"battery", @"batteryState"];
        for (NSString *key in keys) {
            CFPropertyListRef v = CFPreferencesCopyValue((__bridge CFStringRef)key,
                                                         DCP_DOMAIN,
                                                         CFSTR("mobile"),
                                                         kCFPreferencesAnyHost);
            if (!v) v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, DCP_DOMAIN);
            if (v) out[key] = CFBridgingRelease(v);
        }
    } @catch (NSException *e) {
        (void)e;
    } @finally {
        gLoading = NO;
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
    id v = DCPConfig()[@"Enabled"];
    if (v && [v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return DCPConfig()[@"model"] != nil;
}

static NSString *DCPStr(NSString *key) {
    id v = DCPConfig()[key];
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return nil;
}

static BOOL DCPHas(NSString *key) {
    return DCPConfig()[key] != nil;
}

static double DCPDouble(NSString *key, double fallback) {
    id v = DCPConfig()[key];
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return fallback;
}

static long DCPInt(NSString *key, long fallback) {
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

static CFTypeRef DCPRetainString(NSString *s) {
    if (s.length == 0) return NULL;
    return CFBridgingRetain([s copy]);
}

// ─────────────────────────────────────────────────────────────
//  HOOK: UIDevice
// ─────────────────────────────────────────────────────────────
static IMP orig_uid_name = NULL;
static IMP orig_uid_systemVersion = NULL;
static IMP orig_uid_model = NULL;
static IMP orig_uid_localizedModel = NULL;
static IMP orig_uid_idfv = NULL;
static IMP orig_uid_batteryLevel = NULL;
static IMP orig_uid_batteryState = NULL;

static NSString *hk_uid_name(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *v = DCPStr(@"name");
            if (v.length) return v;
        }
    } @catch (NSException *e) { (void)e; }
    return orig_uid_name ? ((NSString *(*)(id, SEL))orig_uid_name)(self, _cmd) : nil;
}

static NSString *hk_uid_systemVersion(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *v = DCPStr(@"version");
            if (v.length) return v;
        }
    } @catch (NSException *e) { (void)e; }
    return orig_uid_systemVersion ? ((NSString *(*)(id, SEL))orig_uid_systemVersion)(self, _cmd) : nil;
}

static NSString *hk_uid_model(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *v = DCPStr(@"model");
            if (v.length) return v;
        }
    } @catch (NSException *e) { (void)e; }
    return orig_uid_model ? ((NSString *(*)(id, SEL))orig_uid_model)(self, _cmd) : nil;
}

static NSString *hk_uid_localizedModel(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *v = DCPStr(@"name");
            if (v.length) return v;
        }
    } @catch (NSException *e) { (void)e; }
    return orig_uid_localizedModel ? ((NSString *(*)(id, SEL))orig_uid_localizedModel)(self, _cmd) : nil;
}

static id hk_uid_idfv(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *s = DCPStr(@"idfv");
            if (s.length) {
                NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
                if (uuid) return uuid;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return orig_uid_idfv ? ((id (*)(id, SEL))orig_uid_idfv)(self, _cmd) : nil;
}

static float hk_uid_batteryLevel(id self, SEL _cmd) {
    @try {
        if (DCPEnabled() && DCPHas(@"battery")) return (float)DCPDouble(@"battery", -1.0);
    } @catch (NSException *e) { (void)e; }
    return orig_uid_batteryLevel ? ((float (*)(id, SEL))orig_uid_batteryLevel)(self, _cmd) : -1.0f;
}

static long hk_uid_batteryState(id self, SEL _cmd) {
    @try {
        if (DCPEnabled() && DCPHas(@"batteryState")) return DCPInt(@"batteryState", 1);
    } @catch (NSException *e) { (void)e; }
    return orig_uid_batteryState ? ((long (*)(id, SEL))orig_uid_batteryState)(self, _cmd) : 0;
}

// ─────────────────────────────────────────────────────────────
//  HOOK: ASIdentifierManager
// ─────────────────────────────────────────────────────────────
static IMP orig_idfa = NULL;

static id hk_advertisingIdentifier(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *s = DCPStr(@"idfa");
            if (s.length) {
                NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
                if (uuid) return uuid;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return orig_idfa ? ((id (*)(id, SEL))orig_idfa)(self, _cmd) : nil;
}

// ─────────────────────────────────────────────────────────────
//  HOOK: CLLocationManager
// ─────────────────────────────────────────────────────────────
static IMP orig_loc_location = NULL;
static IMP orig_loc_start = NULL;

static id DCPMakeLocation(void) {
    if (!DCPHas(@"lat") || !DCPHas(@"lon")) return nil;
    Class cls = objc_getClass("CLLocation");
    if (!cls) return nil;
    id allocd = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc"));
    return ((id (*)(id, SEL, double, double))objc_msgSend)(allocd,
                                                           sel_registerName("initWithLatitude:longitude:"),
                                                           DCPDouble(@"lat", 0.0),
                                                           DCPDouble(@"lon", 0.0));
}

static id hk_loc_location(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            id loc = DCPMakeLocation();
            if (loc) return loc;
        }
    } @catch (NSException *e) { (void)e; }
    return orig_loc_location ? ((id (*)(id, SEL))orig_loc_location)(self, _cmd) : nil;
}

static void hk_loc_start(id self, SEL _cmd) {
    if (orig_loc_start) ((void (*)(id, SEL))orig_loc_start)(self, _cmd);
    @try {
        if (!DCPEnabled()) return;
        id loc = DCPMakeLocation();
        if (!loc) return;
        id delegate = ((id (*)(id, SEL))objc_msgSend)(self, sel_registerName("delegate"));
        SEL deliver = sel_registerName("locationManager:didUpdateLocations:");
        if (!delegate) return;
        if (!((BOOL (*)(id, SEL, SEL))objc_msgSend)(delegate, sel_registerName("respondsToSelector:"), deliver)) return;
        NSArray *locations = @[loc];
        ((void (*)(id, SEL, id, id))objc_msgSend)(delegate, deliver, self, locations);
    } @catch (NSException *e) { (void)e; }
}

// ─────────────────────────────────────────────────────────────
//  HOOK: CTCarrier
// ─────────────────────────────────────────────────────────────
static IMP orig_carrier_name = NULL;

static NSString *hk_carrier_name(id self, SEL _cmd) {
    @try {
        if (DCPEnabled()) {
            NSString *v = DCPStr(@"carrier");
            if (v.length) return v;
        }
    } @catch (NSException *e) { (void)e; }
    return orig_carrier_name ? ((NSString *(*)(id, SEL))orig_carrier_name)(self, _cmd) : nil;
}

// ─────────────────────────────────────────────────────────────
//  HOOK: MobileGestalt
// ─────────────────────────────────────────────────────────────
typedef CFTypeRef (*DCPMG_fn)(CFStringRef);
static DCPMG_fn orig_MGCopyAnswer = NULL;

static CFTypeRef hk_MGCopyAnswer(CFStringRef key) {
    @try {
        if (key && DCPEnabled()) {
            NSString *k = (__bridge NSString *)key;
            NSString *v = nil;
            if ([k isEqualToString:@"SerialNumber"])                v = DCPStr(@"serial");
            else if ([k isEqualToString:@"ProductType"])            v = DCPStr(@"model");
            else if ([k isEqualToString:@"ProductVersion"])         v = DCPStr(@"version");
            else if ([k isEqualToString:@"UserAssignedDeviceName"]) v = DCPStr(@"name");
            else if ([k isEqualToString:@"UniqueDeviceID"])         v = DCPStr(@"udid");
            else if ([k isEqualToString:@"MarketingName"])          v = DCPStr(@"name");
            if (v.length) return DCPRetainString(v);
        }
    } @catch (NSException *e) { (void)e; }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(key) : NULL;
}

// ─────────────────────────────────────────────────────────────
//  HOOK: IOKit
// ─────────────────────────────────────────────────────────────
typedef CFTypeRef (*DCPIOReg_fn)(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options);
static DCPIOReg_fn orig_IOReg = NULL;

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

// ─────────────────────────────────────────────────────────────
//  HOOK: sysctlbyname (hw.machine / hw.model / hw.ncpu / hw.memsize)
// ─────────────────────────────────────────────────────────────
typedef int (*DCPsysctl_fn)(const char *, void *, size_t *, void *, size_t);
static DCPsysctl_fn orig_sysctlbyname = NULL;

static int DCPWriteCString(const char *v, void *oldp, size_t *oldlenp) {
    if (!v) return -1;
    size_t need = strlen(v) + 1;
    if (!oldp) { if (oldlenp) *oldlenp = need; return 0; }
    if (!oldlenp) return -1;
    size_t cap = *oldlenp;
    size_t n = need < cap ? need : cap;
    memcpy(oldp, v, n);
    ((char *)oldp)[n - 1] = '\0';
    *oldlenp = n;
    return 0;
}

static int DCPWriteInt(int v, void *oldp, size_t *oldlenp) {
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
                 [key isEqualToString:@"hw.physicalcpu"] ||
                 [key isEqualToString:@"hw.activecpu"]) && DCPHas(@"ncpu")) {
                return DCPWriteInt((int)DCPInt(@"ncpu", 2), oldp, oldlenp);
            }
            if ([key isEqualToString:@"hw.memsize"] && DCPHas(@"memsize")) {
                return DCPWriteU64(DCPU64(@"memsize", 0), oldp, oldlenp);
            }
        }
    } @catch (NSException *e) { (void)e; }
    return orig_sysctlbyname ? orig_sysctlbyname(name, oldp, oldlenp, newp, newlen) : -1;
}

// ─────────────────────────────────────────────────────────────
//  INSTALL (chỉ gọi khi app đã được chọn)
// ─────────────────────────────────────────────────────────────
static void DCPHookClassMethod(const char *clsName, const char *selName, IMP imp, IMP *orig) {
    Class cls = objc_getClass(clsName);
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    if (!class_getInstanceMethod(cls, sel)) return;
    MSHookMessageEx(cls, sel, imp, orig);
}

static void DCPHookSymbol(const char *name, void *hook, void **orig) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (!sym && strcmp(name, "MGCopyAnswer") == 0) {
        void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (!h) h = dlopen("/System/Library/PrivateFrameworks/MobileGestalt.framework/MobileGestalt", RTLD_LAZY);
        if (h) sym = dlsym(h, name);
    }
    if (!sym && strcmp(name, "IORegistryEntryCreateCFProperty") == 0) {
        void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (h) sym = dlsym(h, name);
    }
    if (sym) MSHookFunction(sym, hook, orig);
}

static void DCPInstallHooks(void) {
    @try {
        DCPHookClassMethod("UIDevice", "name",                (IMP)hk_uid_name,           &orig_uid_name);
        DCPHookClassMethod("UIDevice", "systemVersion",       (IMP)hk_uid_systemVersion,  &orig_uid_systemVersion);
        DCPHookClassMethod("UIDevice", "model",               (IMP)hk_uid_model,          &orig_uid_model);
        DCPHookClassMethod("UIDevice", "localizedModel",      (IMP)hk_uid_localizedModel, &orig_uid_localizedModel);
        DCPHookClassMethod("UIDevice", "identifierForVendor", (IMP)hk_uid_idfv,           &orig_uid_idfv);
        DCPHookClassMethod("UIDevice", "batteryLevel",        (IMP)hk_uid_batteryLevel,   &orig_uid_batteryLevel);
        DCPHookClassMethod("UIDevice", "batteryState",        (IMP)hk_uid_batteryState,   &orig_uid_batteryState);

        DCPHookClassMethod("ASIdentifierManager", "advertisingIdentifier",
                           (IMP)hk_advertisingIdentifier, &orig_idfa);

        DCPHookClassMethod("CLLocationManager", "location",              (IMP)hk_loc_location, &orig_loc_location);
        DCPHookClassMethod("CLLocationManager", "startUpdatingLocation", (IMP)hk_loc_start,    &orig_loc_start);

        DCPHookClassMethod("CTCarrier", "carrierName", (IMP)hk_carrier_name, &orig_carrier_name);

        DCPHookSymbol("MGCopyAnswer", (void *)hk_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
        DCPHookSymbol("IORegistryEntryCreateCFProperty", (void *)hk_IOReg, (void **)&orig_IOReg);
        DCPHookSymbol("sysctlbyname", (void *)hk_sysctlbyname, (void **)&orig_sysctlbyname);
    } @catch (NSException *e) {
        (void)e;
    }
}

// ─────────────────────────────────────────────────────────────
//  RESPRING (observer nhẹ, không swizzle — cài ở mọi process)
// ─────────────────────────────────────────────────────────────
static void DCPOnRespring(CFNotificationCenterRef center, void *observer,
                          CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        sleep(1);
        exit(0);
    }
}

__attribute__((constructor))
static void DCPInit(void) {
    @autoreleasepool {
        @try {
            // Chỉ đăng ký observer respring — không hook gì cả.
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            NULL,
                                            DCPOnRespring,
                                            DCP_NOTIFY_RESP,
                                            NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);

            NSString *bid = [[NSBundle mainBundle] bundleIdentifier];

            // 1) Process không phải app (daemon) -> không làm gì
            if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return;

            // 2) App hệ thống của Apple (Settings, SpringBoard, Safari...) -> bỏ qua
            if ([bid hasPrefix:@"com.apple."]) return;

            // 3) Không nằm trong danh sách chọn -> thoát trước khi hook bất cứ thứ gì
            NSArray *enabledApps = DCPReadEnabledApps();
            if (![enabledApps containsObject:bid]) return;

            // 4) App được chọn -> nạp config + hook
            DCPReloadConfig();
            DCPInstallHooks();
        } @catch (NSException *e) {
            (void)e;
        }
    }
}
